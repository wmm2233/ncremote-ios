# GitHub OAuth 鉴权

服务端版本 `2.3` 起支持 GitHub OAuth。用户首次授权时自动在 SQLite `auth.db` 中创建账号，
之后使用本站 session token；不需要独立注册页。

## 1. 创建 GitHub OAuth App

GitHub → Settings → Developer settings → OAuth Apps → New OAuth App：

- Homepage URL：你的服务地址，例如 `https://your-domain.example`
- Authorization callback URL：**必须**与 `.env` 的 `CALLBACK_URL` 完全一致，例如
  `https://your-domain.example/auth/github/callback`

把 Client ID / Client Secret 写入服务端同目录 `.env`（可从 `.env.example` 复制）。
`GITHUB_CLIENT_SECRET` 只在服务端使用，不会下发给客户端。

## 1.1 无 Client Secret 的 Device Flow（可选）

首次配置也可不填写 `GITHUB_CLIENT_SECRET`：在 GitHub OAuth App 设置中勾选 **Enable Device Flow**，
并在 `.env` 设置 `GITHUB_DEVICE_FLOW=1`。客户端打开 `/auth/github` 后会显示 8 位验证码，
用户在 GitHub 输入并授权后自动完成登录；iOS/Android 不需要额外改动。

## 2. 启动

```bash
cd <server.py 所在目录>   # 本仓库为 mac/；本机分发目录为 server-update/
cp .env.example .env
# 编辑 .env
python3 server.py
```

启动日志会显示 `GitHub OAuth: enabled`（未配置时保持旧口令模式，便于迁移）。
数据库 `auth.db` 自动创建，表：

- `users(id, github_id UNIQUE, github_login, email, created_at)`
- `sessions(token_hash, user_id, created_at, expires_at, long_lived)`
- `oauth_states(state, redirect_uri, created_at, expires_at)`

`github_id` 是永久第三方关联键；`github_login` 可改名。邮箱使用
`/user/emails` 中 `primary=true && verified=true` 的地址。

## 3. 全端接口约定

### 浏览器 / Web

1. 打开 `/` → 未登录时 302 到 `/auth/github?redirect_uri=/`。
2. GitHub 回调 `/auth/github/callback` 校验 state、换 access_token、自动注册，
   成功后设置 `nrc_session` HttpOnly / SameSite=Lax cookie，再 302 回 `/`。
3. 后续请求自动带 cookie；`/auth/logout` 清 cookie 并删除服务端 session。

### iOS / Android / Mac / Windows 原生客户端

统一流程：

1. `GET {base}/auth/github?redirect_uri=ncremote://auth/callback`
   （iOS 用 `ASWebAuthenticationSession(callbackURLScheme: "ncremote")`；
   Android 用 `ACTION_VIEW` + 浏览器，Manifest 注册 `ncremote://auth`）。
2. GitHub 登录完成后服务端 302 到 `ncremote://auth/callback?token=<session>&state=<state>`。
3. 客户端保存 `session`（不是 GitHub access_token）。后续 API 请求携带：
   - `Authorization: Bearer <session>`
   - 或 `X-Auth-Token: <session>`
   - 或 `?t=<session>`（兼容旧调用）
4. 退出：`POST {base}/auth/logout` 后清本地 session。
5. 未登录调用 `/api/*` 返回 `401 {"ok":false,"need_auth":true,"auth_url":"/auth/github?redirect_uri=/"}`。
   公开接口：`/api/health`、`/auth/*`。
6. 可复制桌面地址 `/auth/github?format=json` 获取 `auth_url`，但浏览器/原生推荐直接 302。

旧版 `ACCESS_TOKEN` 在未配置 OAuth 时仍可作为口令使用；一旦配置了 OAuth，
旧口令不再绕过登录。客户端若仍拿到旧 `token` 字段，未配置 OAuth 时可继续工作。

### Apple Watch

- 不打开 GitHub 授权页，不单独登录。
- iOS 通过 WatchConnectivity `updateApplicationContext` / `sendMessage` 同步
  `base`、`session`、`token`；`ncr.session` 是首选凭证。
- Watch 请求 `/api/*` 时带 `Authorization: Bearer <session>`（兼容 `X-Auth-Token`）。
- iPhone 退出登录会同步空 session，Watch 清本地 token 并提示“请在 iPhone 上登录”。

## 4. 配置项

| 变量 | 必填 | 说明 |
|---|---|---|
| `GITHUB_CLIENT_ID` | 是 | OAuth App Client ID |
| `GITHUB_CLIENT_SECRET` | 是 | 仅服务端使用 |
| `SESSION_SECRET` | 建议 | HMAC session token；缺失会使用内置默认值 |
| `CALLBACK_URL` | 是 | 与 OAuth App 登记的回调完全一致 |
| `GITHUB_ALLOWED_IDS` | 否 | 逗号分隔数字 GitHub id；配置后仅白名单可登录且发长期 session |
| `HTTPS_PROXY` | 否 | 服务器访问 github.com 的代理 |
| `AUTH_DB` | 否 | SQLite 路径 |

## 5. 安全注意

- OAuth `state` 一次性、10 分钟过期，防 CSRF/重放。
- 自定义 scheme 只允许 `ncremote://`、`ncremote-auth://`、`http://localhost`/`127.0.0.1`，避免开放重定向。
- session token 随机生成，数据库只保存 HMAC 后的 hash；Web 只放 HttpOnly cookie。
- Client Secret 不写日志、不返回客户端。
- 建议生产环境使用 HTTPS，并备份 `auth.db`（删除该文件会让所有用户重新登录）。
