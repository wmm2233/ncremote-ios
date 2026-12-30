# Mac 端网易云公网遥控

## 一键安装（推荐）

下载 Release 的 `XiaoLongMusic-Mac-2.9.0.dmg`，把「潇潇乐 Mac服务.app」拖进 Applications 并打开。App 会自动安装 server、localtunnel 固定子域、网易云 GLFriend 兼容启动项，并在桌面生成「启动Mac公网遥控.command」。

需要电脑已安装 Python 3、Node.js 和网易云音乐。

## 菜单栏控制台

安装后菜单栏会出现潇潇乐的图标，点开可以：

- 查看服务运行状态
- 打开公网控制页
- 复制公网地址 / 局域网地址 / 访问口令
- 一键重启服务、关闭服务
- 以 GLFriend 兼容参数重启网易云
- 查看服务日志、打开安装目录
- 退出菜单栏控制台（服务仍在后台运行）

控制台 App 位于 `~/Applications/潇潇乐控制台.app`，安装脚本会创建 `com.wmm.ncremote.menubar` 登录启动项。没有 Apple 开发者签名，首次打开请右键 App → 打开。

# Mac 端网易云公网遥控

## 公网地址（固定子域）

    https://wmm2233-mac-2026.loca.lt/?t=E4S2_8w2JBke

在潇潇乐设置页粘贴整条地址，或手动填：

    https://wmm2233-mac-2026.loca.lt
    E4S2_8w2JBke

## 启动网易云（必须带 GLFriend 兼容参数 + 调试端口）

    open -a /Applications/NeteaseMusic.app --args \
      --enable-angle-features=disableBlendFuncExtended \
      --use-angle=global \
      --remote-debugging-port=9222

桌面双击「启动Mac公网遥控.command」会完成以上启动并拉起 launchd 服务。

## 后台服务（已安装 launchd，开机自动启动）

- `com.wmm.ncremote.netease`：按 GLFriend 参数启动网易云，并开启 CDP 9222。
- `com.wmm.ncremote.server`：运行 `server-update/server.py`，端口 8000。
- `com.wmm.ncremote.tunnel`：运行 localtunnel，固定子域 `wmm2233-mac-2026`。

查看状态：

    launchctl list | grep ncremote
    curl http://127.0.0.1:8000/api/health
    curl https://wmm2233-mac-2026.loca.lt/api/health

日志：

    /Users/wmm2233/Documents/default-workspace/server-update/server.log
    /tmp/ncr-mac-server-launchd.log
    /tmp/ncr-mac-tunnel-launchd.log

## 说明

- Mac 系统无音频输出设备时，`osascript` 读不到系统音量，音量条会停在 50；播放/暂停、上一首/下一首、进度、歌词、播放模式不受影响。
- 公网地址依赖 localtunnel 子域，若长期 502/503，先确认网易云和上述 launchd 服务仍在运行。
