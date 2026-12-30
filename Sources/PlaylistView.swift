import SwiftUI

/// 歌单详情：展示完整曲目列表，支持点单首播放、播放全部
struct PlaylistSheet: View {
    @ObservedObject var service: PlayerService
    let key: String
    let title: String
    let subtitle: String
    let accent: [Color]

    @Environment(\.dismiss) private var dismiss

    private var st: PlayerState { service.state }

    var body: some View {
        NavigationStack {
            ZStack {
                AuroraBackground(playing: st.playing)
                ScrollView {
                    VStack(spacing: 16) {
                        header
                        content
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 30)
                }
                .scrollIndicators(.hidden)
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
        .task {
            if service.tracksKey != key || service.tracks.isEmpty {
                await service.loadTracks(key: key, title: title)
            }
        }
    }

    private var header: some View {
        VStack(spacing: 10) {
            HStack(spacing: 14) {
                Image(systemName: key == "liked" ? "heart.fill" : "calendar")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 58, height: 58)
                    .background(
                        LinearGradient(colors: accent, startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                    )
                    .shadow(color: accent.first?.opacity(0.4) ?? .clear, radius: 12, y: 6)
                VStack(alignment: .leading, spacing: 4) {
                    Text(subtitle)
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.6))
                    Text("共 \(service.tracks.count) 首")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.white.opacity(0.45))
                }
                Spacer(minLength: 0)
            }
            Button {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                service.playWholePlaylist(key: key, title: title)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "play.fill")
                    Text("播放整张歌单")
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 13)
                .background(
                    LinearGradient(colors: accent, startPoint: .leading, endPoint: .trailing),
                    in: Capsule()
                )
            }
            .buttonStyle(ScaleButtonStyle())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }

    @ViewBuilder
    private var content: some View {
        if service.tracksLoading {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text(service.tracksMessage.isEmpty ? "正在读取歌单…" : service.tracksMessage)
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.6))
                Spacer()
            }
            .glassCard(padding: 14)
        } else if service.tracks.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("暂时读不到曲目")
                    .font(.headline)
                Text(service.tracksMessage.isEmpty
                     ? "在电脑上启动 v12_bridge.py 增强服务后，歌单才能列出全部歌曲。"
                     : service.tracksMessage)
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.6))
                Button("重新读取") {
                    Task { await service.loadTracks(key: key, title: title) }
                }
                .font(.footnote.weight(.semibold))
                .padding(.top, 4)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassCard()
        } else {
            LazyVStack(spacing: 0) {
                ForEach(service.tracks) { item in
                    let isCurrent = st.song == item.title
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        service.playTrack(item)
                    } label: {
                        HStack(spacing: 12) {
                            ZStack {
                                CoverImage(url: item.cover ?? "",
                                           seed: item.title.isEmpty ? "空" : item.title,
                                           size: 40,
                                           symbol: "music.note",
                                           cornerRadius: 6)
                                if isCurrent && st.playing {
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(Color.black.opacity(0.42))
                                    PlayingBars(color: .white)
                                }
                            }
                            .frame(width: 40, height: 40)

                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.title.isEmpty ? "未知歌曲" : item.title)
                                    .font(.subheadline.weight(isCurrent ? .semibold : .medium))
                                    .foregroundStyle(isCurrent ? Color.white : Color.white.opacity(0.92))
                                    .lineLimit(1)
                                Text(item.artist)
                                    .font(.caption)
                                    .foregroundStyle(.white.opacity(0.5))
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 0)
                            if let dur = item.dur, !dur.isEmpty {
                                Text(dur)
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.white.opacity(0.4))
                            }
                            Image(systemName: "play.fill")
                                .font(.caption2)
                                .foregroundStyle(.white.opacity(0.4))
                        }
                        .padding(.vertical, 11)
                        .padding(.horizontal, 6)
                    }
                    .buttonStyle(RowHighlightStyle())
                    if item.i != (service.tracks.last?.i ?? -1) {
                        Divider().overlay(Color.white.opacity(0.07)).padding(.leading, 58)
                    }
                }

                Text("已加载全部 \(service.tracks.count) 首")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.35))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
            }
            .glassCard(padding: 8)
        }
    }
}

/// 三根随播放跳动的音量条
struct PlayingBars: View {
    var color: Color = .white
    @State private var phase = false

    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<3) { i in
                Capsule()
                    .fill(color)
                    .frame(width: 3, height: phase ? (i == 1 ? 14 : 9) : (i == 1 ? 8 : 13))
                    .animation(
                        .easeInOut(duration: 0.55).repeatForever(autoreverses: true)
                            .delay(Double(i) * 0.12),
                        value: phase
                    )
            }
        }
        .frame(width: 18, height: 16)
        .onAppear { phase = true }
    }
}
