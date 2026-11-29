# 潇龙·听 · iOS 遥控客户端

用 iPhone 的锁屏、控制中心、AirPods 媒体键控制电脑上的网易云音乐。
电脑端复用 `server.py` / `tools/v12_bridge.py`，不需要改服务端。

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
4. 产物文件名带版本号，例如 `潇龙听-1.8-unsigned.ipa`。

## 安装到 iPhone（Windows）

1. 装 [Sideloadly](https://sideloadly.io/)，iPhone 用数据线连电脑。
2. 把 ipa 拖进 Sideloadly，填自己的 Apple ID（免费账号即可）。
3. 到「设置 → 通用 → VPN 与设备管理」信任开发者证书。
4. 免费 Apple ID 签出的 App 有效期 7 天，到期重新签一次即可。
