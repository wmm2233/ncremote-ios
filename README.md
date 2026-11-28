# 网易云遥控 · iOS 原生客户端

用 iPhone 的锁屏、控制中心、AirPods 媒体键直接控制电脑上的网易云音乐，并在灵动岛 / 锁屏显示正在播放的歌曲。
电脑端复用 `D:\工作目录\555\server.py`，不需要改动服务端。

## 目录结构

```
ios-app/
├── project.yml                     XcodeGen 工程定义
├── Shared/
│   ├── SongActivityAttributes.swift Live Activity 数据结构
│   ├── RemoteCommand.swift          与电脑端 /api/* 通信的最小客户端
│   └── Intents.swift                灵动岛卡片上的按钮（iOS 17 App Intent）
├── Sources/
│   ├── NCRemoteApp.swift            App 入口
│   ├── PlayerService.swift          轮询状态 + Now Playing + 遥控指令
│   ├── LiveActivityController.swift 实时活动生命周期
│   ├── RemoteClient.swift           /api/state 等接口封装
│   ├── ContentView.swift            主界面与设置页
│   └── Info.plist
├── Widget/
│   ├── NowPlayingLiveActivity.swift 灵动岛 + 锁屏卡片
│   └── Info.plist
├── Resources/silence.wav            后台静音音频（维持媒体会话）
└── .github/workflows/ios-build.yml  GitHub Actions 出无签名 ipa
```

## 一、编译（不需要 Mac 的路径）

1. 在 GitHub 建一个空仓库，把 `ios-app` 目录整个推上去（`.github` 必须一起推）。
2. 打开仓库的 **Actions** 页，选 `Build unsigned IPA`，点 **Run workflow**。
3. 约 5–8 分钟跑完，在运行详情的 **Artifacts** 里下载 `NCRemote-unsigned-ipa`。
4. 解压得到 `NCRemote-unsigned.ipa`。

以后改代码只要 push，就会自动出新的 ipa。

## 二、安装到 iPhone（Windows 上做）

1. 装 [Sideloadly](https://sideloadly.io/)，iPhone 用数据线连电脑。
2. 把 `NCRemote-unsigned.ipa` 拖进 Sideloadly，Apple ID 填自己的（免费账号即可）。
3. 输入 Apple ID 密码，Sideloadly 会写入你的 Apple ID 到「设置 → 通用 → VPN与设备管理」，去手动信任。
4. 手机上首次打开会提示「不受信任的开发者」，按提示到设置里点信任。

**注意**：免费 Apple ID 签出的 App **有效期 7 天**，到期后用 Sideloadly 重新签一次即可（不用重新下载，ipa 留着）。

## 三、App 里怎么用

1. 电脑上双击 `启动遥控.bat`，等 `address.txt` 里出现局域网地址。
2. App 首页会自动弹设置页，把地址整段粘进去（形如 `http://192.168.1.222:8000/?t=口令`），点「解析并填入」，再点「保存并连接」。
3. 连上后首页会显示歌名、进度、歌词，锁屏和控制中心自动出现控制卡片。
4. 灵动岛卡片只在 **iOS 17+ 且 iPhone 14 Pro / 15 及以后机型** 出现；其他机型只显示在锁屏。

## 四、必须知道的限制

- App 靠一个静音音频维持后台存活，**不要上滑杀掉它**，杀掉后锁屏控制失效，重新打开即可。
- 免费 Apple ID 无法使用 App Group / 推送，所以本工程把按钮的服务地址和口令写进了卡片参数里，改用这个办法绕开共享容器。
- 灵动岛卡片的进度条用的是系统 `ProgressView(timerInterval:)`，不需要持续推送即可自己走针。
- 如果同时用 AirPlay 把手机声音投到电脑，iOS 的媒体按键会优先控制手机那路音频，别和 AirPlay 混用。
- 真机调试时若报 `NSLocalNetworkUsageDescription` 权限，第一次允许即可。

## 五、本地 Xcode 编译（有 Mac 时）

```bash
brew install xcodegen
cd ios-app
xcodegen generate
open NCRemote.xcodeproj
```

在 Xcode 里选自己的 Team，真机 Run 即可。想长期使用建议付费开发者账号（1 年有效期）。


## v1.2（潇龙·听）

- App 名改为「潇龙·听」，图标用手绘墨镜头像。
- 界面改成 Apple Music 风格：黑底 + 粉色主色、大标题、封面卡片、底部迷你播放条与页签栏。
- 歌单详情页：列出完整曲目，支持点单首播放、播放整张歌单。
- 播放模式：列表循环 / 单曲循环 / 随机，一点切换。
- 播放键修复：先走 `/api/playpause`，1 秒内没生效就用增强服务直接点客户端播放按钮兜底。

### 电脑端增强服务

把 `tools/v12_bridge.py` 放到 `D:\工作目录\555\`（和 `server.py`、`access_token.txt` 同目录），然后：

```
"C:\Program Files\Python310\pythonw.exe" v12_bridge.py
```

它在 8001 端口提供服务，负责歌单曲目、播放模式、播放键兜底；`server.py`（8000）保持不动。
