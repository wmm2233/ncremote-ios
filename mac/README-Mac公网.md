# Mac 端网易云公网遥控（0.2.5beta）

## 网易云启动（必须使用 GLFriend 参数 + 调试端口）

```bash
open -a /Applications/NeteaseMusic.app --args \
  --enable-angle-features=disableBlendFuncExtended \
  --use-angle=global \
  --remote-debugging-port=9222
```

## 服务

- `com.wmm.ncremote.server`：`server.py`，端口 8000。
- `com.wmm.ncremote.tunnel`：可选，按 `tunnel_prefer` 启动；有固定 `public_url` 时优先固定地址。
- 账号中心：`https://xiaolongmusic.xlcreation.cn`。
- GitHub 登录使用 Device Flow：点击“使用 GitHub 登录”后显示验证码并复制，浏览器打开 `https://github.com/login/device` 输入验证码授权，Mac 控制台会自动轮询并在成功后显示 GitHub 账号与设备列表。

## 登录与开关

- 控制台设置中的“上传公网 IP”开关对应 `config.json` 的 `upload_public_ip`；关闭后服务端不再向账号中心上报本机公网地址。
- “移除”按钮可把指定设备从账号设备列表中删除。
- 控制台版本 0.2.5beta，登录验证码请求超时 60 秒，轮询超时 40 秒。

## 构建控制台

```bash
cd console
swiftc -O -framework Cocoa Console.swift -o /tmp/XiaoLongConsole
```

将二进制放入 `潇潇乐控制台.app/Contents/MacOS/XiaoLongConsole`，更新 Info.plist 版本后重建 DMG。
