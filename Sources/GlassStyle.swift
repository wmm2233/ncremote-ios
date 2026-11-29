import SwiftUI

/// iOS 26 的液态玻璃（glassEffect）；更低版本自动回落到材质毛玻璃 + 高光描边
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

    /// 卡片/条状容器：iOS 26 走官方液态玻璃，老系统走毛玻璃 + 高光描边
    @ViewBuilder
    func glassSurface(radius: CGFloat = 16) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            // 玻璃只画在背景层：之前把内容整体塞进 glassEffect，iOS 26 上偶发内部图标不渲染（资料库图标消失）
            self.background {
                Color.clear.glassEffect(.regular, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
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

    /// 圆形按钮（播放键）：官方液态玻璃 + 可交互
    @ViewBuilder
    func glassCircle(diameter: CGFloat) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            self.glassEffect(.regular.interactive(), in: Circle())
        } else {
            self
                .background(Color.white.opacity(0.10), in: Circle())
                .overlay(Circle().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.8))
        }
        #else
        self
            .background(Color.white.opacity(0.10), in: Circle())
            .overlay(Circle().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.8))
        #endif
    }


    /// 胶囊玻璃（截图那种浮在壁纸上的胶囊）
    @ViewBuilder
    func glassCapsule() -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            // 只把玻璃画在背景层：挂在内容上会拦截触摸，底部按钮就点不动了
            self.background {
                Color.clear.glassEffect(.regular, in: Capsule())
            }
        } else {
            self
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.8))
        }
        #else
        self
            .background(.ultraThinMaterial, in: Capsule())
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

/// 把多条玻璃合并成一个 GlassEffectContainer，iOS 26 才会真正「互相融合」
struct GlassGroup: ViewModifier {
    var spacing: CGFloat = 10

    @ViewBuilder
    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) { content }
        } else {
            content
        }
        #else
        content
        #endif
    }
}

extension View {
    func glassGroup(spacing: CGFloat = 10) -> some View {
        modifier(GlassGroup(spacing: spacing))
    }
}
