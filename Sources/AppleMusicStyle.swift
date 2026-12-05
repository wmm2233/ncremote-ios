import SwiftUI
import UIKit

/// Apple Music 风格的封面占位：用歌名/歌单名生成稳定渐变 + 音符
struct CoverArt: View {
    let seed: String
    let size: CGFloat
    var symbol: String = "music.note"
    var cornerRadius: CGFloat? = nil

    private var hueBase: Double {
        let sum = seed.unicodeScalars.reduce(0) { $0 + Int($1.value) }
        return Double(sum % 360) / 360.0
    }

    private var colors: [Color] {
        let h1 = hueBase
        let h2 = (hueBase + 0.12).truncatingRemainder(dividingBy: 1.0)
        return [
            Color(hue: h1, saturation: 0.72, brightness: 0.92),
            Color(hue: h2, saturation: 0.85, brightness: 0.55),
            Color(hue: (h1 + 0.55).truncatingRemainder(dividingBy: 1.0), saturation: 0.55, brightness: 0.35)
        ]
    }

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius ?? (size > 60 ? 10 : 6), style: .continuous)
            .fill(
                LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
            )
            .overlay(
                Image(systemName: symbol)
                    .font(.system(size: size * 0.36, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92))
                    .shadow(color: .black.opacity(0.25), radius: 4, y: 2)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius ?? (size > 60 ? 10 : 6), style: .continuous)
                    .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.6)
            )
            .frame(width: size, height: size)
    }
}

/// 真实封面：服务端给的 320 尺寸图；没有或加载失败时回落到渐变占位
struct CoverImage: View {
    var url: String = ""
    var seed: String = ""
    let size: CGFloat
    var symbol: String = "music.note"
    var cornerRadius: CGFloat? = nil

    @ObservedObject private var cache = CoverImageCache.shared

    private var radius: CGFloat { cornerRadius ?? (size > 60 ? 12 : 6) }

    /// 歌单接口会返回 36/320 缩略图；在手机大封面和灵动岛上都会被放大发糊。
    /// 统一请求 1024（网易云上限通常 640），并把 WebP 换成 JPEG，避免缩放发虚。
    private var imageURL: URL? {
        URL(string: CoverImage.highResURL(url))
    }

    private static func highResURL(_ raw: String) -> String {
        var value = raw
        if let range = value.range(of: #"thumbnail=\d+y\d+"#, options: .regularExpression) {
            value.replaceSubrange(range, with: "thumbnail=1024y1024")
        }
        return value.replacingOccurrences(of: "type=webp", with: "type=jpg")
    }

    var body: some View {
        ZStack {
            CoverArt(seed: seed.isEmpty ? "空" : seed, size: size, symbol: symbol, cornerRadius: cornerRadius)
            if let image = cache.cached(imageURL) {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: size, height: size)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.6)
        )
        .task(id: imageURL) {
            guard let imageURL, cache.cached(imageURL) == nil else { return }
            await cache.load(imageURL)
        }
    }
}

/// 底部迷你播放条

/// 底部迷你播放条（Apple Music 那种悬浮条）
struct MiniPlayerBar: View {
    @ObservedObject var service: PlayerService
    let onTap: () -> Void

    private var st: PlayerState { service.state }

    var body: some View {
        HStack(spacing: 10) {
            Button(action: onTap) {
                HStack(spacing: 10) {
                    CoverImage(url: st.cover, seed: st.song.isEmpty ? "空" : st.song, size: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(st.song.isEmpty ? "未在播放" : st.song)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text(st.artist.isEmpty ? service.status : st.artist)
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.72))
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                UIImpactFeedbackGenerator(style: .soft).impactOccurred()
                service.togglePlay()
            } label: {
                if service.transportPending {
                    ProgressView().controlSize(.small).tint(.white)
                        .frame(width: 30, height: 30)
                } else {
                    Image(systemName: st.playing ? "pause.fill" : "play.fill")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .contentTransition(.symbolEffect(.replace))
                }
            }
            .buttonStyle(.plain)

            Button {
                service.next()
            } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
            }
            .buttonStyle(.plain)
        }
        .padding(.leading, 8)
        .padding(.trailing, 14)
        .padding(.vertical, 7)
        .glassCapsule()
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// 底部页签栏
struct AMTabBar: View {
    @Binding var tab: RemoteTab

    var body: some View {
        HStack(spacing: 2) {
            ForEach(RemoteTab.allCases) { item in
                Button {
                    Haptics.tap()
                    tab = item          // 不加页面动画：整页重建 + 动画叠加就是“点了半天才切”
                } label: {
                    ZStack {
                        if tab == item {
                            Capsule()
                                .fill(Color.white.opacity(0.10))
                        }

                        VStack(spacing: 3) {
                            // 两个图标叠着淡入淡出，避免切换时 symbol 重载出现“图标消失”的一帧
                            ZStack {
                                Image(systemName: item.icon)
                                    .opacity(tab == item ? 0 : 1)
                                Image(systemName: item.selectedIcon)
                                    .opacity(tab == item ? 1 : 0)
                            }
                            .font(.system(size: 19, weight: .semibold))
                            .frame(height: 21)

                            Text(item.rawValue)
                                .font(.system(size: 10, weight: .medium))
                        }
                        .foregroundStyle(tab == item ? Color.amAccent : Color.white.opacity(0.72))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())   // 扩大点击热区
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .glassCapsule()
        .fixedSize(horizontal: false, vertical: true)
    }
}

extension Color {
    /// Apple Music 粉
    static let amAccent = Color(red: 0.98, green: 0.17, blue: 0.28)
    static let amAccentSoft = Color(red: 1.0, green: 0.36, blue: 0.45)
}

/// 大标题（Apple Music 用 34pt 粗体大标题）
struct LargeTitle: View {
    let text: String
    var trailing: AnyView? = nil

    var body: some View {
        HStack(alignment: .center) {
            Text(text)
                .font(.system(size: 32, weight: .bold))
                .foregroundStyle(.white)
            Spacer(minLength: 0)
            if let trailing { trailing }
        }
        .padding(.top, 6)
        .padding(.bottom, 2)
    }
}

/// 共用一个触感引擎，别每次点击都新建
enum Haptics {
    private static let soft = UIImpactFeedbackGenerator(style: .soft)
    static func tap() {
        soft.prepare()
        soft.impactOccurred(intensity: 0.7)
    }
}
