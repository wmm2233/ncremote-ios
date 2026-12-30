#!/usr/bin/env python3
"""网易云 PC 客户端 CDP 端口发现。

网易云的调试端口不是固定值：客户端只有在启动时带上
``--remote-debugging-port=PORT`` 才会监听，端口可能是 9222、9223、9229，
也可能由用户/启动器指定。本模块不再假设 9222，而是按以下顺序找：

1. 环境变量 ``NCR_CDP_PORT`` / ``NETEASE_CDP_PORT`` / ``CLOUDMUSIC_CDP_PORT``
2. ``cloudmusic.exe`` 进程命令行里的 ``--remote-debugging-port=...``
3. ``cloudmusic.exe`` 进程正在监听的本地端口（netstat + tasklist）
4. 常见默认端口 9222 / 9223 / 9229 / 9333

找到一个能响应 ``/json/version`` 的端口就返回；结果缓存 2 秒，客户端重启
后缓存失效会自动重新发现。

在 Windows 上可直接运行，查看当前实际端口：

    python tools\netease_cdp.py
"""

from __future__ import annotations

import csv
import io
import json
import os
import re
import subprocess
import sys
import time
import urllib.error
import urllib.request
from dataclasses import dataclass
from typing import Iterable, Optional

DEFAULT_PORTS = (9222, 9223, 9229, 9333)
ENV_NAMES = ("NCR_CDP_PORT", "NETEASE_CDP_PORT", "CLOUDMUSIC_CDP_PORT")
PROCESS_NAMES = ("cloudmusic.exe", "cloudmusic_real.exe")
PORT_RE = re.compile(r"--remote-debugging-port(?:=|\s+)(\d{1,5})", re.I)
CACHE_TTL = 2.0


class CdpError(RuntimeError):
    """找不到网易云调试端口。"""


@dataclass(frozen=True)
class PortInfo:
    port: int
    source: str
    browser: str = ""


_cache: Optional[tuple[float, PortInfo]] = None


# ---------------------------------------------------------------- 基础工具

def _run(cmd: list[str], timeout: float = 8.0) -> str:
    """静默执行命令；Windows 下不弹黑框。失败返回空串。"""
    kwargs: dict = {
        "capture_output": True,
        "text": True,
        "errors": "replace",
        "timeout": timeout,
    }
    if os.name == "nt":
        kwargs["creationflags"] = getattr(subprocess, "CREATE_NO_WINDOW", 0)
    try:
        result = subprocess.run(cmd, **kwargs)
    except Exception:
        return ""
    return result.stdout or ""


def _http_json(port: int, path: str, timeout: float = 0.8):
    url = f"http://127.0.0.1:{int(port)}{path}"
    req = urllib.request.Request(
        url, headers={"User-Agent": "ncremote-cdp/1.0", "Accept": "application/json"}
    )
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            if getattr(resp, "status", 200) != 200:
                return None
            raw = resp.read(2_000_000)
    except Exception:
        return None
    try:
        return json.loads(raw.decode("utf-8", "replace"))
    except Exception:
        return None


def _probe(port: int, timeout: float = 0.8) -> Optional[str]:
    """端口有 CDP 响应时返回 Browser 标识，否则 None。"""
    version = _http_json(port, "/json/version", timeout)
    if isinstance(version, dict):
        browser = version.get("Browser") or version.get("Protocol-Version")
        if browser:
            return str(browser)
    # 个别 Electron 版本的 /json/version 不可用，但 /json/list 可用
    pages = _http_json(port, "/json/list", timeout)
    if isinstance(pages, list):
        return "chromium"
    return None


def _env_port() -> Optional[int]:
    for name in ENV_NAMES:
        raw = (os.environ.get(name) or "").strip()
        if not raw:
            continue
        try:
            port = int(raw)
        except ValueError:
            continue
        if 1 <= port <= 65535:
            return port
    return None


# ---------------------------------------------------------------- Windows 进程/端口

def _process_ports() -> list[int]:
    """从 cloudmusic.exe 命令行读取 --remote-debugging-port。"""
    if os.name != "nt":
        return []

    script = (
        "$ErrorActionPreference='SilentlyContinue';"
        "Get-CimInstance Win32_Process -Filter \"Name='cloudmusic.exe' OR Name='cloudmusic_real.exe'\" | "
        "ForEach-Object { $_.CommandLine }"
    )
    output = _run(
        ["powershell.exe", "-NoProfile", "-NonInteractive", "-Command", script],
        timeout=8,
    )
    if not output.strip():
        output = _run(
            [
                "wmic.exe",
                "process",
                "where",
                "name='cloudmusic.exe' or name='cloudmusic_real.exe'",
                "get",
                "commandline",
            ],
            timeout=8,
        )

    ports: list[int] = []
    for match in PORT_RE.finditer(output):
        try:
            port = int(match.group(1))
        except ValueError:
            continue
        if 1 <= port <= 65535 and port not in ports:
            ports.append(port)
    return ports


def _cloudmusic_pids() -> set[str]:
    pids: set[str] = set()
    for name in PROCESS_NAMES:
        output = _run(
            ["tasklist.exe", "/FI", f"IMAGENAME eq {name}", "/FO", "CSV", "/NH"],
            timeout=6,
        )
        for row in csv.reader(io.StringIO(output)):
            if len(row) >= 2 and row[0].lower().startswith("cloudmusic"):
                pid = row[1].strip()
                if pid.isdigit():
                    pids.add(pid)
    return pids


def _listening_ports() -> list[int]:
    """cloudmusic.exe 正在 LISTEN 的本地端口。"""
    if os.name != "nt":
        return []
    pids = _cloudmusic_pids()
    if not pids:
        return []

    output = _run(["netstat.exe", "-ano", "-p", "tcp"], timeout=8)
    ports: list[int] = []
    for line in output.splitlines():
        parts = line.split()
        if len(parts) < 5 or parts[0].upper() != "TCP":
            continue
        local, state, pid = parts[1], parts[3].upper(), parts[4]
        if state != "LISTENING" or pid not in pids:
            continue
        if ":" not in local:
            continue
        host, _, raw_port = local.rpartition(":")
        if host not in ("127.0.0.1", "0.0.0.0", "[::1]", "::1", "[::]", "::"):
            continue
        try:
            port = int(raw_port)
        except ValueError:
            continue
        if 1 <= port <= 65535 and port not in ports:
            ports.append(port)
    return ports


# ---------------------------------------------------------------- 对外 API

def discover_port(force: bool = False, timeout: float = 0.8) -> PortInfo:
    """返回当前可用的 CDP 端口。失败抛 CdpError。"""
    global _cache
    now = time.monotonic()
    if not force and _cache is not None:
        cached_at, info = _cache
        if now - cached_at < CACHE_TTL:
            if _probe(info.port, timeout):
                return info
        _cache = None

    env = _env_port()
    if env is not None:
        browser = _probe(env, timeout)
        if browser:
            info = PortInfo(env, "环境变量", browser)
            _cache = (now, info)
            return info

    candidates: list[tuple[int, str]] = []
    seen: set[int] = set()

    def add(port: int, source: str) -> None:
        if port not in seen:
            seen.add(port)
            candidates.append((port, source))

    for port in _process_ports():
        add(port, "客户端启动参数")
    for port in _listening_ports():
        add(port, "客户端监听端口")
    for port in DEFAULT_PORTS:
        add(port, "默认端口")

    for port, source in candidates:
        browser = _probe(port, timeout)
        if browser:
            info = PortInfo(port, source, browser)
            _cache = (now, info)
            return info

    tried = ", ".join(f"{port}({source})" for port, source in candidates) or "无"
    raise CdpError(
        "没有找到网易云调试端口。请完全退出网易云后，用以下方式重新启动：\n"
        '  "C:\\Program Files\\Netease\\CloudMusic\\cloudmusic.exe" '
        "--remote-debugging-port=9222\n"
        f"已尝试：{tried}"
    )


def cdp_base(port: Optional[int] = None) -> str:
    """CDP HTTP 根地址，例如 http://127.0.0.1:9222。"""
    if port is not None:
        return f"http://127.0.0.1:{int(port)}"
    return f"http://127.0.0.1:{discover_port().port}"


def targets(port: Optional[int] = None, timeout: float = 3.0) -> list[dict]:
    """返回 /json/list 的页面列表。"""
    data = _http_json(
        int(port) if port is not None else discover_port().port,
        "/json/list",
        timeout,
    )
    return data if isinstance(data, list) else []


def diagnose() -> list[dict]:
    """给命令行/排障用：列出所有候选端口及响应。"""
    rows: list[dict] = []
    seen: set[int] = set()

    def add(port: int, source: str) -> None:
        if port in seen:
            return
        seen.add(port)
        browser = _probe(port, 0.6) or ""
        pages = _http_json(port, "/json/list", 0.6)
        rows.append(
            {
                "port": port,
                "source": source,
                "cdp": bool(browser),
                "browser": browser,
                "pages": len(pages) if isinstance(pages, list) else 0,
            }
        )

    env = _env_port()
    if env is not None:
        add(env, "环境变量")
    for port in _process_ports():
        add(port, "客户端启动参数")
    for port in _listening_ports():
        add(port, "客户端监听端口")
    for port in DEFAULT_PORTS:
        add(port, "默认端口")
    return rows


def main() -> int:
    print(f"平台: {os.name} / {sys.platform}")
    try:
        info = discover_port(force=True)
    except CdpError as exc:
        print(f"未找到可用端口: {exc}")
        rows = diagnose()
        if rows:
            print("\n候选端口:")
            for row in rows:
                print(
                    f"  {row['port']:5d}  {row['source']:<12}  "
                    f"cdp={row['cdp']}  pages={row['pages']}  {row['browser']}"
                )
        return 2
    print(f"使用端口: {info.port}（{info.source}）")
    print(f"Browser: {info.browser or '未知'}")
    print(f"CDP: {cdp_base(info.port)}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
