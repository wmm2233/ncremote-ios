import Combine
import SwiftUI
import UIKit

/// 同步歌词：用本地时间在两个 200ms 轮询之间平滑推进，当前行自动居中。
/// 用户手动滚动后 3.5 秒内不抢滚动位置。
struct SyncedLyricsView: View {
    @ObservedObject var service: PlayerService
    var height: CGFloat = 190
    var showsHeader: Bool = true
    var fontScale: CGFloat = 1.0

    @State private var index: Int?
    @State private var holdUntil = Date.distantPast
    private let timer = Timer.publish(every: 0.12, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if showsHeader {
                HStack(spacing: 8) {
                    Text("歌词")
                        .font(.headline)
                        .foregroundStyle(.white)
                    Spacer(minLength: 0)
                    if service.state.loading {
                        ProgressView().controlSize(.mini).tint(.white)
                    }
                }
            }

            if service.lyrics.isEmpty {
                Text(service.state.loading ? "歌词加载中…" : "暂无歌词")
                    .font(.system(size: 14 * fontScale))
                    .foregroundStyle(.white.opacity(0.45))
                    .frame(maxWidth: .infinity, minHeight: max(80, height * 0.45), alignment: .center)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 16) {
                            ForEach(Array(service.lyrics.enumerated()), id: \.offset) { i, line in
                                let active = i == (index ?? -1)
                                Text(line.text)
                                    .font(.system(size: (active ? 21 : 16) * fontScale,
                                                  weight: active ? .bold : .regular))
                                    .foregroundStyle(active ? Color.white : Color.white.opacity(0.36))
                                    .shadow(color: active ? .black.opacity(0.35) : .clear, radius: 6, y: 1)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .animation(.spring(response: 0.30, dampingFraction: 0.82), value: index)
                                    .id(i)
                            }
                        }
                        .padding(.vertical, max(24, height * 0.42))
                        .padding(.horizontal, 2)
                    }
                    .scrollIndicators(.hidden)
                    .frame(height: height)
                    .simultaneousGesture(
                        DragGesture().onChanged { _ in
                            holdUntil = Date().addingTimeInterval(3.5)
                        }
                    )
                    .onReceive(timer) { now in
                        guard Date() >= holdUntil else { return }
                        let newIndex = service.lyricIndex(at: service.estimatedPosition(at: now))
                        guard newIndex != index else { return }
                        index = newIndex
                        guard let newIndex else { return }
                        withAnimation(.easeInOut(duration: 0.26)) {
                            proxy.scrollTo(newIndex, anchor: .center)
                        }
                    }
                    .onAppear {
                        index = service.lyricIndex(at: service.estimatedPosition())
                        if let index {
                            proxy.scrollTo(index, anchor: .center)
                        }
                    }
                }
            }
        }
    }
}

/// 全屏播放页：大封面 + 同步歌词 + 完整控制，参考 Apple Music 的结构。
struct NowPlayingView: View {
    @ObservedObject var service: PlayerService
    @ObservedObject var theme: Customization
    @Environment(\.dismiss) private var dismiss

    @State private var dragValue: Double?
    @State private var volumeLocal: Double?
    @State private var heartPulse = false

    private var st: PlayerState { service.state }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                AppBackground(theme: theme, playing: st.playing)
                LinearGradient(
                    colors: [Color.black.opacity(0.20), Color.black.opacity(0.48), Color.black.opacity(0.86)],
                    startPoint: .top, endPoint: .bottom
                )
                .ignoresSafeArea()

                ScrollView {
                    VStack(spacing: 18) {
                        header

                        CoverImage(url: st.cover,
                                   seed: st.song.isEmpty ? "未播放" : st.song,
                                   size: min(max(geo.size.width - 96, 200), 300),
                                   symbol: "music.note",
                                   cornerRadius: 18)
                            .shadow(color: .black.opacity(0.55), radius: 28, y: 16)
                            .scaleEffect(st.playing ? 1.0 : 0.95)
                            .animation(.spring(response: 0.55, dampingFraction: 0.82), value: st.playing)
                            .padding(.top, 4)

                        titleBlock
                        progressBlock
                        transportBlock
                        volumeBlock

                        SyncedLyricsView(service: service, height: 300, showsHeader: true, fontScale: 1.05)
                            .padding(16)
                            .glassSurface(radius: 20)
                    }
                    .padding(.horizontal, 24)
                    .padding(.bottom, 44)
                }
                .scrollIndicators(.hidden)
            }
        }
        .preferredColorScheme(.dark)
    }

    private var header: some View {
        HStack {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.white.opacity(0.85))
                    .glassIconButton(size: 38)
            }
            .buttonStyle(LiquidPressStyle(scale: 0.9, glow: false))
            .accessibilityLabel("收起播放页")

            Spacer(minLength: 0)

            VStack(spacing: 1) {
                Text("正在播放")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.9))
                Text("潇龙·听")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.42))
            }

            Spacer(minLength: 0)

            Button {
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                heartPulse = true
                service.toggleLike()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { heartPulse = false }
            } label: {
                Image(systemName: st.liked ? "heart.fill" : "heart")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(st.liked ? Color.amAccent : Color.white.opacity(0.8))
                    .scaleEffect(heartPulse ? 1.2 : 1.0)
                    .glassIconButton(size: 38)
            }
            .buttonStyle(LiquidPressStyle(scale: 0.9))
            .accessibilityLabel(st.liked ? "取消喜欢" : "喜欢")
        }
        .padding(.top, 6)
    }

    private var titleBlock: some View {
        VStack(spacing: 5) {
            Text(st.song.isEmpty ? "等待音乐播放…" : st.song)
                .font(.system(size: 23, weight: .bold))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .contentTransition(.opacity)
            Text(st.artist.isEmpty ? " " : st.artist)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Color.amAccent)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: st.song)
    }

    private var progressBlock: some View {
        VStack(spacing: 2) {
            Slider(
                value: Binding(
                    get: { dragValue ?? st.current },
                    set: { dragValue = $0 }
                ),
                in: 0...max(st.total, 1),
                onEditingChanged: { editing in
                    guard !editing, let value = dragValue else { return }
                    dragValue = nil
                    Task { await service.seek(to: value) }
                }
            )
            .tint(Color.amAccent)

            HStack {
                Text(formatTime(dragValue ?? st.current))
                Spacer()
                Text("-" + formatTime(max(0, st.total - (dragValue ?? st.current))))
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.white.opacity(0.45))
        }
    }

    private var transportBlock: some View {
        HStack(spacing: 20) {
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                service.cycleMode()
            } label: {
                Image(systemName: service.mode.icon)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Color.amAccent)
                    .frame(width: 34, height: 34)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(service.mode.label)

            Button { service.previous() } label: {
                Image(systemName: "backward.fill")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(.white)
                    .glassIconButton(size: 58)
            }
            .buttonStyle(LiquidPressStyle())

            Button {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                service.togglePlay()
            } label: {
                Group {
                    if service.transportPending {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: st.playing ? "pause.fill" : "play.fill")
                            .font(.system(size: 32, weight: .bold))
                            .foregroundStyle(.white)
                            .contentTransition(.symbolEffect(.replace))
                    }
                }
                .glassCircle(diameter: 82)
            }
            .buttonStyle(LiquidPressStyle(scale: 0.94))

            Button { service.next() } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(.white)
                    .glassIconButton(size: 58)
            }
            .buttonStyle(LiquidPressStyle())

            Button {
                heartPulse = true
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                service.toggleLike()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { heartPulse = false }
            } label: {
                Image(systemName: st.liked ? "heart.fill" : "heart")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(st.liked ? Color.amAccent : Color.white.opacity(0.75))
                    .scaleEffect(heartPulse ? 1.18 : 1.0)
                    .frame(width: 34, height: 34)
            }
            .buttonStyle(LiquidPressStyle(scale: 0.88))
            .accessibilityLabel(st.liked ? "取消喜欢" : "喜欢")
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 2)
        .overlay(alignment: .bottom) {
            Text(service.mode.label)
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.4))
                .offset(y: 18)
        }
        .padding(.bottom, 14)
    }

    private var volumeBlock: some View {
        HStack(spacing: 10) {
            Button { service.toggleMute() } label: {
                Image(systemName: st.muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.65))
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)

            Slider(
                value: Binding(
                    get: { volumeLocal ?? st.volume },
                    set: { v in
                        volumeLocal = v
                        service.setVolumeContinuous(v)
                    }
                ),
                in: 0...100,
                onEditingChanged: { editing in
                    guard !editing else { return }
                    service.endVolumeDrag()
                    volumeLocal = nil
                }
            )
            .tint(.white.opacity(0.65))

            Text("\(Int(volumeLocal ?? st.volume))")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.white.opacity(0.45))
                .frame(width: 26, alignment: .trailing)
        }
    }

    private func formatTime(_ value: Double) -> String {
        guard value.isFinite, value > 0 else { return "0:00" }
        let total = Int(value)
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
