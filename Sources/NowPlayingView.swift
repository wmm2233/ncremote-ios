import AVKit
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
    var centered: Bool = false

    @State private var index: Int?
    @State private var holdUntil = Date.distantPast
    private let timer = Timer.publish(every: 0.12, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: centered ? .center : .leading, spacing: 10) {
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
                        LazyVStack(alignment: centered ? .center : .leading, spacing: 18) {
                            ForEach(Array(service.lyrics.enumerated()), id: \.offset) { i, line in
                                let active = i == (index ?? -1)
                                Text(line.text)
                                    .font(.system(size: (active ? 23 : 17) * fontScale,
                                                  weight: active ? .bold : .medium))
                                    .foregroundStyle(active ? Color.white : Color.white.opacity(0.42))
                                    .shadow(color: active ? .black.opacity(0.35) : .clear, radius: 6, y: 1)
                                    .multilineTextAlignment(centered ? .center : .leading)
                                    .frame(maxWidth: .infinity,
                                           alignment: centered ? .center : .leading)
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
                    }
                    .onChange(of: index) { _, newIndex in
                        guard let newIndex else { return }
                        withAnimation(.easeInOut(duration: 0.32)) {
                            proxy.scrollTo(newIndex, anchor: .center)
                        }
                    }
                    .onAppear {
                        index = service.lyricIndex(at: service.estimatedPosition())
                        DispatchQueue.main.async {
                            if let index {
                                proxy.scrollTo(index, anchor: .center)
                            }
                        }
                    }
                }
            }
        }
    }
}

private enum PlayerPage {
    case player
    case lyrics
    case queue
}

/// 全屏播放页：图1 播放 / 图2 歌词 / 图3 播放队列，底部按钮切换。
struct NowPlayingView: View {
    @ObservedObject var service: PlayerService
    @ObservedObject var theme: Customization
    var onClose: () -> Void

    @State private var page: PlayerPage = .player
    @State private var dragValue: Double?
    @State private var volumeLocal: Double?
    @State private var heartPulse = false

    private var st: PlayerState { service.state }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                background(for: geo)
                    .ignoresSafeArea()

                VStack(spacing: 0) {
                    topBar
                    content(for: geo)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    bottomControls
                    bottomDock
                }
                .padding(.horizontal, 22)
                .padding(.top, 52)
                .padding(.bottom, 22)
                .frame(width: geo.size.width, alignment: .top)
                .clipped()
            }
        }
        .preferredColorScheme(.dark)
    }

    // MARK: - 背景

    @ViewBuilder
    private func background(for geo: GeometryProxy) -> some View {
        ZStack {
            Color(red: 0.16, green: 0.11, blue: 0.22)
            if !st.cover.isEmpty {
                CoverImage(url: st.cover, seed: st.song, size: max(geo.size.width, geo.size.height),
                           cornerRadius: 0)
                    .scaleEffect(1.55)
                    .blur(radius: 65)
                    .opacity(page == .queue ? 0.45 : 0.62)
            }
            LinearGradient(
                colors: [Color.black.opacity(0.24),
                         Color(red: 0.22, green: 0.11, blue: 0.28).opacity(page == .queue ? 0.70 : 0.58),
                         Color.black.opacity(page == .queue ? 0.82 : 0.70)],
                startPoint: .top, endPoint: .bottom
            )
        }
        .clipped()
    }

    // MARK: - 顶部

    @ViewBuilder
    private var topBar: some View {
        if page == .player {
            HStack {
                closeButton
                Spacer(minLength: 0)
                VStack(spacing: 1) {
                    Text("正在播放")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.9))
                    Text("潇潇乐")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.42))
                }
                Spacer(minLength: 0)
                Color.clear.frame(width: 38, height: 38)
            }
            .padding(.bottom, 10)
        } else {
            HStack(spacing: 10) {
                miniNowPlayingCard
                Spacer(minLength: 0)
                closeButton
                    .fixedSize(horizontal: true, vertical: false)
            }
            .padding(.bottom, 10)
        }
    }

    private var closeButton: some View {
        Button {
            onClose()
        } label: {
            Image(systemName: "chevron.down")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(.white.opacity(0.85))
                .glassIconButton(size: 38)
        }
        .buttonStyle(LiquidPressStyle(scale: 0.9, glow: false))
        .accessibilityLabel("收起播放页")
    }

    private var miniNowPlayingCard: some View {
        HStack(spacing: 10) {
            Button {
                page = .player
            } label: {
                HStack(spacing: 10) {
                    CoverImage(url: st.cover, seed: st.song.isEmpty ? "空" : st.song, size: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(st.song.isEmpty ? "未在播放" : st.song)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text(st.artist.isEmpty ? " " : st.artist)
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.68))
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: 190, alignment: .leading)
            }
            .buttonStyle(.plain)

            Button {
                heartPulse = true
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                service.toggleLike()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { heartPulse = false }
            } label: {
                Image(systemName: st.liked ? "star.fill" : "star")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(st.liked ? Color.amAccent : Color.white.opacity(0.82))
                    .scaleEffect(heartPulse ? 1.2 : 1.0)
            }
            .buttonStyle(.plain)

            Button {
                page = .queue
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.78))
                    .frame(width: 24, height: 30)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("播放队列")
        }
        .frame(maxWidth: 260, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Color.black.opacity(0.24), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.6)
        )
    }

    // MARK: - 页面内容

    @ViewBuilder
    private func content(for geo: GeometryProxy) -> some View {
        switch page {
        case .player:
            playerContent(geo)
        case .lyrics:
            lyricsContent(geo)
        case .queue:
            queueContent
        }
    }

    private func playerContent(_ geo: GeometryProxy) -> some View {
        ScrollView {
            VStack(spacing: 20) {
                CoverImage(url: st.cover,
                           seed: st.song.isEmpty ? "未播放" : st.song,
                           size: min(max(geo.size.width - 92, 210), 330),
                           symbol: "music.note",
                           cornerRadius: 16)
                    .shadow(color: .black.opacity(0.55), radius: 28, y: 16)
                    .scaleEffect(st.playing ? 1.0 : 0.95)
                    .animation(.spring(response: 0.55, dampingFraction: 0.82), value: st.playing)
                    .padding(.top, 6)

                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(st.song.isEmpty ? "等待音乐播放…" : st.song)
                            .font(.system(size: 24, weight: .bold))
                            .foregroundStyle(.white)
                            .lineLimit(2)
                        Text(st.artist.isEmpty ? " " : st.artist)
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(Color.amAccent)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)

                    Button {
                        heartPulse = true
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                        service.toggleLike()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { heartPulse = false }
                    } label: {
                        Image(systemName: st.liked ? "star.fill" : "star")
                            .font(.system(size: 21, weight: .semibold))
                            .foregroundStyle(st.liked ? Color.amAccent : Color.white.opacity(0.82))
                            .scaleEffect(heartPulse ? 1.18 : 1.0)
                            .frame(width: 38, height: 38)
                    }
                    .buttonStyle(.plain)

                    Button {
                        page = .queue
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 21, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.78))
                            .frame(width: 34, height: 38)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("播放队列")
                }

                Spacer(minLength: 6)
            }
            .padding(.bottom, 12)
        }
        .scrollIndicators(.hidden)
    }

    private func lyricsContent(_ geo: GeometryProxy) -> some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            SyncedLyricsView(
                service: service,
                height: max(300, geo.size.height * 0.46),
                showsHeader: false,
                fontScale: 1.05,
                centered: true
            )
            Spacer(minLength: 0)
        }
        .frame(width: geo.size.width)
        .frame(maxHeight: .infinity)
        .clipped()
    }

    private var queueContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                modeRow
                HStack {
                    Text("继续播放")
                        .font(.headline)
                        .foregroundStyle(.white)
                    Spacer(minLength: 0)
                    Text("\(queueItems.count) 首")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.45))
                }
                .padding(.top, 4)

                if queueItems.isEmpty {
                    VStack(spacing: 8) {
                        if service.tracksLoading {
                            ProgressView().controlSize(.small).tint(.white)
                        }
                        Text(service.tracksLoading ? "正在读取我喜欢的音乐…" : "暂无队列，播放一首歌后显示")
                            .font(.footnote)
                            .foregroundStyle(.white.opacity(0.5))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 26)
                } else {
                    VStack(spacing: 0) {
                        ForEach(queueItems) { item in
                            Button {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                service.playTrack(item)
                            } label: {
                                HStack(spacing: 12) {
                                    CoverImage(url: item.cover ?? "", seed: item.title, size: 46)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(item.title)
                                            .font(.subheadline.weight(.medium))
                                            .foregroundStyle(item.title == st.song ? Color.amAccent : .white)
                                            .lineLimit(1)
                                        Text(item.artist)
                                            .font(.caption)
                                            .foregroundStyle(.white.opacity(0.45))
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: 0)
                                    Image(systemName: item.title == st.song ? "speaker.wave.2.fill" : "ellipsis")
                                        .font(.caption)
                                        .foregroundStyle(item.title == st.song ? Color.amAccent : .white.opacity(0.35))
                                }
                                .padding(.vertical, 8)
                                .padding(.horizontal, 4)
                            }
                            .buttonStyle(RowHighlightStyle())

                            if item.id != queueItems.last?.id {
                                Divider().overlay(Color.white.opacity(0.08)).padding(.leading, 58)
                            }
                        }
                    }
                    .background(Color.black.opacity(0.20),
                                in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
            }
            .padding(.bottom, 14)
        }
        .scrollIndicators(.hidden)
        .task {
            if service.tracks.isEmpty {
                await service.loadTracks(key: "liked", title: "我喜欢的音乐")
            }
        }
    }

    private var queueItems: [TrackItem] {
        if !service.tracks.isEmpty {
            return Array(service.tracks.prefix(60))
        }
        guard !st.song.isEmpty else { return [] }
        return [TrackItem(i: -1, title: st.song, artist: st.artist, dur: nil, cover: st.cover)]
    }

    private var modeRow: some View {
        HStack(spacing: 8) {
            ForEach([PlayMode.shuffle, .order, .list, .single], id: \.rawValue) { m in
                Button {
                    UIImpactFeedbackGenerator(style: .soft).impactOccurred()
                    service.setMode(m)
                } label: {
                    Image(systemName: m.icon)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(service.mode == m ? Color.white : Color.white.opacity(0.55))
                        .frame(maxWidth: .infinity)
                        .frame(height: 38)
                        .background(
                            Capsule().fill(service.mode == m ? Color.amAccent.opacity(0.85)
                                                             : Color.white.opacity(0.08))
                        )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(m.label)
            }
        }
        .padding(.top, 2)
    }

    // MARK: - 底部控制

    private var bottomControls: some View {
        VStack(spacing: 8) {
            progressBlock
            compactTransport
            volumeBlock
                .padding(.bottom, 2)
        }
        .padding(.top, 4)
        .frame(maxWidth: .infinity)
    }

    private var progressBlock: some View {
        VStack(spacing: 0) {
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
        .frame(maxWidth: .infinity)
    }

    private var compactTransport: some View {
        HStack(spacing: 32) {
            Button { service.previous() } label: {
                Image(systemName: "backward.fill")
                    .font(.system(size: 23, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 56, height: 56)
            }
            .buttonStyle(LiquidPressStyle(scale: 0.9))

            Button {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                service.togglePlay()
            } label: {
                Group {
                    if service.transportPending {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: st.playing ? "pause.fill" : "play.fill")
                            .font(.system(size: 30, weight: .bold))
                            .foregroundStyle(.white)
                            .contentTransition(.symbolEffect(.replace))
                    }
                }
                .frame(width: 76, height: 76)
                .background(Color.white.opacity(0.10), in: Circle())
                .overlay(Circle().strokeBorder(Color.white.opacity(0.10), lineWidth: 0.8))
            }
            .buttonStyle(LiquidPressStyle(scale: 0.94))

            Button { service.next() } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: 23, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 56, height: 56)
            }
            .buttonStyle(LiquidPressStyle(scale: 0.9))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 2)
    }

    private var volumeBlock: some View {
        HStack(spacing: 9) {
            Button { service.toggleMute() } label: {
                Image(systemName: st.muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.60))
                    .frame(width: 24, height: 24)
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
            .tint(.white.opacity(0.55))

            Text("\(Int(volumeLocal ?? st.volume))")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.white.opacity(0.40))
                .frame(width: 24, alignment: .trailing)
        }
    }

    private var bottomDock: some View {
        HStack {
            dockButton(icon: "quote.bubble", active: page == .lyrics, label: "歌词") {
                withAnimation(.easeInOut(duration: 0.2)) { page = .lyrics }
            }

            Spacer(minLength: 0)

            Image(systemName: "airplayaudio")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.white.opacity(0.55))
                .frame(width: 38, height: 38)
                .accessibilityLabel("AirPlay")

            Spacer(minLength: 0)

            dockButton(icon: "list.bullet", active: page == .queue, label: "播放队列") {
                withAnimation(.easeInOut(duration: 0.2)) { page = .queue }
            }
        }
        .padding(.top, 6)
        .padding(.horizontal, 18)
    }

    private func dockButton(icon: String, active: Bool, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(active ? Color.amAccent : Color.white.opacity(0.48))
                .frame(width: 52, height: 38)
                .background(
                    Capsule().fill(active ? Color.white.opacity(0.13) : Color.clear)
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func formatTime(_ value: Double) -> String {
        guard value.isFinite, value > 0 else { return "0:00" }
        let total = Int(value)
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// 真正的 AirPlay 路由按钮，避免底栏中间是个没反应的假图标。
private struct AirPlayRoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = .white
        view.activeTintColor = UIColor(red: 0.98, green: 0.17, blue: 0.28, alpha: 1)
        view.prioritizesVideoDevices = false
        return view
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}
