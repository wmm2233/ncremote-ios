# 潇潇乐（XiaoLong Music） · iOS 遥控客户端
> v2.9.0 起最低支持 iOS 16.0；iOS 16/17 使用系统 `.bar` 材质，iOS 26 才有官方 Liquid Glass。


用 iPhone 的锁屏、控制中心、AirPods 媒体键控制电脑上的网易云音乐。

> v2.5 起 App 显示名为「潇潇乐」，英文环境为「XiaoLong Music」。

电脑端复用 `server.py` / `tools/v12_bridge.py`，不需要改服务端。

## 成品下载

发行包按两类发布：

- **移动端 · iOS / Android / Apple Watch**：[查看移动端全部下载](https://github.com/wmm2233/ncremote-ios/releases/tag/mobile)
- **电脑端 · macOS / Windows**：[查看电脑端全部下载](https://github.com/wmm2233/ncremote-ios/releases/tag/desktop)

常用文件直达：

- iOS 未签名 IPA（当前主推 2.9.0）：[潇潇乐-2.9.0-unsigned.ipa](https://github.com/wmm2233/ncremote-ios/releases/download/mobile/XiaoLongMusic-2.9.0-unsigned.ipa)
- Android APK：[XiaoLongMusic-android-1.1.apk](https://github.com/wmm2233/ncremote-ios/releases/download/mobile/XiaoLongMusic-android-1.1.apk)
- Mac 端 DMG：[潇潇乐-Mac端-2.9.0.dmg](https://github.com/wmm2233/ncremote-ios/releases/download/desktop/XiaoLongMusic-Mac-2.9.0.dmg)
- Mac 端源码与说明见 [`mac/README-Mac公网.md`](mac/README-Mac公网.md)
- Mac 版包含菜单栏控制台：重启/关闭服务、复制公网/局域网地址、复制口令、重启网易云、查看日志。

## v2.9.0 壁纸稳定性 / Mac 公网控制（2026-12）

> 主推未签名 IPA：[潇潇乐-2.9.0-unsigned.ipa](https://github.com/wmm2233/ncremote-ios/releases/download/mobile/XiaoLongMusic-2.9.0-unsigned.ipa)

- 默认极光壁纸改为完全静止，移除循环漂移动画和切页弹动；自定义壁纸按屏幕比例和分辨率自动裁剪，异常尺寸图片不会撑乱布局。
- 公网隧道（loca.lt）轮询自动降频到 1 秒，避免 localtunnel 的 429 限流；局域网保持 200ms。
- Mac 端网易云通过 CDP 9222 运行，Mac server 支持网易云 CDP 端口自动发现与系统音量读取。
- 新增 Mac 端公网启动脚本与 launchd 自启服务，详细见 `README-Mac公网.md`。

## v2.8 三页播放器 / 壁纸修复（2026-12）

- 资料库、搜索页自定义壁纸改为 `containerRelativeFrame([.horizontal, .vertical])`，
  空页面也会铺满整屏，不再只显示中间一条。
- 全屏播放页重做成三页：播放页（图1）、歌词页（图2）、播放队列页（图3）。
  底部 `quote.bubble` / AirPlay / `list.bullet` 切换；歌词页滚动同步，队列页可切
  随机、顺序、列表循环、单曲循环。
- 修复播放页容器被撑到 778pt 导致右侧裁切的问题：根 ZStack 使用
  `alignment: .topLeading`，页面内容固定为屏宽；全部页面改为背景延伸至安全区外，
  内容仍保持在状态栏/Home 指示条内。
- 播放队列在歌单尚未加载时显示当前歌曲，避免空白；过场使用同一套玻璃底。
- 歌词同步改为使用网易云调试端口（CDP）的实时播放时间；修复服务端毫秒时间戳
  被客户端当秒处理、导致歌词永远停在第 0 行的问题。当前行自动居中滚动。

## v2.7 灵动岛 / 封面修复（2026-12）

- 灵动岛和锁屏封面改用统一的高清加载：把网易云返回的 `thumbnail=320y320`
  提升到 `thumbnail=1024y1024`，并把 WebP 换成 JPEG；音源上限通常是 640，
  但比原来的 320 明显更清楚，锁屏大图不再发糊。
- 封面只在 URL 真正变化时下载一次，且只创建一次 `MPMediaItemArtwork`；
  200ms 状态轮询不再反复替换系统卡片封面，消除灵动岛闪烁。
- 封面短暂为空或下载失败时保留上一张，不再把系统卡片清空；失败 5 秒后才重试。
- App 内主封面/迷你条/列表共用 `CoverImageCache`，避免 SwiftUI 在轮询中重建
  `AsyncImage` 导致占位图与真图来回闪；迷你播放条封面也能稳定显示。
- `Now Playing` 信息按歌曲/播放状态/整秒节流，减少系统媒体卡片重绘。
- 静音音频从 8kHz 8-bit 换成 44.1kHz 16-bit，避免部分设备上音频队列初始化失败
  导致灵动岛/锁屏不显示。

## v2.6 端口自动发现（2026-12）

- 电脑端不再假设网易云调试端口一定是 `9222`：`tools/netease_cdp.py` 会依次读取
  环境变量、`cloudmusic.exe` / `cloudmusic_real.exe` 启动参数里的
  `--remote-debugging-port=...`、进程正在监听的端口，最后才试 9222/9223/9229/9333。
- 找到后缓存 2 秒，客户端重启会自动重新发现；`v12_bridge.py` 和 `server.py` v2.1
  都走同一套发现逻辑。
- 播放/暂停只用 `Ctrl+P`（空格兜底），进度条只用 CDP 改 React/input/audio，
  不再用鼠标坐标点播放按钮或进度条。
- 排障：在 `D:\工作目录\555` 执行 `python tools\netease_cdp.py`，会打印实际端口和
  候选端口；如果没开调试，按提示用 `--remote-debugging-port=9222` 重启网易云。

## v2.1 / v2.0 新增

- **全屏播放页**：点封面或底部迷你播放条打开，大封面 + 完整控制 + 同步歌词。
- **歌词同步**：200ms 轮询 + 本地时间插值，高亮行平滑推进并自动居中；
  手动滚动后 3.5 秒内不抢位置。
- **长按液态玻璃**：上一首/下一首/喜欢/设置等圆形按钮使用官方
  `glassEffect(.regular.interactive())`，按住时有玻璃高光与缩放反馈。
- **音量乱跳**：音量请求改成串行发送，一次只让一个请求在飞；服务端回传追上之前
  一直保持本地目标值（最多 4 秒）。
- **资料库图标消失**：页签图标改成双层淡入淡出，不再重载 symbol；
  资料库/搜索结果列表改用实色半透明底，避免 glassEffect 重建时行内图标闪没。
- **搜索封面**：电脑端用网易云 song/detail 接口批量补 `cover`；搜索结果和歌单
  行都显示专辑封面。
- **歌单列表**：iOS 端改成 `LazyVStack`，不再限制行数；配合 `full=1`
  请求电脑端返回尽可能完整的列表。
- **更低延迟**：状态轮询从 320ms 降到 200ms，指令仍走本地乐观更新。
- **更 Apple 的 UI**：Apple Music 风格全屏播放页、玻璃圆形按钮、页签选中胶囊。

## v1.9 修了什么

- **自定义壁纸后的界面错位**：背景改成 `.background`，不再作为 `ZStack` 子视图参与布局；
  壁纸用 `GeometryReader` 精确裁切。标题不再被顶到状态栏，右上角也不会再出现巨大的玻璃块。
- **液态玻璃发灰/糊字**：去掉会改变玻璃层级的 `GlassEffectContainer` 包裹，底部两条玻璃
  各自使用官方 `.glassEffect`；玻璃下垫一层淡黑、提高次要文字对比度，深色壁纸下也清楚。
- **灵动岛/锁屏封面不显示**：给 `MPNowPlayingInfoCenter` 补上
  `MPMediaItemPropertyArtwork`，按封面 URL 缓存，320ms 轮询不会重复下载。
- **调音量乱跳**：松手后保留本地音量目标值，直到电脑端回传的值追上（最多 4 秒），
  轮询不再把滑杆拽回旧位置。

## v1.8 修了什么

- **修好「改不了图标」**：iOS 26 对备用图标采用严格名称解析，`setAlternateIconName`
  必须传 Assets.xcassets 里的图标集全名（`AppIconAltDark`）。旧版传的是自定义短名
  `AltDark`，在 iOS 26.1 上会没反应，甚至让后续调用卡死。现在：
  - Info.plist 的 `CFBundleAlternateIcons` 键改成图标集全名；
  - 调用前先读 Info.plist 校验名字，不存在就不调用；
  - 兼容旧安装包留下的短名。
- **重做「自定义壁纸」界面**：
  - 去掉「连续两次快速启动就删壁纸」的误伤逻辑（退出再进壁纸就没了的原因）；
  - 预览图固定 156pt 高度并裁切，不再把设置页撑变形；
  - 选图后可重复选择同一张；选图/解析有加载与失败提示；
  - 壁纸原子写入，透明度/模糊度实时预览，模糊在后台预渲染；
  - 增加「恢复默认背景」。
- **官方 Liquid Glass**：按 Apple 文档使用
  `View.glassEffect(_:in:)`、`Glass.interactive()`，
  低版本 iOS 自动回落到 `ultraThinMaterial`。

## 目录结构

```
ios-app/
├── project.yml                     XcodeGen 工程定义
├── Shared/                         命令、数据结构
├── Sources/                        主 App
├── Widget/                         预留
├── Resources/Assets.xcassets       默认图标 + 3 套备用图标
└── .github/workflows/ios-build.yml GitHub Actions 出无签名 ipa
```

## 用 GitHub Actions 出 ipa（不需要 Mac）

1. push 到 `main`，或打开仓库 **Actions → Build unsigned IPA → Run workflow**。
2. 跑完后在运行详情底部 **Artifacts** 下载 `NCRemote-unsigned-ipa`。
3. 工作流同时会把 ipa 同步到 `dist` 分支，可直接下载：
   `https://raw.githubusercontent.com/wmm2233/ncremote-ios/dist/NCRemote-unsigned.ipa`
4. 产物文件名带版本号，例如 `潇潇乐-1.8-unsigned.ipa`。

## 安装到 iPhone（Windows）

1. 装 [Sideloadly](https://sideloadly.io/)，iPhone 用数据线连电脑。
2. 把 ipa 拖进 Sideloadly，填自己的 Apple ID（免费账号即可）。
3. 到「设置 → 通用 → VPN 与设备管理」信任开发者证书。
4. 免费 Apple ID 签出的 App 有效期 7 天，到期重新签一次即可。


## Android 客户端

安卓客户端源码在 `android/`，纯 Java/Android SDK 实现，复用同一个电脑端 `server.py`。

> 当前 APK：[XiaoLongMusic-android-1.1.apk](https://github.com/wmm2233/ncremote-ios/releases/download/mobile/XiaoLongMusic-android-1.1.apk)

### Android 1.1 更新（2026-12）

- 修复底部导航被错误 `LayoutParams` 放到页面顶部的问题，导航固定底部，迷你播放条位于其上方。
- 按 iOS 风格补齐矢量图标：播放/暂停、上一首/下一首、收藏、循环/单曲循环/随机/顺序、歌词/封面/队列、音量/静音、搜索、更多、设置、收起箭头。
- 播放控制行改为整体居中；底栏下移，适配高屏手机；主页封面按屏幕高度自适应。
- 新增自定义壁纸（选择/恢复默认）与模糊封面背景，资料库/搜索页共用背景。
- 修复多视图封面缓存回调丢失，首页、迷你条、全屏播放器、歌词页、队列页共用同一张封面。
- 接入 Android 系统音频 API：`MediaSession`、`MediaMetadata`、`PlaybackState`、`MediaStyle` 通知；通知中心/锁屏/控制中心/耳机按键可显示歌曲、播放进度并控制播放/暂停、上一首、下一首、拖动进度。
- 修复点击封面/迷你播放条打不开全屏播放器的问题。

### 构建

本地需要 JDK 17、Android SDK 35 和 Gradle 8.9：

```bash
cd android
gradle assembleDebug
```

APK 输出在 `android/app/build/outputs/apk/debug/app-debug.apk`；GitHub Actions 的 `Build Android APK` 也会上传 debug APK。


## Apple Watch 端（watchOS 10+）

- 随 iPhone App 嵌入安装，支持 watchOS 10 及以上（含 Apple Watch Series 7 及以下没有系统键盘的机型）。
- 首页：搜索（首页专用）、主页、广播、资料库。
- 播放页：封面、歌名、歌手、上一首/播放暂停/下一首；右上角按钮进入播放顺序与当前歌单；旋转数码表冠调整电脑端音量。
- 搜索页提供自写键盘，支持基础中文拼音候选（如 `qingtian` → 晴天）和英文字母输入，不依赖系统键盘。
- 手机端通过 WatchConnectivity 自动同步服务地址和 token。
