import SwiftUI

/// 界面材质统一走系统 `.bar` 材料（GestaltEdit 用的就是这套）：
/// 真正的 Liquid Glass 交给原生 `TabView` / `NavigationStack` / `List` / `.bar` 自动处理，
/// 不再自己拿 `glassEffect` 画胶囊。这样既不会出现巨大玻璃残影，观感也和系统一致。
extension View {
    func glassCard(radius: CGFloat = 22, padding: CGFloat = 16) -> some View {
        self
            .padding(padding)
            .background(.bar, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.6)
            )
            .shadow(color: Color.black.opacity(0.10), radius: 14, x: 0, y: 7)
    }

    func glassFallback(radius: CGFloat, padding: CGFloat) -> some View {
        glassCard(radius: radius, padding: padding)
    }

    func glassSurface(radius: CGFloat = 16) -> some View {
        self
            .background(.bar, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.6)
            )
    }

    func glassCircle(diameter: CGFloat) -> some View {
        self
            .frame(width: diameter, height: diameter)
            .background(.bar, in: Circle())
            .overlay(Circle().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.8))
    }

    func glassIconButton(size: CGFloat) -> some View {
        self
            .frame(width: size, height: size)
            .background(.bar, in: Circle())
            .overlay(Circle().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.8))
    }

    func glassCapsule() -> some View {
        self
            .background(.bar, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.8))
    }

    func glassPill() -> some View {
        self
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .glassCapsule()
    }

    func glassControlBackground(cornerRadius: CGFloat = 12) -> some View {
        self.background(.bar, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

/// 背景：随播放状态缓慢流动的深色渐变
struct AuroraBackground: View {
    var playing: Bool

    var body: some View {
        // 默认背景保持静止：不随播放状态、页面切换或时间做任何动画。
        LinearGradient(
            colors: [
                Color(red: 0.10, green: 0.09, blue: 0.16),
                Color(red: 0.16, green: 0.10, blue: 0.22),
                Color(red: 0.06, green: 0.07, blue: 0.12)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        .overlay(
            RadialGradient(colors: [Color(red: 0.55, green: 0.25, blue: 0.75).opacity(0.32), .clear],
                           center: .topTrailing,
                           startRadius: 30, endRadius: 420)
        )
        .ignoresSafeArea()
    }
}

/// 按住按钮时的轻微缩放反馈（只做动效，不画玻璃）
struct LiquidPressStyle: ButtonStyle {
    var scale: CGFloat = 0.92
    var glow: Bool = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .animation(.spring(response: 0.30, dampingFraction: 0.62), value: configuration.isPressed)
    }
}


/// iOS 17 才有 symbolEffect；iOS 16 直接返回原视图。
extension View {
    @ViewBuilder
    func symbolReplaceEffect() -> some View {
        if #available(iOS 17.0, *) {
            self.contentTransition(.symbolEffect(.replace))
        } else {
            self
        }
    }
}
