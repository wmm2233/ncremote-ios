import SwiftUI

/// 官方 Liquid Glass 封装（iOS 26+），低版本自动回落到材质毛玻璃 + 高光描边。
///
/// 用的是 SwiftUI 官方 API：
/// - `View.glassEffect(_:in:)`
/// - `GlassEffectContainer(spacing:)`
/// - `Glass.interactive()`
/// 参考：https://developer.apple.com/documentation/technologies/liquid-glass
extension View {
    @ViewBuilder
    func glassCard(radius: CGFloat = 22, padding: CGFloat = 16) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            self
                .padding(padding)
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
        } else {
            self.glassFallback(radius: radius, padding: padding)
        }
        #else
        self.glassFallback(radius: radius, padding: padding)
        #endif
    }

    func glassFallback(radius: CGFloat, padding: CGFloat) -> some View {
        self
            .padding(padding)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(0.38), Color.white.opacity(0.04)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1
                    )
            )
            .shadow(color: Color.black.opacity(0.10), radius: 14, x: 0, y: 7)
    }

    /// 卡片/条状容器：玻璃只画在背景层，避免 glassEffect 的前景效果把内部图标冲淡
    /// （之前资料库里图标消失就是这个原因）。
    @ViewBuilder
    func glassSurface(radius: CGFloat = 16) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            self.background {
                Color.clear
                    .glassEffect(.regular, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
                    .allowsHitTesting(false)
            }
        } else {
            self
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.6))
        }
        #else
        self
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.6))
        #endif
    }

    /// 圆形按钮（播放键）：官方液态玻璃 + 可交互动效
    @ViewBuilder
    func glassCircle(diameter: CGFloat) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            self
                .frame(width: diameter, height: diameter)
                .glassEffect(.regular.interactive(), in: Circle())
        } else {
            self
                .frame(width: diameter, height: diameter)
                .background(Color.white.opacity(0.10), in: Circle())
                .overlay(Circle().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.8))
        }
        #else
        self
            .frame(width: diameter, height: diameter)
            .background(Color.white.opacity(0.10), in: Circle())
            .overlay(Circle().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.8))
        #endif
    }

    /// 胶囊玻璃：只把玻璃画在背景层，避免拦截底部按钮的触摸。
    /// 玻璃下面垫一层很淡的黑色，深色壁纸下文字/图标才不会糊成一片。
    @ViewBuilder
    func glassCapsule() -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            self.background {
                ZStack {
                    Capsule()
                        .fill(Color.black.opacity(0.34))
                    Capsule()
                        .fill(Color.clear)
                        .glassEffect(.regular, in: Capsule())
                }
                .allowsHitTesting(false)
            }
        } else {
            self
                .background(.ultraThinMaterial, in: Capsule())
                .background(Capsule().fill(Color.black.opacity(0.28)))
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.8))
        }
        #else
        self
            .background(.ultraThinMaterial, in: Capsule())
            .background(Capsule().fill(Color.black.opacity(0.28)))
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.8))
        #endif
    }

    @ViewBuilder
    func glassPill() -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            self.padding(.horizontal, 14).padding(.vertical, 8)
                .glassEffect(.regular, in: Capsule())
        } else {
            self.padding(.horizontal, 14).padding(.vertical, 8)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.8))
        }
        #else
        self.padding(.horizontal, 14).padding(.vertical, 8)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.8))
        #endif
    }

    /// 圆形图标按钮：官方可交互液态玻璃 + 长按时的高光描边
    @ViewBuilder
    func glassIconButton(size: CGFloat) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            self
                .frame(width: size, height: size)
                .glassEffect(.regular.interactive(), in: Circle())
        } else {
            self
                .frame(width: size, height: size)
                .background(Color.white.opacity(0.08), in: Circle())
                .overlay(Circle().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.8))
        }
        #else
        self
            .frame(width: size, height: size)
            .background(Color.white.opacity(0.08), in: Circle())
            .overlay(Circle().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.8))
        #endif
    }

    /// 给设置页里的小圆按钮用：与内容分离的一层可交互玻璃
    @ViewBuilder
    func glassControlBackground(cornerRadius: CGFloat = 12) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            self.background {
                Color.clear
                    .glassEffect(.regular.interactive(),
                                 in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                    .allowsHitTesting(false)
            }
        } else {
            self.background(Color.white.opacity(0.07),
                            in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        }
        #else
        self.background(Color.white.opacity(0.07),
                        in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        #endif
    }
}

/// 背景：随播放状态缓慢流动的深色渐变
struct AuroraBackground: View {
    var playing: Bool
    @State private var drift = false

    var body: some View {
        LinearGradient(
            colors: [
                Color(red: 0.10, green: 0.09, blue: 0.16),
                Color(red: 0.16, green: 0.10, blue: 0.22),
                Color(red: 0.06, green: 0.07, blue: 0.12)
            ],
            startPoint: drift ? .topLeading : .topTrailing,
            endPoint: drift ? .bottomTrailing : .bottomLeading
        )
        .overlay(
            RadialGradient(colors: [Color(red: 0.55, green: 0.25, blue: 0.75).opacity(playing ? 0.42 : 0.22), .clear],
                           center: drift ? .topTrailing : .bottomLeading,
                           startRadius: 30, endRadius: 420)
        )
        .animation(.easeInOut(duration: playing ? 6.0 : 10.0).repeatForever(autoreverses: true), value: drift)
        .ignoresSafeArea()
        .onAppear { drift = true }
    }
}

/// 把多条玻璃合并成一个 GlassEffectContainer，iOS 26 才会真正“互相融合”。
struct GlassGroup<Content: View>: View {
    var spacing: CGFloat
    let content: () -> Content

    init(spacing: CGFloat = 10, @ViewBuilder content: @escaping () -> Content) {
        self.spacing = spacing
        self.content = content
    }

    @ViewBuilder
    var body: some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: spacing, content: content)
        } else {
            content()
        }
        #else
        content()
        #endif
    }
}

extension View {
    func glassGroup(spacing: CGFloat = 10) -> some View {
        GlassGroup(spacing: spacing) { self }
    }
}

/// 长按/按住按钮时的液态玻璃高光：按得越久，外圈高光越明显
struct LiquidPressStyle: ButtonStyle {
    var scale: CGFloat = 0.92
    var glow: Bool = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .overlay {
                if glow {
                    Circle()
                        .strokeBorder(Color.white.opacity(configuration.isPressed ? 0.30 : 0), lineWidth: 1.2)
                        .scaleEffect(configuration.isPressed ? 1.03 : 1)
                }
            }
            .animation(.spring(response: 0.30, dampingFraction: 0.62), value: configuration.isPressed)
    }
}
