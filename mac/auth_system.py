# -*- coding: utf-8 -*-
"""GitHub OAuth、用户自动注册与本站 session。

只依赖 Python 标准库和 requests；不修改原有网易云控制逻辑。
数据保存在服务器同目录的 auth.db（SQLite）。
"""
import hashlib
import hmac
import os
import secrets
import sqlite3
import time
from urllib.parse import urlencode, urlparse, parse_qs, urlunparse

import requests


class AuthError(Exception):
    """GitHub 登录流程中的可展示错误。"""


def _db_path(app_dir):
    return os.environ.get("AUTH_DB") or os.path.join(app_dir, "auth.db")


def _connect(app_dir):
    conn = sqlite3.connect(_db_path(app_dir), timeout=10)
    conn.row_factory = sqlite3.Row
    return conn


def init_db(app_dir):
    """建表：users / sessions / oauth_states。重复调用安全。"""
    with _connect(app_dir) as conn:
        conn.execute("PRAGMA journal_mode=WAL")
        conn.execute(
            """CREATE TABLE IF NOT EXISTS users (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                github_id INTEGER NOT NULL UNIQUE,
                github_login TEXT NOT NULL DEFAULT '',
                email TEXT,
                created_at INTEGER NOT NULL
            )"""
        )
        conn.execute(
            """CREATE TABLE IF NOT EXISTS sessions (
                token_hash TEXT PRIMARY KEY,
                user_id INTEGER NOT NULL,
                created_at INTEGER NOT NULL,
                expires_at INTEGER NOT NULL,
                long_lived INTEGER NOT NULL DEFAULT 0,
                FOREIGN KEY(user_id) REFERENCES users(id) ON DELETE CASCADE
            )"""
        )
        conn.execute(
            """CREATE TABLE IF NOT EXISTS oauth_states (
                state TEXT PRIMARY KEY,
                redirect_uri TEXT NOT NULL DEFAULT '',
                created_at INTEGER NOT NULL,
                expires_at INTEGER NOT NULL
            )"""
        )
        conn.execute(
            """CREATE TABLE IF NOT EXISTS device_flows (
                flow_id TEXT PRIMARY KEY,
                device_code TEXT NOT NULL,
                user_code TEXT NOT NULL DEFAULT '',
                verification_uri TEXT NOT NULL DEFAULT '',
                interval INTEGER NOT NULL DEFAULT 5,
                redirect_uri TEXT NOT NULL DEFAULT '',
                created_at INTEGER NOT NULL,
                expires_at INTEGER NOT NULL,
                status TEXT NOT NULL DEFAULT 'pending',
                token TEXT
            )"""
        )
        conn.execute(
            """CREATE TABLE IF NOT EXISTS devices (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                user_id INTEGER NOT NULL,
                name TEXT NOT NULL DEFAULT '',
                base_url TEXT NOT NULL,
                token TEXT NOT NULL DEFAULT '',
                auth_mode TEXT NOT NULL DEFAULT 'session',
                created_at INTEGER NOT NULL,
                updated_at INTEGER NOT NULL,
                last_seen_at INTEGER NOT NULL DEFAULT 0,
                UNIQUE(user_id, base_url),
                FOREIGN KEY(user_id) REFERENCES users(id) ON DELETE CASCADE
            )"""
        )
        conn.execute("CREATE INDEX IF NOT EXISTS idx_sessions_user ON sessions(user_id)")
        conn.execute("CREATE INDEX IF NOT EXISTS idx_devices_user ON devices(user_id)")
        conn.commit()


def _secret():
    # SESSION_SECRET 用来对 session token 做 HMAC；缺失时仍可运行，但重启/泄露风险更高。
    return (os.environ.get("SESSION_SECRET") or "ncremote-local-session-secret").encode("utf-8")


def _hash_token(raw):
    return hmac.new(_secret(), raw.encode("utf-8"), hashlib.sha256).hexdigest()


def get_config(config=None):
    """读取 OAuth 配置；环境变量优先于 config.json。"""
    config = config or {}
    def pick(name, key):
        return (os.environ.get(name) or config.get(key) or "").strip()
    return {
        "client_id": pick("GITHUB_CLIENT_ID", "github_client_id"),
        "client_secret": pick("GITHUB_CLIENT_SECRET", "github_client_secret"),
        "device_flow": (pick("GITHUB_DEVICE_FLOW", "github_device_flow").lower() in ("1", "true", "yes", "on")),
        "session_secret": pick("SESSION_SECRET", "session_secret"),
        "callback_url": pick("CALLBACK_URL", "callback_url"),
        "allowed_ids": pick("GITHUB_ALLOWED_IDS", "github_allowed_ids"),
        "public_url": (config.get("public_url") or "").strip().rstrip("/"),
    }


def is_configured(config=None):
    c = get_config(config)
    return bool(c["client_id"] and (c["client_secret"] or c["device_flow"]))


def callback_url(config=None):
    c = get_config(config)
    if c["callback_url"]:
        return c["callback_url"]
    if c["public_url"]:
        return c["public_url"] + "/auth/github/callback"
    return "/auth/github/callback"


def _allowed_ids(config=None):
    raw = get_config(config).get("allowed_ids", "")
    ids = set()
    for part in raw.replace(";", ",").split(","):
        part = part.strip()
        if part:
            try:
                ids.add(int(part))
            except ValueError:
                pass
    return ids


def cleanup_states(app_dir):
    now = int(time.time())
    with _connect(app_dir) as conn:
        conn.execute("DELETE FROM oauth_states WHERE expires_at < ?", (now,))
        conn.execute("DELETE FROM sessions WHERE expires_at < ?", (now,))
        conn.execute("DELETE FROM device_flows WHERE expires_at < ?", (now,))
        conn.commit()


def create_state(app_dir, redirect_uri=""):
    state = secrets.token_urlsafe(32)
    now = int(time.time())
    with _connect(app_dir) as conn:
        conn.execute(
            "INSERT INTO oauth_states(state, redirect_uri, created_at, expires_at) VALUES(?,?,?,?)",
            (state, redirect_uri or "", now, now + 600),
        )
        conn.commit()
    return state


def consume_state(app_dir, state):
    """一次性消费 state，防止重放和 CSRF。"""
    now = int(time.time())
    with _connect(app_dir) as conn:
        row = conn.execute(
            "SELECT redirect_uri, expires_at FROM oauth_states WHERE state = ?", (state,)
        ).fetchone()
        conn.execute("DELETE FROM oauth_states WHERE state = ?", (state,))
        conn.commit()
    if not row or int(row["expires_at"]) < now:
        raise AuthError("登录状态已过期，请重新发起 GitHub 登录")
    return row["redirect_uri"] or ""


def authorize_url(config, app_dir, redirect_uri=""):
    c = get_config(config)
    if not (c["client_id"] and c["client_secret"]):
        raise AuthError("服务端尚未配置 GITHUB_CLIENT_ID / GITHUB_CLIENT_SECRET")
    state = create_state(app_dir, redirect_uri)
    cb = callback_url(config)
    # 回调地址必须与 GitHub OAuth App 中登记的一致；这里只使用配置值。
    params = {
        "client_id": c["client_id"],
        "redirect_uri": cb,
        "scope": "read:user,user:email",
        "state": state,
        "allow_signup": "true",
    }
    return "https://github.com/login/oauth/authorize?" + urlencode(params)


def _request_proxies():
    # requests 会自动读取 HTTPS_PROXY；这里显式读取以便文档/测试清晰。
    proxy = os.environ.get("HTTPS_PROXY") or os.environ.get("https_proxy")
    return {"https": proxy, "http": os.environ.get("HTTP_PROXY") or os.environ.get("http_proxy")} if proxy else None


def exchange_code(config, code):
    c = get_config(config)
    if not code:
        raise AuthError("GitHub 未返回授权 code")
    try:
        resp = requests.post(
            "https://github.com/login/oauth/access_token",
            data={
                "client_id": c["client_id"],
                "client_secret": c["client_secret"],
                "code": code,
                "redirect_uri": callback_url(config),
            },
            headers={"Accept": "application/json"},
            timeout=20,
            proxies=_request_proxies(),
        )
        resp.raise_for_status()
        data = resp.json()
    except Exception as exc:
        raise AuthError("向 GitHub 换取 access_token 失败: %s" % exc)
    token = data.get("access_token")
    if not token:
        raise AuthError("GitHub 未返回 access_token: %s" % (data.get("error_description") or data.get("error") or "unknown"))
    return token


def fetch_github_user(access_token):
    headers = {
        "Authorization": "Bearer " + access_token,
        "Accept": "application/vnd.github+json",
        "X-GitHub-Api-Version": "2022-11-28",
        "User-Agent": "XiaoLongMusic-Server",
    }
    try:
        resp = requests.get("https://api.github.com/user", headers=headers, timeout=20, proxies=_request_proxies())
        resp.raise_for_status()
        user = resp.json()
    except Exception as exc:
        raise AuthError("读取 GitHub 用户信息失败: %s" % exc)
    email = user.get("email")
    if not email:
        try:
            er = requests.get("https://api.github.com/user/emails", headers=headers, timeout=20, proxies=_request_proxies())
            er.raise_for_status()
            emails = er.json()
            pick = None
            for item in emails if isinstance(emails, list) else []:
                if item.get("primary") and item.get("verified"):
                    pick = item.get("email")
                    break
            email = pick
        except Exception:
            # 邮箱不是登录必需项；/user 没公开邮箱时允许为空。
            email = None
    gid = user.get("id")
    login = user.get("login") or ""
    if not isinstance(gid, int):
        raise AuthError("GitHub 返回的用户 id 无效")
    return {"github_id": gid, "github_login": login, "email": email}


def upsert_user(app_dir, profile):
    now = int(time.time())
    with _connect(app_dir) as conn:
        conn.execute(
            """INSERT INTO users(github_id, github_login, email, created_at)
               VALUES(?,?,?,?)
               ON CONFLICT(github_id) DO UPDATE SET
                 github_login = excluded.github_login,
                 email = excluded.email""",
            (profile["github_id"], profile.get("github_login") or "", profile.get("email"), now),
        )
        row = conn.execute("SELECT * FROM users WHERE github_id = ?", (profile["github_id"],)).fetchone()
        conn.commit()
    return dict(row)


def create_session(app_dir, user_id, long_lived=False):
    raw = secrets.token_urlsafe(48)
    now = int(time.time())
    expires = now + (365 * 24 * 3600 if long_lived else 30 * 24 * 3600)
    with _connect(app_dir) as conn:
        conn.execute(
            "INSERT INTO sessions(token_hash, user_id, created_at, expires_at, long_lived) VALUES(?,?,?,?,?)",
            (_hash_token(raw), user_id, now, expires, 1 if long_lived else 0),
        )
        conn.commit()
    return raw, expires


def session_user(app_dir, raw):
    if not raw or len(raw) < 16:
        return None
    now = int(time.time())
    h = _hash_token(raw)
    with _connect(app_dir) as conn:
        row = conn.execute(
            """SELECT s.expires_at, s.long_lived, u.id, u.github_id, u.github_login, u.email, u.created_at
               FROM sessions s JOIN users u ON u.id = s.user_id
               WHERE s.token_hash = ?""",
            (h,),
        ).fetchone()
    if not row:
        return None
    if int(row["expires_at"]) < now:
        delete_session(app_dir, raw)
        return None
    return {
        "id": row["id"],
        "github_id": row["github_id"],
        "github_login": row["github_login"],
        "email": row["email"],
        "created_at": row["created_at"],
        "long_lived": bool(row["long_lived"]),
    }


def delete_session(app_dir, raw):
    if not raw:
        return
    with _connect(app_dir) as conn:
        conn.execute("DELETE FROM sessions WHERE token_hash = ?", (_hash_token(raw),))
        conn.commit()


def user_by_device_token(app_dir, token):
    """用设备自带口令查所属账号（用于 Windows/无 OAuth 设备自动上报公网地址）。"""
    token = (token or "").strip()
    if not token:
        return None
    with _connect(app_dir) as conn:
        row = conn.execute("SELECT user_id FROM devices WHERE token=? ORDER BY id LIMIT 1", (token,)).fetchone()
        if not row:
            return None
        user = conn.execute("SELECT * FROM users WHERE id=?", (row["user_id"],)).fetchone()
    return dict(user) if user else None


def first_user(app_dir):
    with _connect(app_dir) as conn:
        row = conn.execute("SELECT * FROM users ORDER BY id LIMIT 1").fetchone()
    return dict(row) if row else None


def register_device(app_dir, user_id, name, base_url, token="", auth_mode="token"):
    """按设备名更新已有设备地址；新设备则插入。用于自动检测到的新临时公网地址。"""
    base = (base_url or "").strip().rstrip("/")
    if not base:
        raise AuthError("设备地址不能为空")
    name = (name or "").strip() or "我的设备"
    auth_mode = auth_mode if auth_mode in ("session", "token") else "token"
    now = int(time.time())
    with _connect(app_dir) as conn:
        row = conn.execute("SELECT id FROM devices WHERE user_id=? AND name=?", (user_id, name)).fetchone()
        if row:
            conn.execute("UPDATE devices SET base_url=?, token=?, auth_mode=?, updated_at=?, last_seen_at=? WHERE id=?",
                         (base, token or "", auth_mode, now, now, row["id"]))
            did = row["id"]
        else:
            cur = conn.execute(
                "INSERT INTO devices(user_id,name,base_url,token,auth_mode,created_at,updated_at,last_seen_at) VALUES(?,?,?,?,?,?,?,?)",
                (user_id, name, base, token or "", auth_mode, now, now, now))
            did = cur.lastrowid
        conn.commit()
    return did


def upsert_device(app_dir, user_id, name, base_url, token="", auth_mode="session"):
    """把设备写入账号；同一账号同一 base_url 只保留一条。"""
    base = (base_url or "").strip().rstrip("/")
    if not base:
        raise AuthError("设备地址不能为空")
    name = (name or "").strip() or "我的设备"
    auth_mode = auth_mode if auth_mode in ("session", "token") else "session"
    now = int(time.time())
    with _connect(app_dir) as conn:
        row = conn.execute("SELECT id FROM devices WHERE user_id=? AND base_url=?", (user_id, base)).fetchone()
        if row:
            conn.execute("UPDATE devices SET name=?, token=?, auth_mode=?, updated_at=?, last_seen_at=? WHERE id=?",
                         (name, token or "", auth_mode, now, now, row["id"]))
            did = row["id"]
        else:
            cur = conn.execute(
                "INSERT INTO devices(user_id,name,base_url,token,auth_mode,created_at,updated_at,last_seen_at) VALUES(?,?,?,?,?,?,?,?)",
                (user_id, name, base, token or "", auth_mode, now, now, now))
            did = cur.lastrowid
        conn.commit()
    return did


def list_devices(app_dir, user_id):
    with _connect(app_dir) as conn:
        rows = conn.execute("SELECT id,name,base_url,token,auth_mode,last_seen_at FROM devices WHERE user_id=? ORDER BY id", (user_id,)).fetchall()
    return [dict(r) for r in rows]


def delete_device(app_dir, user_id, device_id):
    with _connect(app_dir) as conn:
        conn.execute("DELETE FROM devices WHERE id=? AND user_id=?", (device_id, user_id))
        conn.commit()


def complete_login(config, app_dir, state, code):
    """校验 state -> code 换 token -> 取 GitHub 用户 -> 自动注册 -> 发本站 session。"""
    redirect_uri = consume_state(app_dir, state)
    access = exchange_code(config, code)
    profile = fetch_github_user(access)
    allowed = _allowed_ids(config)
    if allowed and profile["github_id"] not in allowed:
        raise AuthError("此 GitHub 账号不在服务端白名单中")
    user = upsert_user(app_dir, profile)
    # 配置白名单时使用长期 token（自用场景）；否则 30 天。
    long_lived = bool(allowed)
    token, expires = create_session(app_dir, user["id"], long_lived)
    return {"token": token, "expires_at": expires, "user": user, "redirect_uri": redirect_uri, "long_lived": long_lived}


def start_device_flow(config, app_dir, redirect_uri=""):
    """启动 GitHub Device Flow，返回展示给用户的 code 与轮询 flow_id。"""
    c = get_config(config)
    if not c["client_id"]:
        raise AuthError("服务端尚未配置 GITHUB_CLIENT_ID")
    try:
        resp = requests.post(
            "https://github.com/login/device/code",
            data={"client_id": c["client_id"], "scope": "read:user,user:email"},
            headers={"Accept": "application/json"},
            timeout=20,
            proxies=_request_proxies(),
        )
        resp.raise_for_status()
        data = resp.json()
    except Exception as exc:
        raise AuthError("申请 GitHub 设备验证码失败: %s" % exc)
    device_code = data.get("device_code")
    user_code = data.get("user_code")
    if not device_code or not user_code:
        raise AuthError("GitHub 未返回设备验证码: %s" % (data.get("error_description") or data.get("error") or "unknown"))
    now = int(time.time())
    flow_id = secrets.token_urlsafe(24)
    interval = int(data.get("interval") or 5)
    expires = now + int(data.get("expires_in") or 900)
    with _connect(app_dir) as conn:
        conn.execute(
            """INSERT INTO device_flows(flow_id, device_code, user_code, verification_uri, interval, redirect_uri, created_at, expires_at)
               VALUES(?,?,?,?,?,?,?,?)""",
            (flow_id, device_code, user_code, data.get("verification_uri") or "https://github.com/login/device",
             interval, redirect_uri or "", now, expires),
        )
        conn.commit()
    return {"flow": flow_id, "user_code": user_code,
            "verification_uri": data.get("verification_uri") or "https://github.com/login/device",
            "interval": interval, "expires_in": int(data.get("expires_in") or 900)}


def load_device_flow(app_dir, flow_id):
    """读取设备登录流程的展示信息（验证码、GitHub 验证地址、轮询间隔）。"""
    if not flow_id:
        raise AuthError("缺少 flow")
    with _connect(app_dir) as conn:
        row = conn.execute("SELECT * FROM device_flows WHERE flow_id = ?", (flow_id,)).fetchone()
    if not row:
        raise AuthError("设备登录流程不存在或已过期")
    return {
        "flow_id": row["flow_id"],
        "user_code": row["user_code"],
        "verification_uri": row["verification_uri"] or "https://github.com/login/device",
        "interval": max(5, int(row["interval"] or 5)),
        "redirect_uri": row["redirect_uri"] or "",
        "expires_at": row["expires_at"],
    }


def poll_device_flow(config, app_dir, flow_id):
    """轮询 GitHub Device Flow；授权后自动注册并返回 redirect/token。"""
    if not flow_id:
        raise AuthError("缺少 flow")
    now = int(time.time())
    with _connect(app_dir) as conn:
        row = conn.execute("SELECT * FROM device_flows WHERE flow_id = ?", (flow_id,)).fetchone()
    if not row:
        raise AuthError("设备登录流程不存在或已过期")
    if row["status"] == "done" and row["token"]:
        redirect_uri = safe_redirect(row["redirect_uri"])
        return {"status": "ok", "token": row["token"],
                "redirect": append_token(redirect_uri, row["token"], flow_id) if redirect_uri else ""}
    if int(row["expires_at"]) < now:
        with _connect(app_dir) as conn:
            conn.execute("UPDATE device_flows SET status = 'expired' WHERE flow_id = ?", (flow_id,))
            conn.commit()
        raise AuthError("设备登录已过期，请重新发起")
    c = get_config(config)
    try:
        resp = requests.post(
            "https://github.com/login/oauth/access_token",
            data={"client_id": c["client_id"], "device_code": row["device_code"],
                  "grant_type": "urn:ietf:params:oauth:grant-type:device_code"},
            headers={"Accept": "application/json"},
            timeout=20,
            proxies=_request_proxies(),
        )
        resp.raise_for_status()
        data = resp.json()
    except Exception as exc:
        raise AuthError("轮询 GitHub 授权失败: %s" % exc)
    access = data.get("access_token")
    if not access:
        err = data.get("error") or ""
        if err in ("authorization_pending", "slow_down", "expired_token"):
            return {"status": "pending" if err != "expired_token" else "expired", "error": err}
        raise AuthError("GitHub 授权未完成: %s" % (data.get("error_description") or err or "unknown"))
    profile = fetch_github_user(access)
    allowed = _allowed_ids(config)
    if allowed and profile["github_id"] not in allowed:
        raise AuthError("此 GitHub 账号不在服务端白名单中")
    user = upsert_user(app_dir, profile)
    token, expires = create_session(app_dir, user["id"], bool(allowed))
    with _connect(app_dir) as conn:
        conn.execute("UPDATE device_flows SET status = 'done', token = ? WHERE flow_id = ?", (token, flow_id))
        conn.commit()
    redirect_uri = safe_redirect(row["redirect_uri"])
    return {"status": "ok", "token": token, "expires_at": expires, "user": user,
            "redirect": append_token(redirect_uri, token, flow_id) if redirect_uri else ""}


def safe_redirect(uri):
    """只允许 App 自定义 scheme 或本机 loopback，避免开放重定向。"""
    if not uri:
        return ""
    if "\r" in uri or "\n" in uri:
        return ""
    p = urlparse(uri)
    if p.scheme in ("ncremote", "ncremote-auth"):
        return uri
    if p.scheme in ("http", "https") and p.hostname in ("127.0.0.1", "localhost"):
        return uri
    return ""


def append_token(redirect_uri, token, state):
    p = urlparse(redirect_uri)
    q = parse_qs(p.query, keep_blank_values=True)
    q["token"] = [token]
    q["state"] = [state]
    query = urlencode({k: v[-1] for k, v in q.items()})
    return urlunparse((p.scheme, p.netloc, p.path, p.params, query, p.fragment))
