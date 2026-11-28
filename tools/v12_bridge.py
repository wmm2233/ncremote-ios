#!/usr/bin/env python3
"""潇龙·听 增强服务（v12_bridge.py）

和 server.py 并存的小服务，跑在电脑上同一个 Python 环境里，默认 8001 端口。
只做 server.py 没做的三件事：

  1. 播放/暂停兜底：直接点网易云客户端播放条上的按钮。
     （v1.1 失灵的原因：搜索框抢走焦点后，空格键被输入框吃掉）
  2. 读取歌单曲目列表、点单首播放。
  3. 播放模式（列表循环 / 单曲循环 / 随机）读取与切换。

用法（在 D:\\工作目录\\555 目录下）：
    "C:\\Program Files\\Python310\\pythonw.exe" v12_bridge.py

依赖：websocket-client（server.py 那套环境已经装过）
"""

from __future__ import annotations

import json
import os
import sys
import threading
import time
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

try:
    import websocket  # websocket-client
except Exception:  # pragma: no cover
    print("缺少 websocket-client，请先 pip install websocket-client")
    raise

CDP_HTTP = "http://127.0.0.1:9222"
PORT = 8001

MODE_NAMES = {
    "order": ["列表循环", "顺序播放", "循环播放"],
    "single": ["单曲循环"],
    "shuffle": ["随机播放", "随机"],
}

NAV_SELECTORS = {
    "liked": ["#left_nav_myFavoriteMusic"],
    "daily": ["#left_nav_recommend"],
}


# ---------------------------------------------------------------- CDP 基础

def cdp_target() -> str:
    """找到网易云客户端的页面 webSocketDebuggerUrl"""
    with urllib.request.urlopen(CDP_HTTP + "/json", timeout=3) as resp:
        targets = json.loads(resp.read().decode("utf-8"))
    pages = [t for t in targets if t.get("type") == "page"]
    if not pages:
        raise RuntimeError("没有可用的调试页面")
    # 优先 url 里带 music.163 / 网易云 的那一个
    for t in pages:
        url = (t.get("url") or "").lower()
        if "music.163" in url or "orpheus" in url or "y.qq" in url:
            return t["webSocketDebuggerUrl"]
    return pages[0]["webSocketDebuggerUrl"]


class CDP:
    """一次操作开一个连接，避免和 server.py 抢"""

    def __init__(self) -> None:
        self.ws = websocket.create_connection(cdp_target(), timeout=20)
        self.mid = 0

    def close(self) -> None:
        try:
            self.ws.close()
        except Exception:
            pass

    def call(self, method: str, params: dict | None = None) -> dict:
        self.mid += 1
        payload = {"id": self.mid, "method": method, "params": params or {}}
        self.ws.send(json.dumps(payload))
        while True:
            raw = self.ws.recv()
            msg = json.loads(raw)
            if msg.get("id") == self.mid:
                return msg

    def js(self, expression: str, timeout: float = 12.0) -> object:
        res = self.call("Runtime.evaluate", {
            "expression": expression,
            "awaitPromise": True,
            "returnByValue": True,
        })
        result = res.get("result", {})
        if "exceptionDetails" in result:
            raise RuntimeError(str(result["exceptionDetails"])[:300])
        remote = result.get("result", {})
        return remote.get("value")

    def key_space(self) -> None:
        for kind in ("rawKeyDown", "keyUp"):
            self.call("Input.dispatchKeyEvent", {
                "type": kind,
                "windowsVirtualKeyCode": 32,
                "nativeVirtualKeyCode": 32,
                "key": " ",
                "code": "Space",
                "text": "\r" if kind == "rawKeyDown" else "",
            })


# ---------------------------------------------------------------- 页面动作 JS

JS_BLUR = """
(() => {
  try {
    if (document.activeElement && document.activeElement.blur) document.activeElement.blur();
    const s = window.getSelection && window.getSelection();
    if (s) s.removeAllRanges();
    if (document.body) document.body.focus();
    return true;
  } catch (e) { return String(e); }
})()
"""

# 点播放条上的播放/暂停按钮；找不到就返回 false
JS_CLICK_PLAY = r"""
(() => {
  const vh = window.innerHeight;
  const inPlayerBar = (r) => r.top > vh - 120 && r.height > 0;
  const cands = [];
  document.querySelectorAll("span[class*='cmd-icon-'], svg, i, div[class*='icon']").forEach((el) => {
    const cls = (el.className && el.className.baseVal !== undefined) ? el.className.baseVal : (el.className || "");
    if (typeof cls !== "string") return;
    if (!/play|pause/i.test(cls)) return;
    const r = el.getBoundingClientRect();
    if (r.width < 10 || r.height < 10) return;
    if (!inPlayerBar(r)) return;
    cands.push({el, r, cls});
  });
  if (!cands.length) return false;
  const target = cands[0].el;
  const clickable = target.closest("button, div, span") || target;
  clickable.dispatchEvent(new MouseEvent("mousedown", {bubbles: true}));
  clickable.dispatchEvent(new MouseEvent("mouseup", {bubbles: true}));
  clickable.click();
  return true;
})()
"""

JS_OPEN_NAV_TMPL = r"""
(() => {
  const el = document.querySelector("%s");
  if (!el) return false;
  el.click();
  return true;
})()
"""

JS_OPEN_DAILY = r"""
(() => {
  const texts = ["每日推荐", "Daily"];
  const nodes = [...document.querySelectorAll("div, span, a, p")];
  for (const n of nodes) {
    const t = (n.textContent || "").trim();
    if (!t || t.length > 12) continue;
    if (!texts.some((x) => t.includes(x))) continue;
    const r = n.getBoundingClientRect();
    if (r.width < 10 || r.height < 10) continue;
    (n.closest("a, button, div") || n).click();
    return true;
  }
  return false;
})()
"""

JS_READ_ROWS = r"""
(() => {
  const vh = window.innerHeight;
  const vw = window.innerWidth;
  const icons = [];
  document.querySelectorAll("span, svg, i, div, button").forEach((el) => {
    let cls = "";
    if (el.className && typeof el.className === "string") cls = el.className;
    else if (el.className && el.className.baseVal) cls = el.className.baseVal;
    if (!cls || !/play/i.test(cls)) return;
    const r = el.getBoundingClientRect();
    if (r.width < 9 || r.height < 9) return;
    if (r.top < 60 || r.bottom > vh - 110) return;     // 排除顶栏和播放条
    if (r.left > vw - 90) return;                       // 排除右侧栏
    icons.push({el, top: r.top, left: r.left});
  });
  if (!icons.length) return {ok: false, reason: "没有找到播放图标"};

  // 找每个图标所在的行容器
  const rows = [];
  for (const it of icons) {
    let node = it.el;
    let rowEl = null;
    for (let i = 0; i < 8 && node; i++) {
      node = node.parentElement;
      if (!node) break;
      const r = node.getBoundingClientRect();
      if (r.height >= 24 && r.height <= 90 && r.width > 200) { rowEl = node; break; }
    }
    if (!rowEl) continue;
    rows.push({row: rowEl, top: it.top, left: it.left, icon: it.el});
  }
  if (!rows.length) return {ok: false, reason: "没识别到行结构"};

  // 去重（同一个行容器只留一条）
  const uniq = [];
  for (const r of rows) {
    if (uniq.some((u) => u.row === r.row)) continue;
    uniq.push(r);
  }
  uniq.sort((a, b) => (Math.abs(a.top - b.top) < 6 ? a.left - b.left : a.top - b.top));

  const items = uniq.map((r) => {
    const text = (r.row.innerText || "").split("\n").map((s) => s.trim()).filter(Boolean);
    const title = text[0] || "";
    const rest = text.slice(1);
    const durIdx = rest.findIndex((s) => /^\d{1,2}:\d{2}$/.test(s));
    const artist = rest.filter((s, i) => i !== durIdx && s !== title).join(" ").slice(0, 60);
    const dur = durIdx >= 0 ? rest[durIdx] : "";
    return {title, artist, dur};
  }).filter((x) => x.title);

  return {ok: true, items};
})()
"""

JS_READ_MODE = r"""
(() => {
  const el = document.querySelector("[class*='cmd-icon-player-mode']") ||
             document.querySelector("[class*='player-mode']");
  if (!el) return "";
  const t = (el.getAttribute && (el.getAttribute("title") || el.getAttribute("aria-label"))) || "";
  if (t) return t;
  const p = el.parentElement;
  if (p) return (p.getAttribute("title") || p.getAttribute("aria-label") || "");
  return "";
})()
"""

JS_CLICK_MODE = r"""
(() => {
  const el = document.querySelector("[class*='cmd-icon-player-mode']") ||
             document.querySelector("[class*='player-mode']");
  if (!el) return false;
  const t = el.closest("span, div, button") || el;
  t.dispatchEvent(new MouseEvent("mousedown", {bubbles: true}));
  t.dispatchEvent(new MouseEvent("mouseup", {bubbles: true}));
  t.click();
  return true;
})()
"""

JS_CLICK_ROW_PLAY_TMPL = r"""
((index) => {
  const vh = window.innerHeight;
  const vw = window.innerWidth;
  const icons = [];
  document.querySelectorAll("span, svg, i, div, button").forEach((el) => {
    let cls = "";
    if (typeof el.className === "string") cls = el.className;
    else if (el.className && el.className.baseVal) cls = el.className.baseVal;
    if (!cls || !/play/i.test(cls)) return;
    const r = el.getBoundingClientRect();
    if (r.width < 9 || r.height < 9) return;
    if (r.top < 60 || r.bottom > vh - 110) return;
    if (r.left > vw - 90) return;
    icons.push({el, top: r.top, left: r.left});
  });
  const rows = [];
  for (const it of icons) {
    let node = it.el;
    let rowEl = null;
    for (let i = 0; i < 8 && node; i++) {
      node = node.parentElement;
      if (!node) break;
      const r = node.getBoundingClientRect();
      if (r.height >= 24 && r.height <= 90 && r.width > 200) { rowEl = node; break; }
    }
    if (!rowEl) continue;
    rows.push({row: rowEl, top: it.top, left: it.left, icon: it.el});
  }
  const uniq = [];
  for (const r of rows) {
    if (uniq.some((u) => u.row === r.row)) continue;
    uniq.push(r);
  }
  uniq.sort((a, b) => (Math.abs(a.top - b.top) < 6 ? a.left - b.left : a.top - b.top));
  if (index < 0 || index >= uniq.length) return {ok: false, reason: "越界: " + uniq.length};
  const target = uniq[index].icon;
  const clickable = target.closest("span, div, button") || target;
  clickable.dispatchEvent(new MouseEvent("mousedown", {bubbles: true}));
  clickable.dispatchEvent(new MouseEvent("mouseup", {bubbles: true}));
  clickable.click();
  return {ok: true, total: uniq.length};
})(%d)
"""


# ---------------------------------------------------------------- 业务

def _with_cdp(fn, retries: int = 2):
    last = None
    for _ in range(retries + 1):
        cdp = None
        try:
            cdp = CDP()
            return fn(cdp)
        except Exception as e:  # noqa: BLE001
            last = e
            time.sleep(0.4)
        finally:
            if cdp:
                cdp.close()
    raise RuntimeError(f"CDP 操作失败: {last}")


def action_playpause() -> dict:
    def run(cdp: CDP) -> dict:
        cdp.js(JS_BLUR)
        clicked = cdp.js(JS_CLICK_PLAY)
        if clicked:
            return {"ok": True, "via": "click"}
        cdp.js(JS_BLUR)
        cdp.key_space()
        return {"ok": True, "via": "space"}
    return _with_cdp(run)


MODE_LABEL_TO_KEY = {
    "列表循环": "order", "顺序播放": "order", "循环播放": "order",
    "单曲循环": "single",
    "随机播放": "shuffle", "随机": "shuffle",
}


def mode_key(label: str) -> str:
    label = label or ""
    for name, key in MODE_LABEL_TO_KEY.items():
        if name in label:
            return key
    return "order"


def action_read_mode() -> dict:
    def run(cdp: CDP) -> dict:
        label = cdp.js(JS_READ_MODE) or ""
        return {"ok": True, "mode": mode_key(label), "label": label}
    return _with_cdp(run)


def action_set_mode(target: str) -> dict:
    def run(cdp: CDP) -> dict:
        cur = cdp.js(JS_READ_MODE) or ""
        cur_key = mode_key(cur)
        for _ in range(5):
            if cur_key == target:
                break
            if not cdp.js(JS_CLICK_MODE):
                break
            time.sleep(0.35)
            cur = cdp.js(JS_READ_MODE) or ""
            cur_key = mode_key(cur)
        return {"ok": cur_key == target, "mode": cur_key, "label": cur}
    return _with_cdp(run)


def _open_playlist_page(cdp: CDP, key: str) -> bool:
    cdp.js(JS_BLUR)
    opened = False
    if key == "liked":
        for sel in NAV_SELECTORS["liked"]:
            if cdp.js(JS_OPEN_NAV_TMPL % sel):
                opened = True
                break
    else:
        for sel in NAV_SELECTORS["daily"]:
            if cdp.js(JS_OPEN_NAV_TMPL % sel):
                opened = True
                break
        time.sleep(1.2)
        if cdp.js(JS_OPEN_DAILY):
            opened = True
    time.sleep(2.2)
    return opened


def action_tracks(key: str) -> dict:
    def run(cdp: CDP) -> dict:
        _open_playlist_page(cdp, key)
        res = cdp.js(JS_READ_ROWS)
        if not isinstance(res, dict):
            return {"ok": False, "error": "页面没返回结果"}
        if not res.get("ok"):
            return {"ok": False, "error": res.get("reason") or "读取失败"}
        items = []
        for i, it in enumerate(res.get("items") or []):
            items.append({
                "i": i,
                "title": it.get("title", ""),
                "artist": it.get("artist", ""),
                "dur": it.get("dur", ""),
            })
        return {"ok": True, "key": key, "items": items}
    return _with_cdp(run)


def action_play_track(key: str, index: int) -> dict:
    def run(cdp: CDP) -> dict:
        _open_playlist_page(cdp, key)
        res = cdp.js(JS_CLICK_ROW_PLAY_TMPL % index)
        if not isinstance(res, dict):
            return {"ok": False, "error": "页面没返回结果"}
        return res
    return _with_cdp(run)


# ---------------------------------------------------------------- HTTP

def load_token() -> str:
    here = os.path.dirname(os.path.abspath(__file__))
    for base in (here, os.path.dirname(here)):
        path = os.path.join(base, "access_token.txt")
        if os.path.isfile(path):
            with open(path, "r", encoding="utf-8", errors="ignore") as f:
                return f.read().strip()
    return os.environ.get("NCR_TOKEN", "")


TOKEN = load_token()
LOCK = threading.Lock()


class Handler(BaseHTTPRequestHandler):
    server_version = "XiaolongTingBridge/1.2"

    def log_message(self, fmt: str, *args) -> None:  # noqa: A003
        sys.stderr.write("[bridge] " + (fmt % args) + "\n")

    # ---- 工具方法
    def _auth(self, q: dict) -> bool:
        if not TOKEN:
            return True
        header = (self.headers.get("X-Auth-Token") or "").strip()
        cookie = self.headers.get("Cookie") or ""
        cookie_token = ""
        for part in cookie.split(";"):
            if "=" in part:
                k, v = part.strip().split("=", 1)
                if k.strip() == "nrc":
                    cookie_token = v.strip()
        query_token = (q.get("t") or [""])[0]
        return header == TOKEN or cookie_token == TOKEN or query_token == TOKEN

    def _json(self, code: int, obj: dict) -> None:
        body = json.dumps(obj, ensure_ascii=False).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Access-Control-Allow-Origin", "*")
        self.end_headers()
        self.wfile.write(body)

    def _body(self) -> dict:
        length = int(self.headers.get("Content-Length") or 0)
        if length <= 0:
            return {}
        try:
            return json.loads(self.rfile.read(length).decode("utf-8"))
        except Exception:
            return {}

    # ---- 路由
    def do_OPTIONS(self) -> None:  # noqa: N802
        self.send_response(204)
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Allow-Headers", "Content-Type, X-Auth-Token")
        self.send_header("Access-Control-Allow-Methods", "GET, POST, OPTIONS")
        self.end_headers()

    def do_GET(self) -> None:  # noqa: N802
        parsed = urlparse(self.path)
        q = parse_qs(parsed.query)
        path = parsed.path.rstrip("/") or "/"

        if path == "/api/health":
            self._json(200, {"ok": True, "service": "v12_bridge", "token_set": bool(TOKEN)})
            return
        if not self._auth(q):
            self._json(401, {"ok": False, "error": "auth"})
            return

        with LOCK:
            try:
                if path == "/api/mode":
                    self._json(200, action_read_mode())
                elif path == "/api/playlist/tracks":
                    key = (q.get("key") or ["daily"])[0]
                    self._json(200, action_tracks(key))
                else:
                    self._json(404, {"ok": False, "error": "not found"})
            except Exception as e:  # noqa: BLE001
                self._json(500, {"ok": False, "error": str(e)[:200]})

    def do_POST(self) -> None:  # noqa: N802
        parsed = urlparse(self.path)
        q = parse_qs(parsed.query)
        path = parsed.path.rstrip("/") or "/"
        if not self._auth(q):
            self._json(401, {"ok": False, "error": "auth"})
            return
        body = self._body()

        with LOCK:
            try:
                if path == "/api/playpause":
                    self._json(200, action_playpause())
                elif path == "/api/mode":
                    self._json(200, action_set_mode(str(body.get("mode") or "order")))
                elif path == "/api/play":
                    key = str(body.get("key") or "daily")
                    index = int(body.get("i") or 0)
                    self._json(200, action_play_track(key, index))
                else:
                    self._json(404, {"ok": False, "error": "not found"})
            except Exception as e:  # noqa: BLE001
                self._json(500, {"ok": False, "error": str(e)[:200]})


def main() -> None:
    port = PORT
    for arg in sys.argv[1:]:
        if arg.isdigit():
            port = int(arg)
    server = ThreadingHTTPServer(("0.0.0.0", port), Handler)
    print(f"潇龙·听 增强服务已启动：http://0.0.0.0:{port}  口令{'已加载' if TOKEN else '未设置'}")
    server.serve_forever()


if __name__ == "__main__":
    main()
