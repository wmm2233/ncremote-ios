import SwiftUI
import UIKit

enum RemoteTab: String, CaseIterable, Identifiable {
    case player = "播放"
    case discover = "发现"
    case search = "搜索"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .player: return "play.circle"
        case .discover: return "sparkles"
        case .search: return "magnifyingglass"
        }
    }
}

struct ContentView: View {
    @ObservedObject var service: PlayerService
    @ObservedObject var settings: AppSettings

    @State private var showSettings = false
    @State private var dragValue: Double?
    @State private var tab: RemoteTab = .player
    @State private var heartPulse = false

    private var st: PlayerState { service.state }

    var body: some View {
        NavigationStack {
            ZStack {
                AuroraBackground(playing: st.playing)
                ScrollView {
                    VStack(spacing: 18) {
                        tabBar
                        Group {
                            switch tab {
                            case .player:
                                playerPage
                            case .discover:
                                discoverPage
                            case .search:
                                searchPage
                            }
                        }
                        .transition(.asymmetric(
                            insertion: .opacity.combined(with: .move(edge: .trailing)),
                            removal: .opacity
                        ))
                    }
                    .padding(.horizontal, 18)
                    .padding(.bottom, 28)
                }
                .scrollIndicators(.hidden)
            }
            .navigationTitle("网易云遥控")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showSettings = true
                    } label: {
                        Image(systemName: "gearshape")
                    }
                }
            }
            .sheet(isPresented: $showSettings) {
                SettingsView(settings: settings, service: service)
            }
        }
        .preferredColorScheme(.dark)
        .task {
            if settings.base.isEmpty || settings.token.isEmpty {
                showSettings = true
            } else {
                service.start()
            }
        }
    }

    // MARK: - 顶部页签

    private var tabBar: some View {
        HStack(spacing: 4) {
            ForEach(RemoteTab.allCases) { item in
                let selected = tab == item
                Button {
                    let generator = UIImpactFeedbackGenerator(style: .soft)
                    generator.impactOccurred()
                    withAnimation(.spring(response: 0.38, dampingFraction: 0.82)) {
                        tab = item
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: item.icon)
                            .font(.caption.weight(.semibold))
                        Text(item.rawValue)
                            .font(.subheadline.weight(selected ? .semibold : .regular))
                    }
                    .foregroundStyle(selected ? Color.white : Color.white.opacity(0.55))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background {
                        if selected {
                            Capsule()
                                .fill(Color.white.opacity(0.16))
                                .matchedGeometryEffect(id: "tabpilot", in: tabNS)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.10), lineWidth: 0.6))
    }

    @Namespace private var tabNS

    // MARK: - 播放页

    private var playerPage: some View {
        VStack(spacing: 18) {
            nowPlayingCard
            progressBlock
            transportBlock
            volumeBlock
            lyricsBlock
        }
    }

    private var nowPlayingCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(st.song.isEmpty ? "等待音乐播放…" : st.song)
                        .font(.title2.weight(.semibold))
                        .lineLimit(2)
                        .contentTransition(.opacity)
                    Text(st.artist.isEmpty ? " " : st.artist)
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.65))
                        .contentTransition(.opacity)
                }
                Spacer(minLength: 0)
                likeButton
            }
            HStack(spacing: 8) {
                Circle()
                    .fill(st.connected ? Color.green : Color.orange)
                    .frame(width: 7, height: 7)
                    .scaleEffect(st.playing ? 1.0 : 0.75)
                    .animation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true), value: st.playing)
                Text(service.status)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.6))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: st.song)
    }

    private var likeButton: some View {
        Button {
            let generator = UINotificationFeedbackGenerator()
            generator.notificationOccurred(.success)
            withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) {
                heartPulse = true
            }
            service.toggleLike()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                withAnimation(.spring(response: 0.4, dampingFraction: 0.7)) { heartPulse = false }
            }
        } label: {
            Image(systemName: st.liked ? "heart.fill" : "heart")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(st.liked ? Color(red: 1.0, green: 0.36, blue: 0.45) : Color.white.opacity(0.55))
                .scaleEffect(heartPulse ? 1.25 : 1.0)
                .symbolEffect(.bounce, value: st.liked)
                .frame(width: 42, height: 42)
                .background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().strokeBorder(Color.white.opacity(0.12), lineWidth: 0.8))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(st.liked ? "取消喜欢" : "喜欢")
    }

    private var progressBlock: some View {
        VStack(spacing: 6) {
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
            .tint(Color(red: 1.0, green: 0.36, blue: 0.45))
            HStack {
                Text(formatTime(dragValue ?? st.current))
                Spacer()
                Text(formatTime(st.total))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.white.opacity(0.55))
        }
        .glassCard(padding: 14)
    }

    private var transportBlock: some View {
        HStack(spacing: 34) {
            Button { service.previous() } label: {
                Image(systemName: "backward.fill")
                    .font(.title3)
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(width: 54, height: 54)
                    .background(.ultraThinMaterial, in: Circle())
            }
            Button { service.togglePlay() } label: {
                Image(systemName: st.playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 30, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 84, height: 84)
                    .background(
                        LinearGradient(colors: [Color(red: 1.0, green: 0.40, blue: 0.48),
                                                Color(red: 0.62, green: 0.30, blue: 0.92)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: Circle()
                    )
                    .shadow(color: Color(red: 0.9, green: 0.3, blue: 0.6).opacity(0.45), radius: 18, y: 8)
                    .contentTransition(.symbolEffect(.replace))
            }
            Button { service.next() } label: {
                Image(systemName: "forward.fill")
                    .font(.title3)
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(width: 54, height: 54)
                    .background(.ultraThinMaterial, in: Circle())
            }
        }
        .buttonStyle(.plain)
        .animation(.spring(response: 0.4, dampingFraction: 0.8), value: st.playing)
    }

    private var volumeBlock: some View {
        HStack(spacing: 12) {
            Button { service.toggleMute() } label: {
                Image(systemName: st.muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .foregroundStyle(.white.opacity(0.7))
            }
            .buttonStyle(.plain)
            Slider(
                value: Binding(get: { st.volume }, set: { service.setVolume($0) }),
                in: 0...100
            )
            .tint(.white.opacity(0.7))
            Text("\(Int(st.volume))")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.white.opacity(0.55))
                .frame(width: 28, alignment: .trailing)
        }
        .glassCard(padding: 14)
    }

    private var lyricsBlock: some View {
        let index = service.currentLyricIndex()
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("歌词")
                    .font(.headline)
                Spacer()
                if st.loading { ProgressView().controlSize(.mini) }
            }
            if service.lyrics.isEmpty {
                Text(st.loading ? "歌词加载中…" : "暂无歌词")
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.5))
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 12) {
                            ForEach(Array(service.lyrics.enumerated()), id: \.offset) { i, line in
                                Text(line.text)
                                    .font(.callout)
                                    .foregroundStyle(i == index ? Color.white : Color.white.opacity(0.42))
                                    .fontWeight(i == index ? .semibold : .regular)
                                    .scaleEffect(i == index ? 1.04 : 1.0, anchor: .leading)
                                    .animation(.spring(response: 0.35, dampingFraction: 0.8), value: index)
                                    .id(i)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .scrollIndicators(.hidden)
                    .frame(height: 220)
                    .onChange(of: index) { _, newValue in
                        guard let newValue else { return }
                        withAnimation(.easeInOut(duration: 0.3)) {
                            proxy.scrollTo(newValue, anchor: .center)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }

    // MARK: - 发现页

    private var discoverPage: some View {
        VStack(spacing: 14) {
            playlistCard(
                title: "每日推荐",
                subtitle: "每天 6 点更新，按你的口味挑 30 首",
                icon: "calendar",
                tint: LinearGradient(colors: [Color(red: 0.98, green: 0.44, blue: 0.42),
                                              Color(red: 0.86, green: 0.26, blue: 0.52)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing),
                action: { service.playPlaylist("daily", title: "每日推荐") }
            )
            playlistCard(
                title: "我喜欢的音乐",
                subtitle: "红心歌单，一键从第一首开始播",
                icon: "heart.fill",
                tint: LinearGradient(colors: [Color(red: 0.62, green: 0.36, blue: 0.96),
                                              Color(red: 0.36, green: 0.30, blue: 0.86)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing),
                action: { service.playPlaylist("liked", title: "我喜欢的音乐") }
            )
            Text("点一下就会让电脑端的网易云开始播放对应的歌单。")
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.45))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 4)
        }
    }

    private func playlistCard(title: String, subtitle: String, icon: String,
                              tint: LinearGradient, action: @escaping () -> Void) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            action()
        } label: {
            HStack(spacing: 16) {
                Image(systemName: icon)
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 62, height: 62)
                    .background(tint, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .shadow(color: .black.opacity(0.22), radius: 10, y: 5)
                VStack(alignment: .leading, spacing: 5) {
                    Text(title).font(.headline)
                    Text(subtitle)
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.6))
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                Image(systemName: "play.circle.fill")
                    .font(.title2)
                    .foregroundStyle(.white.opacity(0.8))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(ScaleButtonStyle())
        .glassCard()
    }

    // MARK: - 搜索页

    private var searchPage: some View {
        VStack(spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.white.opacity(0.5))
                TextField("搜索歌曲、歌手", text: $searchText)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .onSubmit { runSearch() }
                if !searchText.isEmpty {
                    Button {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { searchText = "" }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.white.opacity(0.4))
                    }
                    .buttonStyle(.plain)
                }
                Button("搜索") { runSearch() }
                    .font(.subheadline.weight(.semibold))
                    .disabled(service.searching || searchText.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .glassCard(padding: 14)

            if service.searching {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text(service.searchMessage.isEmpty ? "搜索中…" : service.searchMessage)
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.6))
                    Spacer()
                }
                .padding(.horizontal, 6)
            } else if !service.searchMessage.isEmpty {
                Text(service.searchMessage)
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.55))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 6)
            }

            if !service.searchResults.isEmpty {
                VStack(spacing: 0) {
                    ForEach(service.searchResults) { item in
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            service.playSearchItem(item)
                        } label: {
                            HStack(spacing: 12) {
                                Text("\(item.i + 1)")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.white.opacity(0.35))
                                    .frame(width: 22)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.title.isEmpty ? "未知歌曲" : item.title)
                                        .font(.subheadline.weight(.medium))
                                        .lineLimit(1)
                                    HStack(spacing: 6) {
                                        Text(item.artist)
                                            .lineLimit(1)
                                        if let vip = item.vip, vip {
                                            Text("VIP")
                                                .font(.system(size: 9, weight: .bold))
                                                .padding(.horizontal, 4)
                                                .padding(.vertical, 1)
                                                .background(Color.orange.opacity(0.85), in: Capsule())
                                        }
                                    }
                                    .font(.caption)
                                    .foregroundStyle(.white.opacity(0.5))
                                }
                                Spacer(minLength: 0)
                                Image(systemName: "play.fill")
                                    .font(.caption)
                                    .foregroundStyle(.white.opacity(0.45))
                            }
                            .padding(.vertical, 11)
                            .padding(.horizontal, 4)
                        }
                        .buttonStyle(RowHighlightStyle())
                        if item.i != (service.searchResults.last?.i ?? -1) {
                            Divider().overlay(Color.white.opacity(0.08)).padding(.leading, 34)
                        }
                    }
                }
                .glassCard(padding: 8)
            }
        }
    }

    @State private var searchText = ""

    private func runSearch() {
        let q = searchText.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        Task { await service.runSearch(q) }
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    private func formatTime(_ value: Double) -> String {
        guard value.isFinite, value > 0 else { return "0:00" }
        let total = Int(value)
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

// MARK: - 按钮样式

struct ScaleButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.965 : 1.0)
            .animation(.spring(response: 0.28, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

struct RowHighlightStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.white.opacity(configuration.isPressed ? 0.10 : 0.0))
            )
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var service: PlayerService
    @Environment(\.dismiss) private var dismiss

    @State private var addressField = ""
    @State private var baseField = ""
    @State private var tokenField = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("粘贴电脑上的访问地址") {
                    TextField("http://192.168.1.222:8000/?t=xxx", text: $addressField)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    Button("解析并填入") {
                        settings.applyPastedAddress(addressField)
                        baseField = settings.base
                        tokenField = settings.token
                    }
                }

                Section("手动填写") {
                    TextField("服务地址，如 http://192.168.1.222:8000", text: $baseField)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    TextField("访问口令", text: $tokenField)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }

                Section {
                    Button("保存并连接") {
                        settings.base = baseField.trimmingCharacters(in: .whitespacesAndNewlines)
                        settings.token = tokenField.trimmingCharacters(in: .whitespacesAndNewlines)
                        service.start()
                        dismiss()
                    }
                    Button("断开 / 停止后台媒体控制", role: .destructive) {
                        service.stop()
                    }
                }

                Section("说明") {
                    Text("电脑端先运行「启动遥控.bat」，然后把这个地址填进来。搜索、每日推荐、我喜欢的音乐都通过电脑端客户端完成，所以电脑上要开着网易云。锁屏与灵动岛的控制需要 App 保持后台音频在播，不要上滑杀掉。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("设置")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .onAppear {
                baseField = settings.base
                tokenField = settings.token
            }
        }
    }
}
