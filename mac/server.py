# -*- coding: utf-8 -*-
"""
网易云音乐 · 手机遥控 v2.1
- 电脑端 Web 服务，手机浏览器打开即可控制网易云：播放/暂停、上下首、进度、音量、歌词
- 通过 CDP 调试端口下发控制（端口自动发现，不再固定 9222 / 不靠鼠标点击），SMTC 读取歌名，网易云 API 拉歌词
- 可选公网访问：自动启动隧道（优先 cloudflared，其次内置 localtunnel），地址写入 address.txt
- 访问口令鉴权，适合把地址临时分享到公网
"""
import argparse
import asyncio
import hmac
import html
import json
import logging
import os
import re
import secrets
import shutil
import socket
import socketserver
import subprocess
import sys
import threading
import time
import urllib.request
import urllib.parse
import auth_system
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from logging.handlers import RotatingFileHandler
from urllib.parse import urlparse, parse_qs

import psutil
import requests
import websocket

try:
    import urllib3
    urllib3.disable_warnings()
except Exception:
    pass

APP_NAME = "网易云音乐 · 手机遥控"
APP_VERSION = "0.2.5beta"
DEBUG_PORT = 9222
DEFAULT_DEBUG_PORTS = (9222, 9223, 9229, 9333)
DEFAULT_PORT = 8000
CREATE_NO_WINDOW = 0x08000000

if getattr(sys, "frozen", False):
    APP_DIR = os.path.dirname(os.path.abspath(sys.executable))
else:
    APP_DIR = os.path.dirname(os.path.abspath(__file__))
STATIC_DIR = os.path.join(APP_DIR, "static")
TOOLS_DIR = os.path.join(APP_DIR, "tools")
CONFIG_FILE = os.path.join(APP_DIR, "config.json")
TOKEN_FILE = os.path.join(APP_DIR, "access_token.txt")
CACHE_FILE = os.path.join(APP_DIR, "lyrics_cache.json")
ADDRESS_FILE = os.path.join(APP_DIR, "address.txt")
LOG_FILE = os.path.join(APP_DIR, "server.log")
PID_FILE = os.path.join(APP_DIR, "server.pid")

# 调试端口自动发现：优先使用网易云启动参数/监听端口/环境变量里的真实端口，
# 不再假设它一定是 9222。
try:
    if TOOLS_DIR not in sys.path:
        sys.path.insert(0, TOOLS_DIR)
    from netease_cdp import CdpError, cdp_base, discover_port
    CDP_DISCOVERY = True
except Exception as _cdp_import_exc:  # 冻结版/漏拷 tools 时退回旧逻辑
    CdpError = RuntimeError
    CDP_DISCOVERY = False
    LOG_CDP_IMPORT = str(_cdp_import_exc)

DEFAULT_CONFIG = {
    "port": DEFAULT_PORT,
    "host": "0.0.0.0",
    "public": False,
    "auto_restart_debug": True,
    "cache_limit": 600,
    "localtunnel_subdomain": "wmm2233-ncm",
    "tunnel_prefer": "auto",
    "public_url": "",
    # GitHub OAuth 也可写在 config.json；环境变量优先级更高。
    "github_client_id": "",
    "github_client_secret": "",
    # 手机/手表带的是账号中心的 GitHub 登录态，本机库里没有这条 session；
    # 开启后拿它去账号中心 /auth/me 核验一次（带缓存），否则手机连过来一直 401。
    "trust_account_center": True,
    "callback_url": "",
    "github_allowed_ids": "",
    # 自动检测公网地址并上报到账号中心（Windows/其他电脑无需手动填地址）
    "auto_tunnel": True,
    "upload_public_ip": True,
    # 账号中心地址：所有端登录后从这里拿设备列表
    "account_base": "https://xiaolongmusic.xlcreation.cn",
    "account_token": "",
    "device_name": "",
}
AUTH_CONFIG = {}

LOG = logging.getLogger("netease_remote")
STATE_LOCK = threading.RLock()

NETEASE_EXE_CANDIDATES = [
    r"C:\Program Files\NetEase\cloudmusic\cloudmusic_real.exe",
    r"C:\Program Files\NetEase\cloudmusic\cloudmusic.exe",
    r"C:\Program Files (x86)\NetEase\cloudmusic\cloudmusic_real.exe",
    r"C:\Program Files (x86)\NetEase\cloudmusic\cloudmusic.exe",
]


# ==================== 基础工具 ====================
def load_env_file():
    """读取同目录 .env（若存在），不覆盖已设置的环境变量。"""
    path = os.path.join(APP_DIR, ".env")
    try:
        with open(path, "r", encoding="utf-8") as fh:
            for line in fh:
                line = line.strip()
                if not line or line.startswith("#") or "=" not in line:
                    continue
                k, v = line.split("=", 1)
                k = k.strip()
                v = v.strip().strip('"').strip("'")
                if k and k not in os.environ:
                    os.environ[k] = v
    except FileNotFoundError:
        pass
    except Exception as exc:
        LOG.warning("读取 .env 失败: %s", exc)


def setup_logging():
    LOG.setLevel(logging.INFO)
    fmt = logging.Formatter("%(asctime)s [%(levelname)s] %(message)s", "%Y-%m-%d %H:%M:%S")
    handlers = []
    try:
        handlers.append(RotatingFileHandler(LOG_FILE, maxBytes=1_000_000, backupCount=2, encoding="utf-8"))
    except Exception:
        pass
    if sys.stderr is not None:
        handlers.append(logging.StreamHandler(sys.stderr))
    for h in handlers:
        h.setFormatter(fmt)
        LOG.addHandler(h)
    if not handlers:
        LOG.addHandler(logging.NullHandler())


def read_json(path, default):
    try:
        if os.path.exists(path):
            with open(path, "r", encoding="utf-8-sig") as f:
                return json.load(f)
    except Exception as exc:
        LOG.warning("读取 %s 失败: %s", os.path.basename(path), exc)
    return default


def write_json(path, data):
    tmp = path + ".tmp"
    try:
        with open(tmp, "w", encoding="utf-8") as f:
            json.dump(data, f, ensure_ascii=False)
        os.replace(tmp, path)
        return True
    except Exception as exc:
        LOG.warning("写入 %s 失败: %s", os.path.basename(path), exc)
        try:
            if os.path.exists(tmp):
                os.remove(tmp)
        except Exception:
            pass
        return False


def write_text(path, text):
    tmp = path + ".tmp"
    try:
        with open(tmp, "w", encoding="utf-8") as f:
            f.write(text)
        os.replace(tmp, path)
        return True
    except Exception as exc:
        LOG.warning("写入 %s 失败: %s", os.path.basename(path), exc)
        return False


def load_config():
    cfg = dict(DEFAULT_CONFIG)
    raw = read_json(CONFIG_FILE, {})
    if isinstance(raw, dict):
        cfg.update(raw)
    return cfg


# ---------- 账号中心登录态互认（手机/手表只登录 GitHub，不填口令） ----------
_CENTER_IDENTITY_CACHE = {}
_CENTER_IDENTITY_LOCK = threading.RLock()
_TRUST_CENTER_CACHE = {"at": 0.0, "value": True, "base": "", "base_at": 0.0}


def trust_account_center():
    """是否信任账号中心的 GitHub 登录态（30 秒缓存，避免每个请求都读配置）。"""
    now = time.time()
    if _TRUST_CENTER_CACHE["at"] > now:
        return _TRUST_CENTER_CACHE["value"]
    try:
        value = bool(load_config().get("trust_account_center", True))
    except Exception:
        value = True
    _TRUST_CENTER_CACHE["at"] = now + 30
    _TRUST_CENTER_CACHE["value"] = value
    return value


def center_base_cached():
    """账号中心地址（60 秒缓存）。"""
    now = time.time()
    if _TRUST_CENTER_CACHE["base_at"] > now and _TRUST_CENTER_CACHE["base"]:
        return _TRUST_CENTER_CACHE["base"]
    try:
        base = str(load_config().get("account_base") or "").strip().rstrip("/")
    except Exception:
        base = ""
    base = base or "https://xiaolongmusic.xlcreation.cn"
    _TRUST_CENTER_CACHE["base"] = base
    _TRUST_CENTER_CACHE["base_at"] = now + 60
    return base


def center_identity_for(token):
    """用账号中心核验手机端带来的 GitHub 登录态（成功缓存 5 分钟，失败 60 秒）。"""
    token = (token or "").strip()
    if not token:
        return None
    now = time.time()
    with _CENTER_IDENTITY_LOCK:
        hit = _CENTER_IDENTITY_CACHE.get(token)
        if hit and hit[0] > now:
            return hit[1]
    ident = None
    try:
        resp = requests.get(center_base_cached() + "/auth/me", timeout=6,
                            headers={"X-Auth-Token": token, "Accept": "application/json"})
        if resp.status_code == 200:
            data = resp.json()
            user = data.get("user") if isinstance(data, dict) else None
            if isinstance(user, dict) and (user.get("github_login") or user.get("login")):
                ident = {
                    "id": int(user.get("id") or user.get("github_id") or 0),
                    "github_id": int(user.get("github_id") or 0),
                    "github_login": str(user.get("github_login") or user.get("login") or ""),
                    "email": str(user.get("email") or ""),
                    "long_lived": True,
                    "via": "account-center",
                }
    except Exception as exc:
        LOG.debug("账号中心校验失败: %s", exc)
    with _CENTER_IDENTITY_LOCK:
        if len(_CENTER_IDENTITY_CACHE) > 400:
            _CENTER_IDENTITY_CACHE.clear()
        _CENTER_IDENTITY_CACHE[token] = (now + (300 if ident else 60), ident)
    return ident



def load_token():
    token = ""
    try:
        if os.path.exists(TOKEN_FILE):
            with open(TOKEN_FILE, "r", encoding="utf-8") as f:
                token = f.read().strip()
    except Exception:
        token = ""
    if len(token) < 8:
        token = secrets.token_urlsafe(9)
        write_text(TOKEN_FILE, token + "\n")
        LOG.info("已生成新的访问口令: %s", token)
    return token


def get_lan_ip():
    try:
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        s.connect(("223.5.5.5", 80))
        ip = s.getsockname()[0]
        s.close()
        return ip
    except Exception:
        return "127.0.0.1"


# ==================== 文本 / 歌词 ====================
_BRACKETS = re.compile(r"[\(（\[【\{<《][^\)）\]】\}》]*[\)）\]】\}》]")
_META_PREFIX = re.compile(
    r"^\s*(作词|作曲|编曲|制作人|制作|监制|出品|发行|录音|混音|母带|和声|合声|配唱|吉他|贝斯|鼓|"
    r"钢琴|弦乐|演奏|策划|统筹|视觉|封面|设计|宣发|词|曲|编|OP|SP)\s*[:：]",
    re.I,
)
_META_ONLY = re.compile(r"^\s*(作词|作曲|编曲|制作人|监制|出品|发行|录音|混音|母带|词|曲|编|OP|SP)\s*$", re.I)
TS_RE = re.compile(r"\[\s*(\d{1,3})\s*:\s*(\d{1,2}(?:[.:]\d{1,3})?)\s*\]")
OFFSET_RE = re.compile(r"\[\s*offset\s*:\s*([+-]?\d+)\s*\]", re.I)


def is_meta_line(text):
    t = (text or "").strip()
    if not t:
        return True
    if _META_PREFIX.match(t) or _META_ONLY.match(t):
        return True
    if not re.search(r"[\w\u4e00-\u9fff]", t):
        return True
    return False


def normalize_song(name):
    if not name:
        return ""
    s = str(name).strip().lower().replace("vip", "")
    for _ in range(2):
        s = _BRACKETS.sub("", s)
    s = re.sub(r"\b(feat|ft)\.?\s*.*$", "", s)
    s = re.sub(r"[\W_]+", "", s, flags=re.UNICODE)
    return s


def song_key(title, artist):
    first = re.split(r"[/,，、;&]", artist or "")[0]
    return f"{normalize_song(title)}|{normalize_song(first)}"


def parse_lrc(lrc_text):
    if not lrc_text:
        return []
    text = str(lrc_text).replace("\r", "")
    offset = 0
    m = OFFSET_RE.search(text)
    if m:
        try:
            offset = int(m.group(1))
        except Exception:
            offset = 0
    result = []
    for raw in text.split("\n"):
        raw = raw.strip().lstrip("\ufeff")
        if not raw or not TS_RE.search(raw):
            continue
        stamps = TS_RE.findall(raw)
        content = TS_RE.sub("", raw).strip()
        content = html.unescape(content).strip()
        if not content or is_meta_line(content):
            continue
        for minutes, seconds in stamps:
            try:
                sec = float(seconds.replace(":", "."))
                t = int(minutes) * 60000 + int(sec * 1000) - offset
            except Exception:
                continue
            result.append((max(0, t), content))
    result.sort(key=lambda x: x[0])
    merged = []
    for item in result:
        if merged and merged[-1] == item:
            continue
        merged.append(item)
    return merged


# ==================== 网易云 API ====================
class NeteaseAPI:
    SEARCH_URL = "https://music.163.com/api/search/get/web"
    LYRIC_URL = "https://music.163.com/api/song/lyric"
    DETAIL_URL = "https://music.163.com/api/song/detail"

    def __init__(self):
        self.session = requests.Session()
        self.session.headers.update({
            "User-Agent": ("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 "
                           "(KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36"),
            "Referer": "https://music.163.com/",
        })
        self._cache = {}

    def _json(self, url, params=None, timeout=(3.5, 6)):
        for attempt in range(2):
            try:
                resp = self.session.get(url, params=params, timeout=timeout)
                resp.raise_for_status()
                return resp.json()
            except Exception as exc:
                if attempt:
                    LOG.warning("请求失败 %s: %s", url, exc)
                else:
                    time.sleep(0.3)
        return None

    def search_song(self, title, artist="", expected_duration=0):
        title = (title or "").strip()
        artist = (artist or "").strip()
        if not title:
            return None
        key = (title, artist, int(expected_duration or 0) // 10)
        if key in self._cache:
            return self._cache[key]

        info = None
        for keyword in self._keyword_variants(title, artist):
            data = self._json(self.SEARCH_URL, {"s": keyword, "type": 1, "limit": 20, "offset": 0})
            if not isinstance(data, dict) or data.get("code") != 200:
                continue
            songs = ((data.get("result") or {}).get("songs") or [])
            best = self._pick_best(songs, title, artist, expected_duration) if isinstance(songs, list) else None
            if best:
                info = {
                    "id": best.get("id"),
                    "duration": int((best.get("duration") or 0) / 1000),
                    "name": best.get("name") or title,
                }
                break
        self._cache[key] = info
        return info

    @staticmethod
    def _keyword_variants(title, artist):
        variants = []
        if artist:
            variants.append(f"{title} {artist}")
        variants.append(title)
        plain = _BRACKETS.sub("", title).strip()
        if plain and plain != title:
            variants.append(f"{plain} {artist}".strip())
            variants.append(plain)
        seen, out = set(), []
        for v in variants:
            v = re.sub(r"\s+", " ", v).strip()
            if v and v not in seen:
                seen.add(v)
                out.append(v)
        return out

    @staticmethod
    def _pick_best(songs, title, artist, expected_duration=0):
        nt = normalize_song(title)
        artist_keys = {normalize_song(k) for k in re.split(r"[/\s,，、&;]", artist or "") if normalize_song(k)}
        best, best_score, best_title_score = None, -1, 0
        for song in songs:
            if not isinstance(song, dict) or not song.get("id"):
                continue
            ns = normalize_song(song.get("name") or "")
            title_score = 0
            if ns and nt and ns == nt:
                title_score = 100
            elif nt and nt in ns:
                title_score = 55
            elif ns and len(ns) >= 2 and ns in nt:
                title_score = 35
            score = title_score
            if artist_keys:
                artists_text = normalize_song("/".join(a.get("name", "") for a in song.get("artists", [])))
                score += 20 * sum(1 for k in artist_keys if k and k in artists_text)
            duration = (song.get("duration") or 0) / 1000.0
            if duration and duration < 60:
                score -= 40        # 试听片段 / 广告版本
            if expected_duration and duration:
                diff = abs(duration - expected_duration)
                if diff <= 5:
                    score += 45
                elif diff <= 15:
                    score += 20
                elif diff > 60:
                    score -= 25
            if score > best_score:
                best_score, best, best_title_score = score, song, title_score
        if best is None:
            return None
        # 必须有歌名相似度才接受，避免“歌手匹配但歌名完全不同”导致配错歌词
        if best_title_score >= 35:
            return best
        if not artist_keys and best_title_score > 0:
            return best
        return None

    def get_lyric(self, song_id):
        data = self._json(self.LYRIC_URL, {"id": song_id, "lv": 1, "kv": 1, "tv": -1})
        if not isinstance(data, dict):
            return []
        return parse_lrc((data.get("lrc") or {}).get("lyric") or "")

    def song_covers(self, ids):
        """批量取专辑封面（搜索页用）。失败返回空字典，不影响搜索。"""
        ids = [str(x) for x in ids if x]
        out = {}
        for i in range(0, len(ids), 80):
            chunk = [int(x) for x in ids[i:i + 80] if str(x).isdigit()]
            if not chunk:
                continue
            try:
                data = self._json(self.DETAIL_URL, {"ids": json.dumps(chunk)}, timeout=(2.5, 4))
                for song in (data or {}).get("songs") or []:
                    pic = ((song.get("album") or {}).get("picUrl") or "")
                    if pic:
                        out[str(song.get("id"))] = pic
            except Exception:
                continue
        return out


# ==================== 共享状态 ====================
state = {
    "song": "",
    "artist": "",
    "key": "",
    "current": 0.0,
    "total": 0.0,
    "playing": False,
    "connected": False,
    "loading": False,
    "lyrics": [],
    "lyrics_rev": 0,
    "volume": 50,
    "cover": "",
    "muted": False,
    "liked": False,
    "public_url": "",
    "mode": "list",
    "mode_raw": "",
}

command_queue = []
command_lock = threading.Lock()
MODE_REQUEST_LOCK = threading.Lock()
_MODE_REQUEST = None


def enqueue(action, **kwargs):
    with command_lock:
        command_queue.append({"action": action, **kwargs})


# ==================== 歌词缓存与管理 ====================
class LyricsStore:
    def __init__(self, api, limit=600):
        self.api = api
        self.limit = limit
        self.lock = threading.Lock()
        self.cache = read_json(CACHE_FILE, {})
        if not isinstance(self.cache, dict):
            self.cache = {}
        self._gen = 0
        self._dirty = False
        self._save_timer = None

    def request(self, title, artist, expected_duration=0):
        key = f"{title}|{artist}"
        with self.lock:
            entry = self.cache.get(key)
        if entry and entry.get("lyrics") and not self._is_placeholder(entry["lyrics"]):
            self._apply([(int(t), str(x)) for t, x in entry["lyrics"]], entry.get("duration") or 0)
            return
        with self.lock:
            self._gen += 1
            gen = self._gen
        threading.Thread(target=self._worker, args=(gen, title, artist, key, expected_duration), daemon=True).start()

    @staticmethod
    def _is_placeholder(lyrics):
        try:
            return len(lyrics) == 1 and str(lyrics[0][1]) in ("未找到歌词", "暂无歌词", "歌词加载失败", "加载歌词…")
        except Exception:
            return False

    def _worker(self, gen, title, artist, key, expected_duration=0):
        try:
            info = self.api.search_song(title, artist, expected_duration)
            if not info:
                self._finish(gen, [(0, "未找到歌词")], 0, key, cache_it=False)
                return
            lyrics = self.api.get_lyric(info["id"])
            if not lyrics:
                self._finish(gen, [(0, "暂无歌词")], info.get("duration", 0), key, cache_it=False)
                return
            self._finish(gen, lyrics, info.get("duration", 0), key, cache_it=True)
        except Exception as exc:
            LOG.exception("歌词加载失败: %s", exc)
            self._finish(gen, [(0, "歌词加载失败")], 0, key, cache_it=False)

    def _finish(self, gen, lyrics, duration, key, cache_it):
        with self.lock:
            if gen != self._gen:
                return
            if cache_it and lyrics:
                self.cache[key] = {
                    "lyrics": [[int(t), str(txt)] for t, txt in lyrics],
                    "duration": int(duration or 0),
                    "ts": time.time(),
                }
                self._dirty = True
            if len(self.cache) > self.limit:
                ordered = sorted(self.cache.items(), key=lambda kv: kv[1].get("ts", 0) or 0, reverse=True)[: self.limit]
                self.cache = dict(ordered)
        if cache_it:
            self._schedule_save()
        self._apply(lyrics, duration)

    def _apply(self, lyrics, duration):
        with STATE_LOCK:
            state["lyrics"] = [[int(t), str(txt)] for t, txt in lyrics]
            state["lyrics_rev"] += 1
            state["loading"] = False
            if duration:
                state["total"] = float(duration)

    def _schedule_save(self):
        with self.lock:
            if self._save_timer is not None:
                self._save_timer.cancel()
            self._save_timer = threading.Timer(1.5, self._save_now)
            self._save_timer.daemon = True
            self._save_timer.start()

    def _save_now(self):
        with self.lock:
            if not self._dirty:
                return
            self._dirty = False
            data = dict(self.cache)
        write_json(CACHE_FILE, data)


# ==================== 音量（后台轮询，避免请求线程反复初始化 COM） ====================
class MacVolumeEndpoint:
    """使用 macOS 系统音量，兼容 iOS/Android 遥控的音量接口。"""
    def _run(self, script):
        return subprocess.run(["osascript", "-e", script], capture_output=True, text=True, timeout=5).stdout.strip()

    def _settings(self):
        raw = self._run("get volume settings")
        volume, muted = 50, False
        import re as _re
        m = _re.search(r"output volume:(\d+)", raw)
        if m:
            volume = int(m.group(1))
        m = _re.search(r"output muted:(true|false)", raw)
        if m:
            muted = m.group(1) == "true"
        return volume, muted

    def GetMasterVolumeLevelScalar(self):
        return self._settings()[0] / 100.0

    def SetMasterVolumeLevelScalar(self, value, _ctx=None):
        self._run(f"set volume output volume {int(round(max(0.0, min(1.0, float(value))) * 100))}")

    def GetMute(self):
        return 1 if self._settings()[1] else 0

    def SetMute(self, value, _ctx=None):
        self._run("set volume output muted " + ("true" if value else "false"))


class VolumePoller(threading.Thread):
    def __init__(self):
        super().__init__(daemon=True)
        self.running = True
        self._lock = threading.Lock()
        self._pending = []
        self._value = 50
        self._muted = False
        self._event = threading.Event()

    def set_volume(self, percent):
        with self._lock:
            self._pending.append(("volume", max(0.0, min(100.0, float(percent)))))
        self._event.set()

    def toggle_mute(self):
        with self._lock:
            self._pending.append(("mute", None))
        self._event.set()

    def snapshot(self):
        with self._lock:
            return self._value, self._muted

    def _endpoint(self):
        if sys.platform == "darwin":
            return MacVolumeEndpoint()
        import comtypes
        from pycaw.pycaw import AudioUtilities
        try:
            comtypes.CoInitialize()
        except Exception:
            pass
        return AudioUtilities.GetSpeakers().EndpointVolume

    def run(self):
        while self.running:
            try:
                endpoint = self._endpoint()
                with self._lock:
                    pending, self._pending = self._pending, []
                # 拖动音量条时只应用最新的那个值，中间值直接丢掉
                last_volume = None
                do_mute = False
                for action, value in pending:
                    if action == "volume":
                        last_volume = value
                    else:
                        do_mute = True
                if last_volume is not None:
                    try:
                        endpoint.SetMasterVolumeLevelScalar(last_volume / 100.0, None)
                    except Exception:
                        pass
                if do_mute:
                    try:
                        endpoint.SetMute(0 if endpoint.GetMute() else 1, None)
                    except Exception:
                        pass
                for action, value in []:
                    try:
                        if action == "volume":
                            endpoint.SetMasterVolumeLevelScalar(value / 100.0, None)
                        elif action == "mute":
                            endpoint.SetMute(0 if endpoint.GetMute() else 1, None)
                    except Exception:
                        pass
                value = round(endpoint.GetMasterVolumeLevelScalar() * 100)
                muted = bool(endpoint.GetMute())
                with self._lock:
                    self._value, self._muted = value, muted
                with STATE_LOCK:
                    state["volume"], state["muted"] = value, muted
            except Exception:
                pass
            # 事件驱动：有待处理指令立刻醒来，空闲时 0.25s 刷新一次
            self._event.wait(0.25)
            self._event.clear()
            if not self.running:
                return


# ==================== 网易云调试端口 ====================
# 端口发现要扫进程和监听端口，单次要 1~3 秒；缓存 60 秒，失败时主动清缓存重发现。
_CDP_BASE_CACHE = {"at": 0.0, "base": ""}


def reset_cdp_base_cache():
    _CDP_BASE_CACHE["at"] = 0.0
    _CDP_BASE_CACHE["base"] = ""


def cdp_http_base():
    """当前真实 CDP 地址；发现失败时退回默认 9222，保持旧行为。"""
    now = time.time()
    cached = _CDP_BASE_CACHE["base"]
    if cached and _CDP_BASE_CACHE["at"] > now:
        return cached
    value = f"http://127.0.0.1:{DEBUG_PORT}"
    if CDP_DISCOVERY:
        try:
            value = cdp_base()
        except Exception:
            pass
    if value:
        _CDP_BASE_CACHE["base"] = value
        _CDP_BASE_CACHE["at"] = now + 60
    return value


def debug_port_open(port=None):
    """端口能响应 /json 就算打开；优先交给自动发现判断。"""
    if port is None and CDP_DISCOVERY:
        try:
            discover_port()
            return True
        except Exception:
            return False
    target = int(port or DEBUG_PORT)
    try:
        with urllib.request.urlopen(f"http://127.0.0.1:{target}/json", timeout=1.5) as resp:
            return bool(resp.read())
    except Exception:
        return False


def free_debug_port():
    """客户端未开调试时，选一个空闲的默认端口去重启。"""
    if CDP_DISCOVERY:
        try:
            return discover_port(force=True).port
        except Exception:
            pass
    for candidate in DEFAULT_DEBUG_PORTS:
        sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        try:
            sock.bind(("127.0.0.1", candidate))
            return candidate
        except OSError:
            continue
        finally:
            sock.close()
    return DEBUG_PORT


NETEASE_PROC_HINTS = ("cloudmusic", "neteaseMusic", "NeteaseMusic")
# GLFriend v1.02 用的就是这两个 Chromium 参数：强制走 OpenGL/ANGLE，绕开 AMD 核显崩溃
GLFRIEND_ARGS = ["--enable-angle-features=disableBlendFuncExtended", "--use-angle=global"]
NETEASE_MAC_APP = "/Applications/NeteaseMusic.app"


def _is_netease_proc(name):
    low = (name or "").lower()
    return any(hint.lower() in low for hint in NETEASE_PROC_HINTS)


def netease_running():
    for proc in psutil.process_iter(["name"]):
        try:
            if _is_netease_proc(proc.info.get("name")):
                return True
        except Exception:
            continue
    return False


def find_netease_exe():
    if sys.platform == "darwin":
        return NETEASE_MAC_APP if os.path.exists(NETEASE_MAC_APP) else None
    for proc in psutil.process_iter(["name", "exe"]):
        try:
            if _is_netease_proc(proc.info.get("name")) and proc.info.get("exe"):
                return proc.info["exe"]
        except Exception:
            continue
    for candidate in NETEASE_EXE_CANDIDATES:
        if os.path.exists(candidate):
            return candidate
    return None


def _kill_netease():
    for proc in psutil.process_iter(["name"]):
        try:
            if _is_netease_proc(proc.info.get("name")):
                proc.terminate()
        except Exception:
            pass
    deadline = time.time() + 3
    while time.time() < deadline and netease_running():
        time.sleep(0.2)
    for proc in psutil.process_iter(["name"]):
        try:
            if _is_netease_proc(proc.info.get("name")):
                proc.kill()
        except Exception:
            pass


def glfriend_enabled():
    """是否给网易云加上 GLFriend 的 OpenGL/ANGLE 参数（默认关闭，由控制台开关控制）。"""
    try:
        with open(os.path.join(APP_DIR, "config.json"), "r", encoding="utf-8") as fh:
            cfg = json.load(fh)
        return bool(cfg.get("netease_glfriend"))
    except Exception:
        return False


def launch_netease_mac(port):
    """macOS：启动网易云并打开调试端口；netease_glfriend 打开时才附加 GLFriend 参数。"""
    args = ["--remote-debugging-port=%d" % port]
    if glfriend_enabled():
        args += GLFRIEND_ARGS
        LOG.info("网易云启动参数包含 GLFriend(OpenGL)")
    subprocess.Popen(["/usr/bin/open", "-n", "-a", NETEASE_MAC_APP, "--args"] + args)


def restart_netease_debug():
    exe = find_netease_exe()
    _kill_netease()
    time.sleep(1.0)
    if not exe:
        LOG.error("找不到网易云可执行文件")
        return False
    port = free_debug_port()
    try:
        if sys.platform == "darwin":
            launch_netease_mac(port)
            LOG.info("网易云已用 GLFriend(OpenGL) 参数 + 调试端口 %s 启动", port)
        else:
            subprocess.Popen([exe, f"--remote-debugging-port={port}"], cwd=os.path.dirname(exe))
            LOG.info("网易云已用调试端口 %s 启动", port)
    except Exception as exc:
        LOG.error("启动网易云失败: %s", exc)
        return False
    deadline = time.time() + 25
    while time.time() < deadline:
        if debug_port_open(port):
            LOG.info("网易云已进入调试模式（端口 %s）", port)
            return True
        time.sleep(0.5)
    return False


# ==================== CDP 控制/状态线程 ====================
CDP_READ_JS = r"""
(function () {
    function pick(selectors) {
        for (var i = 0; i < selectors.length; i++) {
            var nodes = document.querySelectorAll(selectors[i]);
            for (var j = 0; j < nodes.length; j++) {
                var t = (nodes[j].innerText || "").trim();
                if (t) return nodes[j];
            }
        }
        return null;
    }
    var slider = document.querySelector(".StyledSliderContainer_smigcsb input[type='range']")
              || document.querySelector("[class*='SliderContainer'] input[type='range']")
              || document.querySelector("input[type='range']");
    function clean(t) {
        return (t || "").replace(/\s*VIP\s*$/i, "").replace(/^歌手：/, "")
                        .replace(/^专辑：.*$/, "").trim();
    }
    var foot = document.querySelector("footer");
    var titleEl = pick([".main-title", ".track-title", "[class*='TrackTitle']",
                        "[class*='songTitle']", "[class*='SongTitle']"]);
    var artistEl = pick(["footer .author", "[class*='Names_']", ".artist", "[class*='artist']"]);
    var visible = false;
    var pauses = document.querySelectorAll(".cmd-icon-pause");
    for (var pi = 0; pi < pauses.length; pi++) {
        var pb = pauses[pi].closest("button") || pauses[pi];
        var ps = getComputedStyle(pb);
        var pr = pb.getBoundingClientRect();
        if (ps.display !== "none" && ps.visibility !== "hidden" && (pr.width > 4 || pr.height > 4)) {
            visible = true;
            break;
        }
    }
    var tEl = document.querySelector(".curtime-thumb");
    var likedEl = document.querySelector(".cmd-icon-likenumber_red")
               || document.querySelector("[aria-label='likenumber_red']");
    var coverUrl = "";
    try {
        var foot = document.querySelector("footer");
        if (foot) {
            var imgs = foot.querySelectorAll("img");
            for (var k = 0; k < imgs.length; k++) {
                var src = (imgs[k].currentSrc || imgs[k].src || "");
                if (src.indexOf("music.126.net") >= 0) { coverUrl = src; break; }
            }
        }
        if (!coverUrl) {
            var all = document.querySelectorAll("img");
            for (var n = 0; n < all.length; n++) {
                var s2 = (all[n].currentSrc || all[n].src || "");
                var r2 = all[n].getBoundingClientRect();
                if (s2.indexOf("music.126.net") >= 0 && r2.width >= 40 && r2.width <= 260
                    && r2.top > window.innerHeight - 160) { coverUrl = s2; break; }
            }
        }
    } catch (e) {}
    coverUrl = coverUrl.replace(/^orpheus:\/\/cache\/\?/, "")
                        .replace(/thumbnail=\d+y\d+/, "thumbnail=320y320");
    return JSON.stringify({
        val: slider ? parseFloat(slider.value) : null,
        max: slider ? parseFloat(slider.max) : null,
        text: tEl ? tEl.innerText.trim() : "",
        song: clean(titleEl ? titleEl.innerText.trim() : ""),
        artist: clean(artistEl ? artistEl.innerText.trim() : ""),
        playing: visible,
        liked: !!likedEl,
        cover: coverUrl
    });
})()
"""

CDP_SEEK_JS = r"""
(function (sec) {
    sec = Number(sec) || 0;
    var slider = document.querySelector(".StyledSliderContainer_smigcsb input[type='range']")
              || document.querySelector("[class*='SliderContainer'] input[type='range']")
              || document.querySelector("input[type='range']");
    if (slider) {
        var value = String(sec);
        try {
            var fk = Object.keys(slider).find(function (k) { return k.indexOf("__reactInternalInstance") === 0; });
            if (fk && slider[fk].memoizedProps && slider[fk].memoizedProps.onChange) {
                slider[fk].memoizedProps.onChange({ target: { value: value } });
                return true;
            }
        } catch (e) {}
        try {
            var setter = Object.getOwnPropertyDescriptor(window.HTMLInputElement.prototype, "value").set;
            setter.call(slider, value);
            slider.dispatchEvent(new Event("input", { bubbles: true }));
            slider.dispatchEvent(new Event("change", { bubbles: true }));
            return true;
        } catch (e) {}
    }
    var audio = document.querySelector("audio");
    if (audio && isFinite(audio.duration)) {
        try { audio.currentTime = sec; return true; } catch (e) {}
    }
    return false;
})(%s)
"""


# ==================== 客户端界面操作（搜索 / 歌单 / 喜欢） ====================
UI_TYPE_SEARCH_JS = r"""
(function (q) {
    var inp = document.querySelector("input[type='search']");
    if (!inp) return false;
    inp.focus();
    var setter = Object.getOwnPropertyDescriptor(window.HTMLInputElement.prototype, "value").set;
    setter.call(inp, q);
    inp.dispatchEvent(new Event("input", { bubbles: true }));
    inp.dispatchEvent(new Event("change", { bubbles: true }));
    return true;
})(%s)
"""

UI_TRIGGER_SEARCH_JS = r"""
(function () {
    var icon = document.querySelector(".cmd-icon-search")
            || document.querySelector("[class*='icon-search']");
    if (!icon) return false;
    ["mousedown", "mouseup", "click"].forEach(function (t) {
        icon.dispatchEvent(new MouseEvent(t, { bubbles: true, cancelable: true, view: window }));
    });
    return true;
})()
"""

UI_SONG_ROWS_JS = r"""
(function () {
    var cards = [].slice.call(document.querySelectorAll("[data-testid='tid_cell_pc_common_songcard']"));
    var out = [];
    cards.forEach(function (c, idx) {
        if (!(c.offsetWidth || c.offsetHeight)) return;
        var sid = "";
        try { sid = String(JSON.parse(c.getAttribute("data-log") || "{}").params.s_songId || ""); } catch (e) {}
        var titleEl = c.querySelector("[class*='header']") || c.querySelector("[class*='title'], [class*='Title']");
        var artistEl = c.querySelector("[class*='artist'], [class*='Artist']");
        var txt = (c.textContent || "").replace(/\s+/g, " ").trim();
        var durMatch = txt.match(/(\d{1,2}:\d{2})/);
        var spans = [].slice.call(c.querySelectorAll("span"))
            .map(function (s) { return (s.textContent || "").trim(); })
            .filter(Boolean);
        out.push({
            i: idx,
            id: sid,
            title: titleEl ? (titleEl.textContent || "").replace(/\s+/g, " ").trim().slice(0, 60) : (spans[0] || ""),
            artist: artistEl ? (artistEl.textContent || "").replace(/\s+/g, " ").trim().slice(0, 40) : "",
            dur: durMatch ? durMatch[1] : "",
            vip: !!c.querySelector("[class*='qualityTag']"),
            text: txt.slice(0, 90)
        });
    });
    return JSON.stringify(out);
})()
"""

UI_CLICK_ROW_JS = r"""
(function (idx) {
    var cards = [].slice.call(document.querySelectorAll("[data-testid='tid_cell_pc_common_songcard']"))
        .filter(function (c) { return c.offsetWidth || c.offsetHeight; });
    var c = cards[idx];
    if (!c) return false;
    var target = c.querySelector("[class*='btn-play'], [class*='play']")
              || c.querySelector("[class*='tapable'], [class*='Tapable']")
              || c;
    ["mousedown", "mouseup", "click"].forEach(function (t) {
        target.dispatchEvent(new MouseEvent(t, { bubbles: true, cancelable: true, view: window, button: 0 }));
    });
    return true;
})(%s)
"""

UI_CLICK_ID_JS = r"""
(function (id) {
    var el = document.getElementById(id);
    if (!el) return false;
    ["mousedown", "mouseup", "click"].forEach(function (t) {
        el.dispatchEvent(new MouseEvent(t, { bubbles: true, cancelable: true, view: window }));
    });
    return true;
})(%s)
"""

UI_LIKED_JS = r"""
(function () {
    return !!(document.querySelector(".cmd-icon-likenumber_red")
            || document.querySelector("[aria-label='likenumber_red']"));
})()
"""

UI_DAILY_PLAY_JS = r"""
(function () {
    var cards = [].slice.call(document.querySelectorAll("[class*='Card'], [class*='card']"))
        .filter(function (c) {
            var t = (c.textContent || "").replace(/\s+/g, "");
            return t.indexOf("每日推荐") === 0 && (c.offsetWidth || c.offsetHeight);
        });
    cards.sort(function (a, b) { return a.textContent.length - b.textContent.length; });
    var card = cards[0];
    if (!card) return false;
    var btn = card.querySelector("[class*='play'], [class*='Play']") || card;
    ["mousedown", "mouseup", "click"].forEach(function (t) {
        btn.dispatchEvent(new MouseEvent(t, { bubbles: true, cancelable: true, view: window }));
    });
    return true;
})()
"""

UI_PLAY_ALL_JS = r"""
(function () {
    var all = [].slice.call(document.querySelectorAll("button, div, span"));
    for (var i = 0; i < all.length; i++) {
        var n = all[i];
        if (!(n.offsetWidth || n.offsetHeight)) continue;
        var t = (n.textContent || "").replace(/\s+/g, "").trim();
        if (t !== "播放全部" && t !== "全部播放") continue;
        ["mousedown", "mouseup", "click"].forEach(function (e) {
            n.dispatchEvent(new MouseEvent(e, { bubbles: true, cancelable: true, view: window }));
        });
        return true;
    }
    return false;
})()
"""


def _cdp_pages(base):
    with urllib.request.urlopen(base + "/json", timeout=2) as resp:
        return json.loads(resp.read().decode("utf-8", "ignore"))


class CDPSession:
    """一次性 CDP 会话：开一个独立 WebSocket，用完即关，避免与主线程抢连接。"""

    def __enter__(self):
        pages = None
        for attempt in (0, 1):
            base = cdp_http_base()
            try:
                pages = _cdp_pages(base)
                break
            except Exception:
                if attempt == 0:
                    # 缓存里的端口可能已经失效（网易云重开/换端口），清缓存再试一次
                    reset_cdp_base_cache()
                else:
                    raise
        cands = [p for p in (pages or []) if isinstance(p, dict) and p.get("webSocketDebuggerUrl")]
        if not cands:
            raise RuntimeError("没有可用的调试目标")
        preferred = [p for p in cands
                     if any(k in (p.get("url") or "") for k in ("orpheus://", "music.163.com"))]
        url = (preferred or cands)[0]["webSocketDebuggerUrl"]
        self.ws = websocket.create_connection(url, timeout=4, suppress_origin=True)
        self._id = 0
        return self

    def __exit__(self, *exc):
        try:
            self.ws.close()
        except Exception:
            pass
        return False

    def send(self, method, params=None):
        self._id += 1
        mid = self._id
        self.ws.send(json.dumps({"id": mid, "method": method, "params": params or {}}))
        deadline = time.time() + 5
        while True:
            remain = deadline - time.time()
            if remain <= 0:
                raise TimeoutError("CDP 超时")
            self.ws.settimeout(remain)
            raw = self.ws.recv()
            if not raw:
                continue
            msg = json.loads(raw)
            if msg.get("id") == mid:
                return msg

    def eval(self, js):
        msg = self.send("Runtime.evaluate", {"expression": js, "returnByValue": True, "awaitPromise": True})
        res = msg.get("result") or {}
        if "exceptionDetails" in res:
            raise RuntimeError((res["exceptionDetails"].get("text") or "JS 执行失败"))
        return (res.get("result") or {}).get("value")

    def ctrl_key(self, key, code, vk):
        self.send("Input.dispatchKeyEvent", {"type": "keyDown", "modifiers": 2, "key": "Control",
                                            "code": "ControlLeft", "windowsVirtualKeyCode": 17})
        self.send("Input.dispatchKeyEvent", {"type": "keyDown", "modifiers": 2, "key": key,
                                            "code": code, "windowsVirtualKeyCode": vk})
        self.send("Input.dispatchKeyEvent", {"type": "keyUp", "modifiers": 2, "key": key,
                                            "code": code, "windowsVirtualKeyCode": vk})
        self.send("Input.dispatchKeyEvent", {"type": "keyUp", "key": "Control",
                                            "code": "ControlLeft", "windowsVirtualKeyCode": 17})


def ui_search(query, wait=2.2):
    """在客户端里搜索，返回解析后的单曲列表。"""
    with CDPSession() as sess:
        if not sess.eval(UI_TYPE_SEARCH_JS % json.dumps(query, ensure_ascii=False)):
            raise RuntimeError("没找到搜索框")
        time.sleep(0.2)
        sess.eval(UI_TRIGGER_SEARCH_JS)
        rows = []
        deadline = time.time() + wait
        while time.time() < deadline:
            time.sleep(0.3)
            try:
                rows = json.loads(sess.eval(UI_SONG_ROWS_JS) or "[]")
            except Exception:
                rows = []
            if len(rows) >= 3:
                break
        return rows


def ui_play_row(index):
    with CDPSession() as sess:
        return bool(sess.eval(UI_CLICK_ROW_JS % int(index)))


def ui_open_nav(nav_id):
    with CDPSession() as sess:
        return bool(sess.eval(UI_CLICK_ID_JS % json.dumps(nav_id)))


def ui_toggle_like():
    with CDPSession() as sess:
        sess.ctrl_key("l", "KeyL", 76)
        time.sleep(0.5)
        return bool(sess.eval(UI_LIKED_JS))


def ui_read_liked():
    with CDPSession() as sess:
        return bool(sess.eval(UI_LIKED_JS))


def ui_play_playlist(key):
    """key: daily（每日推荐）/ liked（我喜欢的音乐）/ radar（私人雷达）"""
    if key == "liked":
        ui_open_nav("left_nav_myFavoriteMusic")
        time.sleep(1.6)
        with CDPSession() as sess:
            return bool(sess.eval(UI_PLAY_ALL_JS))
    ui_open_nav("left_nav_recommend")
    time.sleep(1.6)
    with CDPSession() as sess:
        return bool(sess.eval(UI_DAILY_PLAY_JS))



# ==================== v1.3：歌单曲目 / 单首点播 / 播放模式（统一走 8000） ====================
JS_OPEN_DAILY_CARD = r"""
(function () {
    var all = [].slice.call(document.querySelectorAll("div,li,a,button"));
    var best = null;
    for (var i = 0; i < all.length; i++) {
        var e = all[i];
        if (!(e.offsetWidth || e.offsetHeight)) continue;
        var t = (e.textContent || "").replace(/\s+/g, "");
        if (t.indexOf("每日推荐") !== 0) continue;
        if (t.length > 14) continue;
        if (!best || t.length < best.len) best = {e: e, len: t.length};
    }
    if (!best) return false;
    ["mousedown", "mouseup", "click"].forEach(function (t) {
        best.e.dispatchEvent(new MouseEvent(t, {bubbles: true, cancelable: true, view: window}));
    });
    return true;
})()
"""

JS_TRACK_ROWS = r"""
(function () {
    var rows = [].slice.call(document.querySelectorAll("[data-testid='tid_table_viewer_row']"));
    var out = [];
    rows.forEach(function (r, idx) {
        if (!(r.offsetWidth || r.offsetHeight)) return;
        var tEl = r.querySelector("h4.title") || r.querySelector("[data-testid='tid_track_title_cell']");
        var artistEl = r.querySelector("[data-testid='tid_tracktitlecell_artist']");
        var durEl = r.querySelector(".td-duration") || r.querySelector("[class*='duration']");
        var imgEl = r.querySelector("img");
        var coverSrc = (imgEl && (imgEl.currentSrc || imgEl.src)) || "";
        if (coverSrc.indexOf("data:") === 0) coverSrc = "";
        if (coverSrc.indexOf("orpheus://") === 0) {
            var hp = coverSrc.indexOf("http");
            if (hp >= 0) coverSrc = coverSrc.slice(hp);
            else coverSrc = "";
        }
        out.push({
            i: idx,
            title: tEl ? (tEl.textContent || "").replace(/\s+/g, " ").trim().slice(0, 80) : "",
            artist: artistEl ? (artistEl.textContent || "").replace(/\s+/g, " ").trim().slice(0, 60) : "",
            dur: durEl ? (durEl.textContent || "").replace(/\s+/g, " ").trim().slice(0, 8) : "",
            cover: coverSrc
        });
    });
    return JSON.stringify(out);
})()
"""

JS_CLICK_TRACK_PLAY = r"""
(function (idx) {
    var rows = [].slice.call(document.querySelectorAll("[data-testid='tid_table_viewer_row']"))
        .filter(function (r) { return r.offsetWidth || r.offsetHeight; });
    var row = rows[idx];
    if (!row) return false;
    var btn = row.querySelector("[data-testid='tid_tableindex_play_btn']");
    if (!btn) return false;
    ["mousedown", "mouseup", "click"].forEach(function (t) {
        btn.dispatchEvent(new MouseEvent(t, {bubbles: true, cancelable: true, view: window}));
    });
    return true;
})(%s)
"""

JS_MODE_STATE = r"""
(function () {
    var box = document.querySelector("[data-testid='tid_playbar_controls'] [data-testid='tid_playmode_btn']");
    if (!box) return JSON.stringify({mode: "", raw: "no-button"});
    var btn = box.querySelector("button") || box;
    var icon = box.querySelector("[class*='cmd-icon']") || box.querySelector("i") || box;
    var cls = icon.getAttribute("class") || "";
    var title = icon.getAttribute("title") || "";
    var aria = (box.getAttribute("aria-label") || box.getAttribute("title") || "");
    var text = (box.textContent || "").replace(/\s+/g, " ").trim();
    var s = [cls, title, aria, text].join(" ").toLowerCase();
    var mode = "";
    if (/single[-_ ]?loop|singleloop/.test(s) || /单曲/.test(s)) mode = "single";
    else if (/shuffle|random/.test(s) || /随机/.test(s)) mode = "shuffle";
    else if (/heartbeat/.test(s) || /心动/.test(s)) mode = "heartbeat";
    else if (/order|sequence/.test(s) || /顺序/.test(s)) mode = "order";
    else if (/loop|repeat|list/.test(s) || /列表|循环/.test(s)) mode = "list";
    return JSON.stringify({mode: mode, raw: [cls, title, aria].join(" | ").slice(0, 300)});
})()
"""

JS_CLICK_MODE = r"""
(function () {
    var box = document.querySelector("[data-testid='tid_playbar_controls'] [data-testid='tid_playmode_btn']");
    if (!box) return false;
    var btn = box.querySelector("button") || box;
    ["mousedown", "mouseup", "click"].forEach(function (t) {
        btn.dispatchEvent(new MouseEvent(t, {bubbles: true, cancelable: true, view: window}));
    });
    return true;
})()
"""

MODE_CYCLE = ("list", "single", "shuffle", "order")
MODE_ALIAS = {
    "list": "list", "loop": "list", "repeat": "list", "列表循环": "list", "列表": "list", "循环": "list",
    "single": "single", "one": "single", "单曲循环": "single", "单曲": "single",
    "shuffle": "shuffle", "random": "shuffle", "随机播放": "shuffle", "随机": "shuffle",
    "order": "order", "sequence": "order", "sequential": "order", "顺序播放": "order", "顺序": "order",
}


def normalize_mode(value):
    return MODE_ALIAS.get(str(value or "").strip().lower(), "")


def parse_mode_state(raw):
    """Return (mode, raw_detail) from JS_MODE_STATE JSON/legacy string."""
    if not raw:
        return "", ""
    try:
        obj = json.loads(raw)
        if isinstance(obj, dict):
            return normalize_mode(obj.get("mode")), str(obj.get("raw") or "")
    except Exception:
        pass
    return normalize_mode(raw), str(raw)[:300]

NAV_FOR_PLAYLIST = {"liked": "left_nav_myFavoriteMusic",
                    "radar": "left_nav_privateFm",
                    "daily": "left_nav_recommend"}


def _open_playlist_with(sess, key):
    """在已开好的 CDP 连接上切页，避免再开一条连接（一次读歌单只连一次）。"""
    sess.eval(UI_CLICK_ID_JS % json.dumps(NAV_FOR_PLAYLIST[key]))
    time.sleep(1.9)
    if key == "daily":
        ok = bool(sess.eval(JS_OPEN_DAILY_CARD))
        time.sleep(2.4)
        return ok
    return True


def ui_open_playlist(key):
    """把客户端界面切到对应歌单页。daily 需要再点一次“每日推荐”卡片。"""
    key = str(key or "daily").strip().lower()
    if key not in NAV_FOR_PLAYLIST:
        key = "daily"
    with CDPSession() as sess:
        return _open_playlist_with(sess, key)


def _read_rows_once(sess):
    try:
        return json.loads(sess.eval(JS_TRACK_ROWS) or "[]")
    except Exception:
        return []


# ---------- 歌单读取缓存：5 分钟内重复打开直接返回，?refresh=1 强制刷新 ----------
TRACKS_TTL = 300
TRACKS_CACHE = {}
TRACKS_LOCKS = {}
TRACKS_LOCK = threading.RLock()
PLAYLIST_PAGE_STATE = {"key": "", "at": 0.0}


def _tracks_cache_get(key):
    now = time.time()
    with TRACKS_LOCK:
        hit = TRACKS_CACHE.get(key)
    if not hit:
        return None
    if hit[0] <= now:
        return None
    return hit[1], now - (hit[0] - TRACKS_TTL)


def _tracks_cache_put(key, rows):
    if not rows:
        return
    with TRACKS_LOCK:
        TRACKS_CACHE[key] = (time.time() + TRACKS_TTL, rows)


def _poll_tracks(sess, seconds):
    rows = []
    deadline = time.time() + seconds
    while time.time() < deadline:
        time.sleep(0.35)
        rows = _read_rows_once(sess)
        if len(rows) >= 5:
            break
    return rows


def ui_read_tracks(key, wait=7.0, refresh=False):
    """读歌单：走缓存，并发合并，切过一次页就 2 分钟内不再重复切。"""
    key = str(key or "daily").strip().lower()
    if key not in NAV_FOR_PLAYLIST:
        key = "daily"
    if not refresh:
        hit = _tracks_cache_get(key)
        if hit:
            return hit[0]
    with TRACKS_LOCK:
        lock = TRACKS_LOCKS.setdefault(key, threading.Lock())
    with lock:
        if not refresh:
            hit = _tracks_cache_get(key)
            if hit:
                return hit[0]
        old = _tracks_cache_get(key)
        rows = []
        with CDPSession() as sess:
            now = time.time()
            need_open = not (PLAYLIST_PAGE_STATE["key"] == key and PLAYLIST_PAGE_STATE["at"] > now)
            if need_open:
                _open_playlist_with(sess, key)
            rows = _poll_tracks(sess, wait if need_open else max(2.5, wait / 2))
            if len(rows) < 5:
                # 页面可能停在了别处（或刷新时重复点导航把列表点没了），完整重切一次
                _open_playlist_with(sess, key)
                more = _poll_tracks(sess, wait / 2)
                if len(more) >= len(rows):
                    rows = more or rows
            if rows:
                PLAYLIST_PAGE_STATE["key"] = key
                PLAYLIST_PAGE_STATE["at"] = time.time() + 120
        if not rows and old:
            LOG.warning("刷新歌单 %s 没读到行，沿用缓存", key)
            return old[0]
        _tracks_cache_put(key, rows)
        return rows


JS_CLICK_TRACK_BY_TEXT = r"""
(function (title, artist) {
    var rows = [].slice.call(document.querySelectorAll("[data-testid='tid_table_viewer_row']"));
    for (var i = 0; i < rows.length; i++) {
        var r = rows[i];
        if (!(r.offsetWidth || r.offsetHeight)) continue;
        var tEl = r.querySelector("h4.title") || r.querySelector("[data-testid='tid_track_title_cell']");
        var aEl = r.querySelector("[data-testid='tid_tracktitlecell_artist']");
        var t = tEl ? (tEl.textContent || "").replace(/\s+/g, " ").trim() : "";
        var a = aEl ? (aEl.textContent || "").replace(/\s+/g, " ").trim() : "";
        if (!t || t.indexOf(title) < 0) continue;
        if (artist && a.indexOf(artist) < 0) continue;
        var btn = r.querySelector("[data-testid='tid_tableindex_play_btn']");
        if (!btn) continue;
        ["mousedown", "mouseup", "click"].forEach(function (e) {
            btn.dispatchEvent(new MouseEvent(e, {bubbles: true, cancelable: true, view: window}));
        });
        return true;
    }
    return false;
})(%s, %s)
"""


def ui_play_playlist_track(key, index, title="", artist=""):
    ui_open_playlist(key)
    time.sleep(2.4)
    with CDPSession() as sess:
        if title:
            try:
                if bool(sess.eval(JS_CLICK_TRACK_BY_TEXT % (json.dumps(title), json.dumps(artist)))):
                    return True
            except Exception:
                pass
        return bool(sess.eval(JS_CLICK_TRACK_PLAY % int(index)))


def ui_read_mode():
    """Fast path: return the mode last seen by the persistent CDP controller."""
    with STATE_LOCK:
        mode = state.get("mode") or ""
    if mode:
        return mode
    try:
        with CDPSession() as sess:
            mode, _ = parse_mode_state(sess.eval(JS_MODE_STATE) or "")
            return mode
    except Exception:
        return ""


def _ui_set_mode_legacy(want):
    with CDPSession() as sess:
        cur, _ = parse_mode_state(sess.eval(JS_MODE_STATE) or "")
        if cur == want:
            return cur
        for _ in range(4):
            sess.eval(JS_CLICK_MODE)
            time.sleep(0.22)
            cur, _ = parse_mode_state(sess.eval(JS_MODE_STATE) or "")
            if cur == want:
                break
        return cur


def ui_set_mode(target):
    want = normalize_mode(target)
    if want not in MODE_CYCLE:
        raise ValueError("不支持的播放模式: %s" % target)
    ctrl = globals().get("cdp_controller")
    if ctrl is not None and getattr(ctrl, "ws", None) is not None:
        try:
            return ctrl.request_mode(want, 4.0)
        except Exception as exc:
            LOG.warning("模式指令通过常驻 CDP 失败，改用临时会话: %s", exc)
    return _ui_set_mode_legacy(want)


class CDPController(threading.Thread):
    def __init__(self, config):
        super().__init__(daemon=True)
        self.config = config
        self.ws = None
        self._msg_id = 0
        self._running = True
        self._restart_tried = False
        self._last_song_key = None
        self._last_playing = None
        self._mode_tick = 0

    # ---------- 连接 ----------
    def _close(self):
        ws, self.ws = self.ws, None
        if ws is not None:
            try:
                ws.close()
            except Exception:
                pass

    def _connect(self):
        try:
            base = cdp_http_base()
            with urllib.request.urlopen(base + "/json", timeout=2) as resp:
                pages = json.loads(resp.read().decode("utf-8", "ignore"))
            candidates = [p for p in pages if isinstance(p, dict) and p.get("webSocketDebuggerUrl")]
            if not candidates:
                return False
            preferred = [p for p in candidates
                         if any(k in (p.get("url") or "") for k in ("orpheus://", "music.163.com"))]
            target = (preferred or candidates)[0]["webSocketDebuggerUrl"]
            self.ws = websocket.create_connection(target, timeout=3, suppress_origin=True)
            LOG.info("已连接网易云调试端口 %s", base)
            return True
        except Exception as exc:
            LOG.debug("CDP 连接失败: %s", exc)
            self.ws = None
            return False

    def _send(self, method, params=None):
        if self.ws is None:
            raise RuntimeError("CDP 未连接")
        self._msg_id += 1
        msg_id = self._msg_id
        self.ws.send(json.dumps({"id": msg_id, "method": method, "params": params or {}}))
        deadline = time.time() + 3
        while True:
            remain = deadline - time.time()
            if remain <= 0:
                raise TimeoutError("CDP 响应超时")
            self.ws.settimeout(remain)
            raw = self.ws.recv()
            if not raw:
                continue
            msg = json.loads(raw)
            if msg.get("id") == msg_id:
                return msg

    def _eval(self, js):
        res = self._send("Runtime.evaluate", {"expression": js, "returnByValue": True})
        return ((res.get("result") or {}).get("result") or {}).get("value")

    def _key(self, key, code, vk, modifiers=0):
        down = {"type": "keyDown", "modifiers": modifiers, "key": key, "code": code,
                "windowsVirtualKeyCode": vk, "nativeVirtualKeyCode": vk}
        up = dict(down, type="keyUp")
        self._send("Input.dispatchKeyEvent", down)
        self._send("Input.dispatchKeyEvent", up)

    BLUR_JS = r"""
    (function () {
        try {
            if (document.activeElement && document.activeElement.blur) document.activeElement.blur();
            if (document.body) document.body.focus();
        } catch (e) {}
        return 1;
    })()
    """

    PLAYING_JS = r""" (function () {
        var els = document.querySelectorAll(".cmd-icon-pause");
        for (var i = 0; i < els.length; i++) {
            var b = els[i].closest("button") || els[i];
            var st = getComputedStyle(b);
            var r = b.getBoundingClientRect();
            if (st.display !== "none" && st.visibility !== "hidden" && (r.width > 4 || r.height > 4)) return 1;
        }
        return 0;
    })()"""

    def _key_ctrl(self, key, code, vk):
        m = 2
        self._send("Input.dispatchKeyEvent", {"type": "keyDown", "modifiers": m, "key": "Control",
                                              "code": "ControlLeft", "windowsVirtualKeyCode": 17})
        self._send("Input.dispatchKeyEvent", {"type": "keyDown", "modifiers": m, "key": key,
                                              "code": code, "windowsVirtualKeyCode": vk, "text": key})
        self._send("Input.dispatchKeyEvent", {"type": "keyUp", "modifiers": m, "key": key,
                                              "code": code, "windowsVirtualKeyCode": vk})
        self._send("Input.dispatchKeyEvent", {"type": "keyUp", "key": "Control",
                                              "code": "ControlLeft", "windowsVirtualKeyCode": 17})

    def _wait_playing_change(self, before, timeout=0.35, step=0.04):
        """40ms 一探：状态一变立刻返回，不再固定死等"""
        deadline = time.time() + timeout
        while time.time() < deadline:
            time.sleep(step)
            try:
                if self._eval(self.PLAYING_JS) != before:
                    return True
            except Exception:
                continue
        return False

    def _toggle_play(self):
        """客户端自带的 Ctrl+P 最稳；不再用鼠标点播放按钮（窗口缩放/改版会点偏）。"""
        try:
            self._eval(self.BLUR_JS)
        except Exception:
            pass
        before = self._eval(self.PLAYING_JS)
        self._key_ctrl("p", "KeyP", 80)
        if self._wait_playing_change(before, 0.35):
            return True
        # 键盘空格兜底，仍然不依赖坐标点击
        self._key(" ", "Space", 32)
        return False

    def _seek(self, sec):
        """进度条走 CDP 直接改 React/input/audio，不做坐标点击。"""
        try:
            ok = self._eval(CDP_SEEK_JS % repr(float(sec)))
        except Exception:
            ok = False
        return bool(ok)

    def _ctrl_arrow(self, right):
        vk = 39 if right else 37
        key = "ArrowRight" if right else "ArrowLeft"
        self._send("Input.dispatchKeyEvent", {"type": "keyDown", "modifiers": 2, "key": "Control",
                                              "code": "ControlLeft", "windowsVirtualKeyCode": 17})
        self._send("Input.dispatchKeyEvent", {"type": "keyDown", "modifiers": 2, "key": key,
                                              "code": key, "windowsVirtualKeyCode": vk})
        self._send("Input.dispatchKeyEvent", {"type": "keyUp", "modifiers": 2, "key": key,
                                              "code": key, "windowsVirtualKeyCode": vk})
        self._send("Input.dispatchKeyEvent", {"type": "keyUp", "key": "Control",
                                              "code": "ControlLeft", "windowsVirtualKeyCode": 17})

    # ---------- 动作 ----------
    def _handle_command(self, cmd):
        action = cmd.get("action")
        if action == "playpause":
            self._toggle_play()
        elif action == "prev":
            self._ctrl_arrow(False)
        elif action == "next":
            self._ctrl_arrow(True)
        elif action == "seek":
            sec = max(0.0, float(cmd.get("sec") or 0))
            self._seek(sec)

    # ---------- 播放模式 ----------
    def _read_mode_now(self):
        raw = self._eval(JS_MODE_STATE) or ""
        mode, detail = parse_mode_state(raw)
        with STATE_LOCK:
            if mode:
                state["mode"] = mode
            state["mode_raw"] = detail
        return mode, detail

    def _wait_mode_change(self, previous, timeout=0.35):
        deadline = time.time() + timeout
        while time.time() < deadline:
            time.sleep(0.035)
            mode, _ = self._read_mode_now()
            if mode and mode != previous:
                return mode
        return previous

    def _apply_mode(self, target):
        """Click the NetEase mode button only until the requested mode is seen."""
        cur, _ = self._read_mode_now()
        if cur == target:
            return cur
        # NetEase cycles on every click; stop as soon as the target appears.
        for _ in range(len(MODE_CYCLE)):
            if cur == target:
                break
            self._eval(JS_CLICK_MODE)
            cur = self._wait_mode_change(cur, 0.35)
        return cur

    def request_mode(self, target, timeout=4.0):
        global _MODE_REQUEST
        if self.ws is None:
            raise RuntimeError("CDP 未连接")
        req = {"target": target, "event": threading.Event(), "result": None, "error": None}
        with MODE_REQUEST_LOCK:
            _MODE_REQUEST = req
        if not req["event"].wait(timeout):
            with MODE_REQUEST_LOCK:
                if _MODE_REQUEST is req:
                    _MODE_REQUEST = None
            raise TimeoutError("模式切换超时")
        if req["error"]:
            raise req["error"]
        return req["result"]

    def _drain_mode_request(self):
        global _MODE_REQUEST
        with MODE_REQUEST_LOCK:
            req, _MODE_REQUEST = _MODE_REQUEST, None
        if req is None:
            return
        try:
            req["result"] = self._apply_mode(req["target"])
        except Exception as exc:
            req["error"] = exc
        finally:
            req["event"].set()

    # ---------- 状态 ----------
    def _read_state(self):
        raw = self._eval(CDP_READ_JS)
        if not raw:
            return
        try:
            data = json.loads(raw)
        except Exception:
            return
        current = data.get("val")
        total = data.get("max")
        if isinstance(total, (int, float)) and total > 36000:      # 个别版本用毫秒
            current = (current / 1000.0) if isinstance(current, (int, float)) else current
            total = total / 1000.0
        if not isinstance(current, (int, float)):
            parts = (data.get("text") or "").split("/")
            if len(parts) >= 2:
                current = _to_sec(parts[0])
                total = _to_sec(parts[1])
        playing = bool(data.get("playing"))
        with STATE_LOCK:
            if isinstance(current, (int, float)):
                state["current"] = float(current)
            if isinstance(total, (int, float)) and total > 0:
                state["total"] = float(total)
            state["playing"] = playing
            state["liked"] = bool(data.get("liked"))
            cover = (data.get("cover") or "").strip()
            if cover:
                state["cover"] = cover
            state["connected"] = True
        if self._last_playing is not None and playing != self._last_playing:
            LOG.info("播放状态: %s", "播放" if playing else "暂停")
        self._last_playing = playing

        title = (data.get("song") or "").strip()
        artist = (data.get("artist") or "").strip()
        self._mode_tick += 1
        if self._mode_tick % 10 == 1:
            try:
                self._read_mode_now()
            except Exception:
                pass
        if title:
            self.set_now_playing(title, artist)

    def set_now_playing(self, title, artist):
        key = song_key(title, artist)
        with STATE_LOCK:
            if key and key == state["key"]:
                return
        with STATE_LOCK:
            state["song"] = title
            state["artist"] = artist
            state["key"] = key
            state["lyrics"] = []
            state["lyrics_rev"] += 1
            state["loading"] = True
            expected_duration = state["total"]
        LOG.info("切歌: %s - %s", title, artist)
        lyrics_store.request(title, artist, expected_duration)

    # ---------- 主循环 ----------
    def run(self):
        while self._running:
            if self.ws is None:
                with STATE_LOCK:
                    state["connected"] = False
                if not self._connect():
                    if not self._restart_tried and not debug_port_open() and self.config.get("auto_restart_debug", True):
                        self._restart_tried = True
                        if netease_running():
                            LOG.info("网易云未开调试端口，自动重启")
                            restart_netease_debug()
                    time.sleep(2)
                    continue
                self._restart_tried = False
            while True:
                with command_lock:
                    cmd = command_queue.pop(0) if command_queue else None
                if cmd is None:
                    break
                try:
                    self._handle_command(cmd)
                except Exception as exc:
                    LOG.warning("命令执行失败: %s", exc)
            try:
                self._read_state()
            except Exception:
                self._close()
            try:
                self._drain_mode_request()
            except Exception:
                pass
            time.sleep(0.1)
        self._close()

    def stop(self):
        self._running = False


def _to_sec(text):
    m = re.match(r"\s*(\d+):(\d+(?:\.\d+)?)", text or "")
    if not m:
        return None
    return int(m.group(1)) * 60 + float(m.group(2))


# ==================== SMTC 歌名检测 ====================
class SMTCThread(threading.Thread):
    def __init__(self):
        super().__init__(daemon=True)
        self.running = True
        self._last = None

    def run(self):
        try:
            from winrt.windows.media.control import (
                GlobalSystemMediaTransportControlsSessionManager as SessionManager,
            )
        except Exception as exc:
            LOG.warning("SMTC 不可用: %s", exc)
            return
        loop = asyncio.new_event_loop()
        asyncio.set_event_loop(loop)
        try:
            manager = loop.run_until_complete(SessionManager.request_async())
        except Exception as exc:
            LOG.warning("SMTC 初始化失败: %s", exc)
            return
        while self.running:
            try:
                session = self._pick(manager)
                if session:
                    info = loop.run_until_complete(session.try_get_media_properties_async())
                    title = (getattr(info, "title", "") or "").strip()
                    artist = (getattr(info, "artist", "") or "").strip()
                    if title:
                        key = song_key(title, artist)
                        if key != self._last:
                            self._last = key
                            with STATE_LOCK:
                                current_key = state["key"]
                            if key != current_key:
                                # 只在 CDP 没给出歌名时兜底，避免两侧写法不同来回切
                                with STATE_LOCK:
                                    has_song = bool(state["song"])
                                if not has_song:
                                    cdp_controller.set_now_playing(title, artist)
            except Exception:
                pass
            for _ in range(4):
                if not self.running:
                    break
                time.sleep(0.05)

    @staticmethod
    def _pick(manager):
        try:
            sessions = list(manager.get_sessions())
        except Exception:
            sessions = []
        for session in sessions:
            try:
                app_id = (session.source_app_user_model_id or "").lower()
            except Exception:
                app_id = ""
            if "cloudmusic" in app_id or "netease" in app_id:
                return session
        try:
            return manager.get_current_session()
        except Exception:
            return None

    def stop(self):
        self.running = False


# ==================== 公网隧道 ====================
URL_RE = re.compile(r"https://[A-Za-z0-9.\-]+\.(?:trycloudflare\.com|loca\.lt|tunnelmole\.net)")


class TunnelManager(threading.Thread):
    """优先 cloudflared；没有则用内置的 localtunnel（需要 Node.js）"""

    def __init__(self, port, on_url, subdomain=""):
        super().__init__(daemon=True)
        self.port = port
        self.on_url = on_url
        self.running = True
        self.proc = None
        self.url = ""
        self._monitor = None
        self.subdomain = (subdomain or "").strip()
        self.use_subdomain = bool(self.subdomain)
        self._reclaim_done = False

    def _set_url(self, url):
        self.url = url or ""
        try:
            self.on_url(self.url)
        except Exception:
            pass
        # localtunnel 在快速重连时偶尔会忽略固定子域名，等旧连接释放后自动抢回来
        if (self.url and self.subdomain and not self._reclaim_done
                and f"{self.subdomain}.loca.lt" not in self.url):
            self._reclaim_done = True
            threading.Thread(target=self._reclaim_subdomain, daemon=True).start()

    def _reclaim_subdomain(self):
        time.sleep(75)
        if (self.running and self.url and self.subdomain
                and f"{self.subdomain}.loca.lt" not in self.url):
            LOG.info("尝试重新获取固定子域名 %s …", self.subdomain)
            proc = self.proc
            if proc is not None:
                try:
                    proc.terminate()
                except Exception:
                    pass

    def _monitor_loop(self):
        """公网隧道进程还在、但地址已经 502/503 时自动重连"""
        fails = 0
        while self.running:
            time.sleep(40)
            url = self.url
            if not url:
                fails = 0
                continue
            ok = False
            try:
                resp = requests.get(url.rstrip("/") + "/api/health", timeout=15, verify=False)
                ok = resp.status_code == 200
            except Exception:
                ok = False
            if ok:
                fails = 0
                continue
            fails += 1
            LOG.warning("公网隧道健康检查失败 (%d/2): %s", fails, url)
            if fails >= 2:
                fails = 0
                proc = self.proc
                LOG.warning("公网隧道已失效，重启隧道进程")
                if proc is not None:
                    try:
                        proc.terminate()
                    except Exception:
                        pass
                self._set_url("")

    def _find_cloudflared(self):
        local = os.path.join(TOOLS_DIR, "cloudflared.exe")
        if os.path.exists(local):
            return local
        return shutil.which("cloudflared")

    def _find_node(self):
        node = shutil.which("node")
        if node:
            return node
        candidates = [
            r"C:\Program Files\nodejs\node.exe",
            r"C:\Program Files (x86)\nodejs\node.exe",
            "/usr/local/bin/node",
            "/opt/homebrew/bin/node",
            "/usr/bin/node",
        ]
        for candidate in candidates:
            if os.path.exists(candidate):
                return candidate
        return None

    def _find_lt(self):
        here = os.path.dirname(os.path.abspath(__file__))
        rel = os.path.join("node_modules", "localtunnel", "bin", "lt.js")
        candidates = [
            os.path.join(TOOLS_DIR, "lt", rel),
            os.path.join(os.path.dirname(here), "lt-mac", rel),
            os.path.join(here, "lt-mac", rel),
            os.path.expanduser(os.path.join("~", "Library", "Application Support", "XiaoLongMusic", "lt-mac", rel)),
        ]
        for candidate in candidates:
            if os.path.exists(candidate):
                return os.path.normpath(candidate)
        return None

    def _command(self):
        cloudflared = self._find_cloudflared()
        if cloudflared:
            return [cloudflared, "tunnel", "--no-autoupdate", "--url", f"http://127.0.0.1:{self.port}"], "cloudflared"
        node = self._find_node()
        lt = self._find_lt()
        if node and lt:
            cmd = [node, lt, "--port", str(self.port), "--local-host", "127.0.0.1"]
            if self.subdomain and self.use_subdomain:
                cmd += ["--subdomain", self.subdomain]
            return cmd, "localtunnel"
        return None, None

    def run(self):
        self._monitor = threading.Thread(target=self._monitor_loop, daemon=True)
        self._monitor.start()
        while self.running:
            cmd, kind = self._command()
            if not cmd:
                LOG.error("未找到可用的公网隧道工具（cloudflared 或 Node.js + localtunnel）")
                self._set_url("")
                time.sleep(30)
                continue
            LOG.info("启动公网隧道（%s）…", kind)
            try:
                kwargs = dict(
                    stdout=subprocess.PIPE,
                    stderr=subprocess.STDOUT,
                    text=True,
                    encoding="utf-8",
                    errors="replace",
                    bufsize=1,
                )
                if os.name == "nt":
                    kwargs["creationflags"] = CREATE_NO_WINDOW
                self.proc = subprocess.Popen(cmd, **kwargs)
            except Exception as exc:
                LOG.error("隧道启动失败: %s", exc)
                self.proc = None
                time.sleep(10)
                continue
            assert self.proc.stdout is not None
            got_url = False
            for line in self.proc.stdout:
                line = line.strip()
                if line:
                    LOG.debug("[%s] %s", kind, line)
                match = URL_RE.search(line)
                if match:
                    got_url = True
                    self._set_url(match.group(0))
            try:
                self.proc.wait(timeout=1)
            except Exception:
                pass
            self.proc = None
            self._set_url("")
            if not got_url and self.use_subdomain and kind == "localtunnel":
                # 固定子域名被占用时退回随机地址
                self.use_subdomain = False
                LOG.warning("固定子域名 %s 不可用，改用随机地址", self.subdomain)
                continue
            if self.running:
                LOG.warning("公网隧道已断开，5 秒后重连")
                time.sleep(5)

    def stop(self):
        self.running = False
        proc, self.proc = self.proc, None
        if proc is not None:
            try:
                proc.terminate()
            except Exception:
                pass


# ==================== 网络与 HTTP ====================
class DeviceRegistrar(threading.Thread):
    """自动检测本机公网地址并上报到账号中心设备列表。"""

    def __init__(self, config, port, token):
        super().__init__(daemon=True)
        self.config = dict(config or {})
        self.port = port
        self.token = token
        self.running = True
        self.last_url = ""
        self.public_ip = ""

    def _detect_ip(self):
        if self.public_ip:
            return self.public_ip
        for url in ("https://api.ipify.org", "https://ifconfig.me/ip"):
            try:
                resp = requests.get(url, timeout=8)
                if resp.status_code == 200 and resp.text.strip():
                    self.public_ip = resp.text.strip()
                    return self.public_ip
            except Exception:
                pass
        return ""

    def _register(self, url):
        account = str(self.config.get("account_base") or "").strip().rstrip("/")
        if not account:
            return False
        device_token = str(self.config.get("account_token") or "").strip()
        if not device_token:
            # 控制台里 GitHub 登录成功后会把 session 写在服务目录，优先用它上报设备
            sess_file = os.path.join(APP_DIR, "console_session.txt")
            try:
                if os.path.exists(sess_file):
                    with open(sess_file, encoding="utf-8") as fh:
                        device_token = fh.read().strip()
            except Exception:
                device_token = ""
        if not device_token:
            device_token = str(self.token or "").strip()
        custom_name = str(self.config.get("device_name") or "").strip()
        name = custom_name or socket.gethostname() or "我的设备"
        payload = {
            "name": name,
            "base_url": url.rstrip("/"),
            "token": self.token,
            "auth_mode": "token",
            "device_type": "macos",
            # 用户在菜单栏里起过名字就强制沿用，不被心跳覆盖
            "force_name": bool(custom_name),
            "public_ip": self._detect_ip(),
        }
        try:
            resp = requests.post(account + "/api/devices/register",
                                 json=payload,
                                 headers={"X-Auth-Token": device_token},
                                 timeout=15, verify=False)
            if resp.status_code == 200:
                LOG.info("已自动上报设备 %s -> %s", name, url)
                return True
            LOG.warning("上报设备失败 (%s): %s", resp.status_code, resp.text[:160])
        except Exception as exc:
            LOG.warning("上报设备失败: %s", exc)
        return False

    def run(self):
        while self.running:
            # 每次循环重新读取开关：控制台修改 config.json 后立即生效
            try:
                with open(os.path.join(APP_DIR, "config.json"), encoding="utf-8") as fh:
                    cfg_now = json.load(fh)
                self.config["upload_public_ip"] = cfg_now.get("upload_public_ip", True)
            except Exception:
                pass
            with STATE_LOCK:
                url = str(state.get("public_url") or "").strip()
            if not bool(self.config.get("upload_public_ip", True)):
                self.last_url = ""
                time.sleep(15)
                continue
            if not url:
                # 自动检测：没有固定隧道时可临时探测公网 IP + 本机端口（仅供日志提示）
                ip = self._detect_ip()
                if ip:
                    LOG.info("检测到公网出口 IP: %s（尚无可用公网隧道）", ip)
                time.sleep(30)
                continue
            if url != self.last_url or not self.last_url:
                if self._register(url):
                    self.last_url = url
            time.sleep(60)


class RemoteServer(ThreadingHTTPServer):
    allow_reuse_address = True
    daemon_threads = True

    def server_bind(self):
        # HTTPServer 默认会调用 socket.getfqdn() 反查主机名，某些网络下会卡十几秒，
        # 这里直接跳过，保证启动即监听。
        socketserver.TCPServer.server_bind(self)
        host, port = self.server_address[:2]
        self.server_name = "localhost"
        self.server_port = port


class Handler(BaseHTTPRequestHandler):
    server_version = "NeteaseRemote/" + APP_VERSION
    protocol_version = "HTTP/1.1"

    # ---------- 基础 ----------
    def log_message(self, fmt, *args):
        LOG.debug("%s - %s", self.client_address[0], fmt % args)

    def _send_bytes(self, status, body, ctype="text/plain; charset=utf-8", extra=None, cache="no-store"):
        self.send_response(status)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", cache)
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Referrer-Policy", "no-referrer")
        for key, value in (extra or {}).items():
            self.send_header(key, value)
        self.end_headers()
        if self.command != "HEAD":
            try:
                self.wfile.write(body)
            except (BrokenPipeError, ConnectionResetError):
                pass

    def _send_json(self, obj, status=200, extra=None):
        body = json.dumps(obj, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
        self._send_bytes(status, body, "application/json; charset=utf-8", extra)

    def _client_ip(self):
        forwarded = self.headers.get("X-Forwarded-For")
        if forwarded:
            return forwarded.split(",")[0].strip()
        return self.client_address[0]

    def _request_token(self):
        query = parse_qs(urlparse(self.path).query)
        token = (query.get("t") or [""])[0]
        if token:
            return token.strip()
        auth = (self.headers.get("Authorization") or "").strip()
        if auth.lower().startswith("bearer "):
            return auth[7:].strip()
        header = self.headers.get("X-Auth-Token")
        if header:
            return header.strip()
        cookies = {}
        for part in (self.headers.get("Cookie") or "").split(";"):
            if "=" in part:
                name, value = part.split("=", 1)
                cookies[name.strip()] = value.strip()
        return cookies.get("nrc_session") or cookies.get("nrc") or ""

    def _oauth_enabled(self):
        return auth_system.is_configured(AUTH_CONFIG)

    def _auth_identity(self, token=None):
        """返回登录用户；OAuth 未配置时兼容旧的 access_token。"""
        candidate = token if token is not None else self._request_token()
        if not candidate:
            return None
        if self._oauth_enabled():
            user = auth_system.session_user(APP_DIR, candidate)
            if user:
                return user
        # 手机/手表带的是账号中心的 GitHub 登录态，本机不认识 → 让账号中心确认一次
        if trust_account_center():
            remote = center_identity_for(candidate)
            if remote:
                return remote
        if hmac.compare_digest(candidate, ACCESS_TOKEN):
            return {"id": 0, "github_id": 0, "github_login": "local", "email": "", "long_lived": True}
        return None

    def _authorized(self, token=None):
        return bool(self._auth_identity(token))

    def _auth_url(self):
        return "/auth/github?redirect_uri=/"

    def _cookie_header(self, token=None, max_age=30 * 24 * 3600, secure=False):
        # 新客户端使用 nrc_session；同时保留 nrc 兼容旧版 Web 页面。
        value = token or ACCESS_TOKEN
        secure_attr = "; Secure" if secure else ""
        return f"nrc_session={value}; Path=/; HttpOnly; SameSite=Lax; Max-Age={max_age}{secure_attr}"

    def _is_https_request(self):
        return (self.headers.get("X-Forwarded-Proto") or "").lower() == "https"

    def _wants_json(self):
        accept = (self.headers.get("Accept") or "").lower()
        return "application/json" in accept or "format=json" in self.path

    # ---------- 路由 ----------
    def do_GET(self):
        parsed = urlparse(self.path)
        route = parsed.path
        if route == "/api/health":
            self._send_json({"ok": True, "version": APP_VERSION, "auth": "github" if self._oauth_enabled() else "token"})
            return
        if route == "/auth/github/device/page":
            flow_id = (parse_qs(parsed.query).get("flow") or [""])[0].strip()
            try:
                info = auth_system.load_device_flow(APP_DIR, flow_id)
            except auth_system.AuthError as exc:
                self._send_json({"ok": False, "error": str(exc)}, 400)
                return
            self._send_device_page(info)
            return
        if route == "/auth/github/device/poll":
            self._handle_device_poll(parsed)
            return
        if route == "/auth/github":
            self._handle_auth_github(parsed)
            return
        if route == "/auth/github/callback":
            self._handle_oauth_callback(parsed)
            return
        if route == "/auth/logout":
            self._handle_logout()
            return
        if route == "/auth/me":
            user = self._auth_identity()
            if not user:
                self._send_json({"ok": False, "need_auth": True, "auth_url": self._auth_url()}, 401)
            else:
                self._send_json({"ok": True, "user": user})
            return
        if route == "/login":
            if self._oauth_enabled():
                self._send_redirect("/auth/github?redirect_uri=/")
            else:
                self._send_login()
            return
        if route == "/":
            query = parse_qs(parsed.query)
            url_token = (query.get("t") or [""])[0].strip()
            if url_token and self._authorized(url_token):
                self._send_bytes(302, b"", "text/plain", extra={"Location": "/", "Set-Cookie": self._cookie_header(url_token, secure=self._is_https_request())})
                return
            if not self._authorized():
                if self._oauth_enabled():
                    self._send_redirect("/auth/github?redirect_uri=/")
                else:
                    self._send_login()
                return
            self._serve_index()
            return
        if route == "/favicon.ico":
            self._send_bytes(204, b"", "image/x-icon")
            return
        if route.startswith("/static/"):
            self._serve_static(route)
            return
        if route.startswith("/api/"):
            if not self._authorized():
                self._send_json({"ok": False, "need_auth": True, "auth_url": self._auth_url()}, 401)
                return
            self._handle_api_get(route, parsed)
            return
        self._send_bytes(404, b"not found")

    def do_POST(self):
        route = urlparse(self.path).path
        try:
            length = int(self.headers.get("Content-Length", 0) or 0)
        except Exception:
            length = 0
        raw = self.rfile.read(length) if length else b""
        try:
            body = json.loads(raw.decode("utf-8") or "{}")
        except Exception:
            body = {}
        if not isinstance(body, dict):
            body = {}

        if route in ("/auth/logout", "/api/auth/logout"):
            self._handle_logout()
            return

        if route == "/api/devices/register":
            # 设备端（Windows 等无 OAuth 的服务器）可用自己的访问口令上报临时公网地址。
            user = self._auth_identity()
            if not user:
                tok = self._request_token()
                if tok:
                    user = auth_system.user_by_device_token(APP_DIR, tok)
                    if not user and tok == ACCESS_TOKEN:
                        user = auth_system.first_user(APP_DIR)
            if not user:
                self._send_json({"ok": False, "need_auth": True}, 401)
                return
            try:
                name = str(body.get("name") or body.get("device_name") or "我的设备")
                base_url = str(body.get("base_url") or "").strip()
                if not base_url:
                    self._send_json({"ok": False, "error": "缺少 base_url"}, 400)
                    return
                tok = str(body.get("token") or self._request_token() or "")
                mode = str(body.get("auth_mode") or ("token" if tok else "session"))
                dtype = str(body.get("device_type") or "mac")
                force = bool(body.get("force_name"))
                did = auth_system.register_device(APP_DIR, user["id"], name, base_url, tok, mode,
                                                  dtype, force)
                self._send_json({"ok": True, "device": {"id": did, "name": name,
                                                       "device_type": dtype,
                                                       "base_url": base_url.rstrip("/")}})
            except Exception as exc:
                self._send_json({"ok": False, "error": str(exc)}, 400)
            return

        if route in ("/api/devices/rename", "/api/device/rename"):
            user = self._auth_identity()
            if not user:
                tok = self._request_token()
                if tok:
                    user = auth_system.user_by_device_token(APP_DIR, tok)
                    if not user and tok == ACCESS_TOKEN:
                        user = auth_system.first_user(APP_DIR)
            if not user:
                self._send_json({"ok": False, "need_auth": True}, 401)
                return
            try:
                did = int(body.get("device_id") or 0)
                auth_system.rename_device(APP_DIR, user["id"], did, str(body.get("name") or ""))
                self._send_json({"ok": True, "device": {"id": did,
                                                       "name": str(body.get("name") or "").strip()}})
            except Exception as exc:
                self._send_json({"ok": False, "error": str(exc)}, 400)
            return

        if route == "/api/devices":
            user = self._auth_identity()
            if not user:
                self._send_json({"ok": False, "need_auth": True}, 401)
                return
            try:
                name = str(body.get("name") or "我的设备")
                base_url = str(body.get("base_url") or "").strip()
                if base_url:
                    auth_system.upsert_device(APP_DIR, user["id"], name, base_url, str(body.get("token") or ""), str(body.get("auth_mode") or "session"))
                self._send_json({"ok": True, "devices": auth_system.list_devices(APP_DIR, user["id"])})
            except Exception as exc:
                self._send_json({"ok": False, "error": str(exc)}, 400)
            return

        if route == "/api/login":
            if self._oauth_enabled():
                self._send_json({"ok": False, "need_auth": True, "error": "请使用 GitHub 登录", "auth_url": self._auth_url()}, 401)
                return
            if not self._allow_login():
                self._send_json({"ok": False, "error": "尝试次数过多，请稍后再试"}, 429)
                return
            token = str(body.get("token") or "").strip()
            if self._authorized(token):
                self._login_failures.pop(self._client_ip(), None)
                self._send_json({"ok": True}, extra={"Set-Cookie": self._cookie_header()})
            else:
                ip = self._client_ip()
                self._login_failures[ip] = (self._login_failures.get(ip, 0) + 1, time.time())
                self._send_json({"ok": False, "error": "口令不正确"}, 401)
            return

        if not self._authorized():
            self._send_json({"ok": False, "need_auth": True, "auth_url": self._auth_url()}, 401)
            return

        if route == "/api/build/upload":
            try:
                name = (parse_qs(urlparse(self.path).query).get("name") or ["build.ipa"])[0]
                name = "".join(c for c in name if c.isalnum() or c in "-._") or "build.ipa"
                if not raw or len(raw) < 1024:
                    self._send_json({"ok": False, "error": "空文件"}, 400)
                    return
                folder = os.path.join(os.path.dirname(os.path.abspath(__file__)), "builds")
                os.makedirs(folder, exist_ok=True)
                path = os.path.join(folder, name)
                with open(path, "wb") as fh:
                    fh.write(raw)
                self._send_json({"ok": True, "file": name, "size": len(raw)})
            except Exception as exc:
                self._send_json({"ok": False, "error": str(exc)}, 502)
            return

        if route in ("/api/playpause", "/api/prev", "/api/next"):
            enqueue(route.rsplit("/", 1)[1])
            self._send_json({"ok": True})
        elif route == "/api/seek":
            try:
                enqueue("seek", sec=max(0.0, float(body.get("sec", 0))))
                self._send_json({"ok": True})
            except Exception as exc:
                self._send_json({"ok": False, "error": str(exc)}, 400)
        elif route == "/api/volume":
            try:
                volume_poller.set_volume(float(body.get("vol", 50)))
                self._send_json({"ok": True})
            except Exception as exc:
                self._send_json({"ok": False, "error": str(exc)}, 400)
        elif route == "/api/mute":
            volume_poller.toggle_mute()
            self._send_json({"ok": True})
        elif route == "/api/like":
            try:
                liked = ui_toggle_like()
                with STATE_LOCK:
                    state["liked"] = liked
                self._send_json({"ok": True, "liked": liked})
            except Exception as exc:
                self._send_json({"ok": False, "error": str(exc)}, 502)
        elif route == "/api/play":
            try:
                index = int(body.get("i", 0))
            except Exception:
                index = 0
            key = str(body.get("key") or "").strip().lower()
            title = str(body.get("title") or "").strip()
            artist = str(body.get("artist") or "").strip()
            try:
                if key in NAV_FOR_PLAYLIST:
                    ok = ui_play_playlist_track(key, index, title, artist)
                else:
                    ok = ui_play_row(index)
                self._send_json({"ok": ok})
            except Exception as exc:
                self._send_json({"ok": False, "error": str(exc)}, 502)
        elif route == "/api/mode":
            target = normalize_mode(body.get("mode"))
            if not target:
                self._send_json({"ok": False, "error": "不支持的 mode"}, 400)
                return
            try:
                mode = ui_set_mode(target)
                with STATE_LOCK:
                    if mode:
                        state["mode"] = mode
                    raw = state.get("mode_raw", "")
                self._send_json({"ok": mode == target, "mode": mode, "target": target, "raw": raw})
            except Exception as exc:
                self._send_json({"ok": False, "error": str(exc)}, 502)
        elif route == "/api/icon":
            b64 = str(body.get("png_b64") or "").strip()
            if not b64:
                self._send_json({"ok": False, "error": "缺少 png_b64"}, 400)
                return
            try:
                import base64 as _b64
                raw = _b64.b64decode(b64 + "=" * (-len(b64) % 4))
                if len(raw) < 64 or len(raw) > 8 * 1024 * 1024:
                    self._send_json({"ok": False, "error": "图片大小异常"}, 400)
                    return
                folder = os.path.join(os.path.dirname(os.path.abspath(__file__)), "custom_icons")
                os.makedirs(folder, exist_ok=True)
                stamp = time.strftime("%Y%m%d-%H%M%S")
                path = os.path.join(folder, "icon-%s.jpg" % stamp)
                with open(path, "wb") as fh:
                    fh.write(raw)
                with open(os.path.join(folder, "latest.txt"), "w", encoding="utf-8") as fh:
                    fh.write(path)
                self._send_json({"ok": True, "file": os.path.basename(path), "size": len(raw)})
            except Exception as exc:
                self._send_json({"ok": False, "error": str(exc)}, 502)
        elif route == "/api/playlist":
            key = str(body.get("key") or "daily").strip().lower()
            if key not in ("daily", "liked", "radar"):
                self._send_json({"ok": False, "error": "key 只能是 daily / liked / radar"}, 400)
                return
            try:
                ok = ui_play_playlist("liked" if key == "liked" else "daily")
                self._send_json({"ok": ok})
            except Exception as exc:
                self._send_json({"ok": False, "error": str(exc)}, 502)
        else:
            self._send_json({"ok": False, "error": "not found"}, 404)

    def do_OPTIONS(self):
        self._send_bytes(204, b"", "text/plain", extra={
            "Allow": "GET, POST, OPTIONS",
            "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
            "Access-Control-Allow-Headers": "Content-Type, X-Auth-Token, Authorization",
        })

    # ---------- API ----------
    def _ensure_account_devices(self, user):
        """把配置里的固定设备写入当前账号，保证 Windows 固定地址始终是第一项。"""
        try:
            import auth_system
            for item in (AUTH_CONFIG.get("devices") or []):
                if not isinstance(item, dict):
                    continue
                auth_system.upsert_device(
                    APP_DIR, user["id"],
                    str(item.get("name") or "我的设备"),
                    str(item.get("base_url") or ""),
                    str(item.get("token") or ""),
                    str(item.get("auth_mode") or "session"),
                )
            # 当前登录的这台 Mac 自动作为 session 设备出现。
            host = (self.headers.get("Host") or "").strip()
            if host and not host.startswith("127.0.0.1") and not host.startswith("localhost"):
                proto = "https" if self._is_https_request() else "http"
                auth_system.upsert_device(APP_DIR, user["id"], "当前 Mac", proto + "://" + host, "", "session")
        except Exception as exc:
            LOG.warning("ensure devices failed: %s", exc)

    def _handle_api_get(self, route, parsed):
        if route == "/api/devices":
            user = self._auth_identity()
            if not user:
                self._send_json({"ok": False, "need_auth": True}, 401)
                return
            self._ensure_account_devices(user)
            self._send_json({"ok": True, "devices": auth_system.list_devices(APP_DIR, user["id"])})
            return
        if route == "/api/state":
            query = parse_qs(parsed.query)
            try:
                rev = int((query.get("rev") or ["-1"])[0])
            except Exception:
                rev = -1
            payload = build_state_payload(rev)
            self._send_json(payload)
        elif route == "/api/seek":
            try:
                sec = float((parse_qs(parsed.query).get("sec") or ["0"])[0])
                enqueue("seek", sec=max(0.0, sec))
                self._send_json({"ok": True})
            except Exception as exc:
                self._send_json({"ok": False, "error": str(exc)}, 400)
        elif route == "/api/lyrics":
            with STATE_LOCK:
                data = list(state["lyrics"])
                rev = state["lyrics_rev"]
            self._send_json({"ok": True, "rev": rev, "lyrics": data})
        elif route == "/api/like":
            try:
                liked = ui_read_liked()
                self._send_json({"ok": True, "liked": liked})
            except Exception as exc:
                self._send_json({"ok": False, "error": str(exc)}, 502)
        elif route == "/api/search":
            query = (parse_qs(parsed.query).get("q") or [""])[0].strip()
            if not query:
                self._send_json({"ok": False, "error": "缺少 q"}, 400)
                return
            try:
                items = ui_search(query)
                try:
                    covers = lyrics_store.api.song_covers([it.get("id") for it in items]) if lyrics_store else {}
                    for it in items:
                        it["cover"] = covers.get(str(it.get("id")), "")
                except Exception:
                    pass
                self._send_json({"ok": True, "q": query, "items": items})
            except Exception as exc:
                self._send_json({"ok": False, "error": str(exc)}, 502)
        elif route == "/api/playlist/tracks":
            qs = parse_qs(parsed.query)
            key = (qs.get("key") or ["daily"])[0].strip().lower()
            refresh = (qs.get("refresh") or ["0"])[0].strip() in ("1", "true", "yes")
            if key not in NAV_FOR_PLAYLIST:
                self._send_json({"ok": False, "error": "key 只能是 daily / liked / radar"}, 400)
                return
            try:
                pre = _tracks_cache_get(key)
                items = ui_read_tracks(key, refresh=refresh)
                age = 0 if refresh or not pre else int(max(0, pre[1]))
                self._send_json({"ok": True, "key": key, "count": len(items), "items": items,
                                 "cached": bool(pre) and not refresh, "age": age})
            except Exception as exc:
                self._send_json({"ok": False, "error": str(exc)}, 502)
        elif route == "/api/mode":
            try:
                mode = ui_read_mode() or "list"
                with STATE_LOCK:
                    raw = state.get("mode_raw", "")
                self._send_json({"ok": True, "mode": mode, "raw": raw})
            except Exception as exc:
                self._send_json({"ok": False, "error": str(exc)}, 502)
        else:
            self._send_json({"ok": False, "error": "not found"}, 404)

    # ---------- GitHub OAuth ----------
    def _send_redirect(self, location, status=302, extra=None):
        headers = {"Location": location}
        if extra:
            headers.update(extra)
        self._send_bytes(status, b"", "text/plain", extra=headers)

    def _handle_auth_github(self, parsed):
        if not self._oauth_enabled():
            self._send_json({"ok": False, "error": "服务端未配置 GitHub OAuth"}, 503)
            return
        query = parse_qs(parsed.query)
        redirect_uri = (query.get("redirect_uri") or [""])[0].strip()
        redirect_uri = auth_system.safe_redirect(redirect_uri)
        cfg = auth_system.get_config(AUTH_CONFIG)
        if not cfg.get("client_secret"):
            # 没有 client_secret 时使用 GitHub Device Flow；客户端仍打开同一个登录 URL。
            try:
                flow = auth_system.start_device_flow(AUTH_CONFIG, APP_DIR, redirect_uri)
            except auth_system.AuthError as exc:
                self._send_json({"ok": False, "error": str(exc)}, 503)
                return
            if self._wants_json():
                self._send_json({"ok": True, "device_flow": True, **flow})
                return
            self._send_device_page(flow)
            return
        try:
            url = auth_system.authorize_url(AUTH_CONFIG, APP_DIR, redirect_uri)
        except auth_system.AuthError as exc:
            self._send_json({"ok": False, "error": str(exc)}, 503)
            return
        if self._wants_json():
            self._send_json({"ok": True, "auth_url": url, "callback_url": auth_system.callback_url(AUTH_CONFIG)})
        else:
            self._send_redirect(url)

    def _send_device_page(self, flow):
        flow_id = html.escape(str(flow.get("flow") or ""), quote=True)
        code = html.escape(str(flow.get("user_code") or ""))
        uri = html.escape(str(flow.get("verification_uri") or "https://github.com/login/device"), quote=True)
        interval = max(5, int(flow.get("interval") or 5))
        page = """<!doctype html><html lang="zh"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>潇潇乐 · GitHub 登录</title>
<style>body{background:#0d0b16;color:#fff;font-family:-apple-system,sans-serif;padding:32px;line-height:1.6}h1{font-size:26px}code{font-size:34px;letter-spacing:4px;background:#221f35;padding:12px 18px;border-radius:12px;display:inline-block}a.btn{display:inline-block;margin-top:16px;padding:12px 18px;background:#e63963;color:#fff;text-decoration:none;border-radius:12px}p{color:#bbb}</style></head>
<body><h1>潇潇乐 · GitHub 登录</h1><p>请在 GitHub 输入下面的验证码：</p><p><code>__CODE__</code></p>
<a class="btn" href="__URI__">打开 GitHub 授权</a>
<p>授权完成后请点浏览器左上角返回本页，本页会自动登录并返回潇潇乐。</p><p id="msg"></p><button class="btn" onclick="tick()">我已授权，继续</button>
<script>
const flow='__FLOW__';
let busy=false;
async function tick(){if(busy)return;busy=true;try{const r=await fetch('/auth/github/device/poll?flow='+encodeURIComponent(flow),{cache:'no-store'});const j=await r.json();if(j.status==='ok'&&j.redirect){location.href=j.redirect;return;}else if(j.status==='expired'){document.getElementById('msg').textContent='验证码过期，请回到潇潇乐重新登录';}else{document.getElementById('msg').textContent='等待 GitHub 授权…';}}catch(e){document.getElementById('msg').textContent='网络中断，正在重试…';}finally{busy=false;}}
tick();setInterval(tick,__INTERVAL__*1000);window.addEventListener('focus',tick);document.addEventListener('visibilitychange',()=>{if(!document.hidden)tick();});
</script></body></html>"""
        page = page.replace("__CODE__", code).replace("__URI__", uri).replace("__FLOW__", flow_id).replace("__INTERVAL__", str(interval))
        self._send_bytes(200, page.encode("utf-8"), "text/html; charset=utf-8")

    def _handle_device_poll(self, parsed):
        flow = (parse_qs(parsed.query).get("flow") or [""])[0].strip()
        try:
            result = auth_system.poll_device_flow(AUTH_CONFIG, APP_DIR, flow)
        except auth_system.AuthError as exc:
            self._send_json({"status": "error", "error": str(exc)}, 400)
            return
        self._send_json(result)

    def _handle_oauth_callback(self, parsed):
        if not self._oauth_enabled():
            self._send_json({"ok": False, "error": "服务端未配置 GitHub OAuth"}, 503)
            return
        query = parse_qs(parsed.query)
        code = (query.get("code") or [""])[0].strip()
        state = (query.get("state") or [""])[0].strip()
        error = (query.get("error") or [""])[0].strip()
        if error:
            self._send_json({"ok": False, "error": "GitHub 授权取消或失败: " + error}, 400)
            return
        if not code or not state:
            self._send_json({"ok": False, "error": "缺少 code 或 state"}, 400)
            return
        try:
            result = auth_system.complete_login(AUTH_CONFIG, APP_DIR, state, code)
        except auth_system.AuthError as exc:
            self._send_json({"ok": False, "error": str(exc)}, 400)
            return
        except Exception as exc:
            LOG.exception("GitHub OAuth 回调异常")
            self._send_json({"ok": False, "error": "GitHub 登录失败: %s" % exc}, 502)
            return
        redirect_uri = auth_system.safe_redirect(result.get("redirect_uri", ""))
        token = result["token"]
        user = result["user"]
        if redirect_uri:
            location = auth_system.append_token(redirect_uri, token, state)
            self._send_redirect(location)
            return
        if self._wants_json():
            self._send_json({
                "ok": True,
                "token": token,
                "expires_at": result["expires_at"],
                "long_lived": result.get("long_lived", False),
                "user": user,
            })
            return
        # Web 浏览器：只设置 HttpOnly Cookie，再把地址里的 token 清掉。
        secure = self._is_https_request()
        self._send_redirect("/", extra={"Set-Cookie": self._cookie_header(token, 30 * 24 * 3600, secure=secure)})

    def _handle_logout(self):
        raw = self._request_token()
        if self._oauth_enabled():
            auth_system.delete_session(APP_DIR, raw)
        cookie = "nrc_session=; Path=/; HttpOnly; SameSite=Lax; Max-Age=0"
        if self.command == "POST" or self._wants_json():
            self._send_json({"ok": True}, extra={"Set-Cookie": cookie})
        else:
            self._send_redirect("/", extra={"Set-Cookie": cookie})

    # ---------- 页面 ----------
    def _serve_index(self):
        path = os.path.join(STATIC_DIR, "index.html")
        try:
            with open(path, "rb") as f:
                body = f.read()
            self._send_bytes(200, body, "text/html; charset=utf-8")
        except FileNotFoundError:
            self._send_bytes(500, "static/index.html 缺失".encode("utf-8"))

    def _serve_static(self, route):
        rel = route[len("/static/"):]
        if not rel or ".." in rel or rel.startswith(("/", "\\")):
            self._send_bytes(404, b"not found")
            return
        path = os.path.join(STATIC_DIR, rel.replace("/", os.sep))
        if not os.path.isfile(path):
            self._send_bytes(404, b"not found")
            return
        ctype = {
            ".html": "text/html; charset=utf-8",
            ".css": "text/css; charset=utf-8",
            ".js": "application/javascript; charset=utf-8",
            ".png": "image/png",
            ".svg": "image/svg+xml",
            ".json": "application/json; charset=utf-8",
            ".wav": "audio/wav",
            ".webmanifest": "application/manifest+json; charset=utf-8",
        }.get(os.path.splitext(path)[1].lower(), "application/octet-stream")
        try:
            with open(path, "rb") as f:
                body = f.read()
            self._send_bytes(200, body, ctype, cache="public, max-age=3600")
        except OSError:
            self._send_bytes(404, b"not found")

    # ---------- 登录限速 ----------
    _login_lock = threading.Lock()
    _login_failures = {}

    def _allow_login(self):
        ip = self._client_ip()
        now = time.time()
        with self._login_lock:
            count, ts = self._login_failures.get(ip, (0, now))
            if now - ts > 60:
                count = 0
            return count < 10

    def _send_login(self):
        body = LOGIN_HTML.replace("{{APP}}", APP_NAME).encode("utf-8")
        self._send_bytes(200, body, "text/html; charset=utf-8")


LOGIN_HTML = """<!DOCTYPE html>
<html lang="zh-CN"><head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
<meta name="theme-color" content="#15161d">
<title>{{APP}}</title>
<style>
*{box-sizing:border-box;-webkit-tap-highlight-color:transparent}
body{margin:0;min-height:100vh;display:flex;align-items:center;justify-content:center;
font-family:-apple-system,"PingFang SC","Microsoft YaHei",sans-serif;
background:radial-gradient(120% 90% at 50% 0%,#2a2d3a 0%,#15161d 55%,#0d0e13 100%);color:#fff;padding:24px}
.card{width:100%;max-width:360px;text-align:center}
h1{font-size:20px;margin:0 0 6px;font-weight:700}
p{font-size:13px;color:#8a90a0;margin:0 0 22px;line-height:1.6}
input{width:100%;padding:14px 16px;border-radius:12px;border:1px solid #3a3e4c;background:#1b1d25;
color:#fff;font-size:17px;outline:none;text-align:center;letter-spacing:2px}
input:focus{border-color:#ffdc00}
button{width:100%;margin-top:14px;padding:13px;border-radius:12px;border:0;background:#ffdc00;color:#111;
font-size:16px;font-weight:700}
.err{min-height:20px;font-size:13px;color:#ff8a8a;margin-top:10px}
</style></head><body>
<div class="card">
  <h1>{{APP}}</h1>
  <p>请输入电脑端 access_token.txt 里的访问口令</p>
  <input id="token" autocomplete="off" autocapitalize="off" spellcheck="false" placeholder="访问口令">
  <button id="go">进入遥控</button>
  <div class="err" id="err"></div>
</div>
<script>
function go(){
  var t=document.getElementById('token').value.trim();
  if(!t) return;
  fetch('/api/login',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({token:t})})
    .then(function(r){return r.json()}).then(function(d){
      if(d.ok){ location.replace('/'); } else { document.getElementById('err').textContent=d.error||'口令不正确'; }
    }).catch(function(){ document.getElementById('err').textContent='网络错误'; });
}
document.getElementById('go').onclick=go;
document.getElementById('token').addEventListener('keydown',function(e){ if(e.key==='Enter') go(); });
</script></body></html>"""


# ==================== 状态构造 / 地址文件 ====================
def build_state_payload(rev=-1):
    with STATE_LOCK:
        lyrics_rev = state["lyrics_rev"]
        payload = {
            "version": APP_VERSION,
            "song": state["song"],
            "artist": state["artist"],
            "current": round(state["current"], 2),
            "total": round(state["total"], 2),
            "playing": state["playing"],
            "connected": state["connected"],
            "loading": state["loading"],
            "lyrics_rev": lyrics_rev,
            "volume": state["volume"],
            "muted": state["muted"],
            "liked": state["liked"],
            "cover": state["cover"],
            "public_url": state["public_url"],
            "mode": state.get("mode", "list"),
        }
        payload["lyrics"] = list(state["lyrics"]) if lyrics_rev != rev else None
    return payload


def update_address_file(port, token, public_url=""):
    ip = get_lan_ip()
    lines = [
        f"局域网: http://{ip}:{port}/?t={token}",
    ]
    if public_url:
        lines.append(f"公网:   {public_url.rstrip('/')}/?t={token}")
    lines += [
        f"本机:   http://127.0.0.1:{port}/?t={token}",
        "",
        f"访问口令: {token}",
        f"更新时间: {time.strftime('%Y-%m-%d %H:%M:%S')}",
    ]
    write_text(ADDRESS_FILE, "\n".join(lines) + "\n")
    for line in lines:
        if line:
            LOG.info("%s", line)


# ==================== 主程序 ====================
ACCESS_TOKEN = ""
volume_poller = None
cdp_controller = None
smtc_thread = None
lyrics_store = None
tunnel_thread = None
device_registrar = None


def main():
    global ACCESS_TOKEN, volume_poller, cdp_controller, smtc_thread, lyrics_store, tunnel_thread, device_registrar
    parser = argparse.ArgumentParser(description=APP_NAME)
    parser.add_argument("--public", action="store_true", help="同时开启公网隧道")
    parser.add_argument("--port", type=int, default=0, help="监听端口")
    args = parser.parse_args()

    load_env_file()
    setup_logging()
    LOG.info("%s v%s 启动，目录 %s", APP_NAME, APP_VERSION, APP_DIR)
    if not CDP_DISCOVERY:
        LOG.warning("端口自动发现不可用（%s），回退固定 9222；请确认 tools\\netease_cdp.py 已拷贝",
                    globals().get("LOG_CDP_IMPORT", "import error"))
    config = load_config()
    globals()["AUTH_CONFIG"] = config
    try:
        auth_system.init_db(APP_DIR)
    except Exception as exc:
        LOG.error("初始化 auth.db 失败: %s", exc)
    port = args.port or int(config.get("port") or DEFAULT_PORT)
    ACCESS_TOKEN = load_token()
    prefer = str(config.get("tunnel_prefer") or "").strip().lower()
    fixed_public = str(config.get("public_url") or "").strip()
    public = bool(args.public or config.get("public"))
    auto_tunnel = bool(config.get("auto_tunnel"))
    if fixed_public:
        public = False
    elif auto_tunnel:
        # 没有固定公网地址、也没有第三方隧道账号时，自动启动免费临时隧道
        public = True
    elif prefer == "none":
        public = False

    write_text(PID_FILE, str(os.getpid()))

    volume_poller = VolumePoller()
    volume_poller.start()

    lyrics_store = LyricsStore(NeteaseAPI(), limit=int(config.get("cache_limit") or 600))
    cdp_controller = CDPController(config)
    cdp_controller.start()

    def _warm_cdp_base():
        # 后台预热一次调试端口发现，第一次读歌单就不用再等 2~3 秒
        try:
            cdp_http_base()
        except Exception:
            pass

    threading.Thread(target=_warm_cdp_base, name="cdp-warmup", daemon=True).start()
    smtc_thread = SMTCThread()
    smtc_thread.start()

    try:
        server = RemoteServer((config.get("host") or "0.0.0.0", port), Handler)
    except OSError as exc:
        LOG.error("端口 %s 启动失败: %s（可能已有实例在运行）", port, exc)
        return 1

    def on_tunnel_url(url):
        with STATE_LOCK:
            state["public_url"] = url or ""
        update_address_file(port, ACCESS_TOKEN, url or "")

    with STATE_LOCK:
        state["public_url"] = fixed_public
    update_address_file(port, ACCESS_TOKEN, fixed_public)
    if public:
        tunnel_thread = TunnelManager(port, on_tunnel_url, config.get("localtunnel_subdomain") or "")
        tunnel_thread.start()
    else:
        if fixed_public:
            LOG.info("固定公网地址: %s（不启动内置隧道）", fixed_public)
        else:
            LOG.info("未开启公网模式；需要公网地址请运行 启动公网遥控.bat")

    # 自动检测并上报公网地址（有 account_base 时生效）
    try:
        device_registrar = DeviceRegistrar(config, port, ACCESS_TOKEN)
        device_registrar.start()
    except Exception as exc:
        LOG.warning("启动设备自动上报失败: %s", exc)

    LOG.info("服务已启动: http://127.0.0.1:%s/?t=%s", port, ACCESS_TOKEN)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        LOG.info("正在退出…")
        if tunnel_thread is not None:
            tunnel_thread.stop()
        if device_registrar is not None:
            device_registrar.running = False
        if cdp_controller is not None:
            cdp_controller.stop()
        if smtc_thread is not None:
            smtc_thread.stop()
        if volume_poller is not None:
            volume_poller.running = False
        server.shutdown()
        server.server_close()
        try:
            if os.path.exists(PID_FILE):
                os.remove(PID_FILE)
        except Exception:
            pass
        if lyrics_store is not None:
            lyrics_store._save_now()
    return 0


if __name__ == "__main__":
    sys.exit(main())
