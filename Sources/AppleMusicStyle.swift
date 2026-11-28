import SwiftUI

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

/// 底部迷你播放条（Apple Music 那种悬浮条）
struct MiniPlayerBar: View {
    @ObservedObject var service: PlayerService
    let onTap: () -> Void

    private var st: PlayerState { service.state }

    var body: some View {
        HStack(spacing: 10) {
            Button(action: onTap) {
                HStack(spacing: 10) {
                    CoverArt(seed: st.song.isEmpty ? "空" : st.song, size: 40, symbol: "music.note")
                    VStack(alignment: .leading, spacing: 2) {
                        Text(st.song.isEmpty ? "未在播放" : st.song)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text(st.artist.isEmpty ? service.status : st.artist)
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.55))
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
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.6)
        )
    }
}

/// 底部页签栏
struct AMTabBar: View {
    @Binding var tab: RemoteTab

    var body: some View {
        HStack(spacing: 0) {
            ForEach(RemoteTab.allCases) { item in
                Button {
                    UIImpactFeedbackGenerator(style: .soft).impactOccurred()
                    withAnimation(.spring(response: 0.33, dampingFraction: 0.85)) {
                        tab = item
                    }
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: tab == item ? item.selectedIcon : item.icon)
                            .font(.system(size: 19, weight: .semibold))
                        Text(item.rawValue)
                            .font(.system(size: 10, weight: .medium))
                    }
                    .foregroundStyle(tab == item ? Color.amAccent : Color.white.opacity(0.55))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 4)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.6)
        )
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
