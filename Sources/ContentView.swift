import SwiftUI
import UIKit

enum RemoteTab: String, CaseIterable, Identifiable {
    case home = "主页"
    case discover = "新发现"
    case library = "资料库"
    case search = "搜索"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .home: return "play.square"
        case .discover: return "sparkles"
        case .library: return "square.stack"
        case .search: return "magnifyingglass"
        }
    }

    var selectedIcon: String {
        switch self {
        case .home: return "play.square.fill"
        case .discover: return "sparkles"
        case .library: return "square.stack.fill"
        case .search: return "magnifyingglass"
        }
    }
}

/// 歌单路由，用来驱动详情页
struct PlaylistRoute: Identifiable, Hashable {
    let key: String
    let title: String
    let subtitle: String
    var id: String { key }
}

struct ContentView: View {
    @ObservedObject var service: PlayerService
    @ObservedObject var settings: AppSettings
    @ObservedObject var theme: Customization

    @State private var showSettings = false
    @State private var showPlayer = false
    @State private var dragValue: Double?
    @State private var tab: RemoteTab = .home
    @State private var route: PlaylistRoute?
    @State private var searchText = ""
    @State private var heartPulse = false
    @State private var volumeLocal: Double?

    private var st: PlayerState { service.state }

    var body: some View {
        mainContent
        .preferredColorScheme(.dark)
        .fullScreenCover(isPresented: $showPlayer) {
            NowPlayingView(service: service, theme: theme) {
                showPlayer = false
            }
            .ignoresSafeArea()
        }
        .sheet(isPresented: $showSettings) {
            SettingsView(settings: settings, service: service, theme: theme)
        }
        .sheet(item: $route) { r in
            PlaylistSheet(service: service,
                          key: r.key,
                          title: r.title,
                          subtitle: r.subtitle,
                          accent: r.key == "liked"
                            ? [Color(red: 0.96, green: 0.20, blue: 0.44), Color(red: 0.62, green: 0.16, blue: 0.86)]
                            : [Color(red: 1.0, green: 0.42, blue: 0.34), Color(red: 0.93, green: 0.15, blue: 0.30)])
        }
        .task {
            if settings.base.isEmpty || !settings.hasLogin {
                showSettings = true
            } else {
                service.start()
                service.refreshMode()
            }
        }
    }

    /// 主界面：原生 TabView，Tab 栏和导航栏的液态玻璃由 iOS 26 自动提供。
    /// 迷你播放条用系统的 tabViewBottomAccessory，正常尺寸时自动排在页签栏上方，
    /// 不会再压住“主页/新发现/资料库/搜索”。
    @ViewBuilder
    private var mainContent: some View {
        if #available(iOS 26.0, *) {
            tabsView
                .tabViewBottomAccessory {
                    miniPlayerBar
                }
        } else {
            tabsView
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    miniPlayerBar
                }
        }
    }

    private var tabsView: some View {
        TabView(selection: $tab) {
            homePage
                .tabItem { Label("主页", systemImage: "play.square") }
                .tag(RemoteTab.home)
            discoverPage
                .tabItem { Label("新发现", systemImage: "sparkles") }
                .tag(RemoteTab.discover)
            libraryPage
                .tabItem { Label("资料库", systemImage: "square.stack") }
                .tag(RemoteTab.library)
            searchPage
                .tabItem { Label("搜索", systemImage: "magnifyingglass") }
                .tag(RemoteTab.search)
        }
        .tint(Color.amAccent)
        .background {
            ScreenAppBackground(theme: theme, playing: st.playing)
                .transaction { $0.animation = nil }
        }
    }

    private var miniPlayerBar: some View {
        MiniPlayerBar(service: service) {
            showPlayer = true
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 4)
        .padding(.vertical, 2)
    }

    // MARK: - 主页（正在播放）

    private var homePage: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    VStack(spacing: 16) {
                        Button {
                            UIImpactFeedbackGenerator(style: .soft).impactOccurred()
                            showPlayer = true
                        } label: {
                            CoverImage(url: st.cover,
                                       seed: st.song.isEmpty ? "未播放" : st.song,
                                       size: 248, symbol: "music.note", cornerRadius: 12)
                                .shadow(color: .black.opacity(0.55), radius: 24, y: 14)
                                .scaleEffect(st.playing ? 1.0 : 0.94)
                                .animation(.spring(response: 0.5, dampingFraction: 0.8), value: st.playing)
                        }
                        .buttonStyle(ScaleButtonStyle())
                        .accessibilityLabel("打开播放页")

                        VStack(spacing: 4) {
                            Text(st.song.isEmpty ? "等待音乐播放…" : st.song)
                                .font(.title3.weight(.semibold))
                                .foregroundStyle(.white)
                                .lineLimit(2)
                                .multilineTextAlignment(.center)
                            Text(st.artist.isEmpty ? " " : st.artist)
                                .font(.subheadline)
                                .foregroundStyle(Color.amAccent)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity)

                    progressBlock
                    transportBlock
                    volumeBlock
                    lyricsBlock
                }
                .padding(.horizontal, 18)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
            .background {
                ScreenAppBackground(theme: theme, playing: st.playing)
            }
            .navigationTitle("正在播放")
            .toolbar { settingsToolbar }
        }
    }

    @ToolbarContentBuilder
    private var settingsToolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                showSettings = true
            } label: {
                Image(systemName: "gearshape")
            }
            .accessibilityLabel("设置")
        }
    }

    private var settingsButton: some View {
        Button {
            showSettings = true
        } label: {
            Image(systemName: "gearshape")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Color.amAccent)
                .frame(width: 38, height: 38)
                .background(Color.white.opacity(0.08), in: Circle())
                .clipShape(Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityLabel("设置")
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
        HStack(spacing: 26) {
            Button {
                service.cycleMode()
            } label: {
                Image(systemName: service.mode.icon)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Color.amAccent)
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(service.mode.label)

            Button { service.previous() } label: {
                Image(systemName: "backward.fill")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(.white)
                    .glassIconButton(size: 52)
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
                            .font(.system(size: 30, weight: .bold))
                            .foregroundStyle(.white)
                            .symbolReplaceEffect()
                    }
                }
                .glassCircle(diameter: 76)
            }
            .buttonStyle(LiquidPressStyle(scale: 0.94, glow: false))

            Button { service.next() } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(.white)
                    .glassIconButton(size: 52)
            }
            .buttonStyle(LiquidPressStyle())

            Button {
                heartPulse = true
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                service.toggleLike()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { heartPulse = false }
            } label: {
                Image(systemName: st.liked ? "heart.fill" : "heart")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(st.liked ? Color.amAccent : Color.white.opacity(0.7))
                    .scaleEffect(heartPulse ? 1.2 : 1.0)
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(st.liked ? "取消喜欢" : "喜欢")
        }
        .frame(maxWidth: .infinity)
        .animation(.spring(response: 0.32, dampingFraction: 0.8), value: st.playing)
        .padding(.bottom, 16)
        .overlay(alignment: .bottom) {
            Text(service.mode.label)
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.42))
        }
    }

    private var volumeBlock: some View {
        HStack(spacing: 10) {
            Button { service.toggleMute() } label: {
                Image(systemName: st.muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.6))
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
            .tint(.white.opacity(0.6))
            Text("\(Int(volumeLocal ?? st.volume))")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.white.opacity(0.45))
                .frame(width: 26, alignment: .trailing)
        }
    }

    private var lyricsBlock: some View {
        SyncedLyricsView(service: service, height: 190, showsHeader: true)
            .padding(16)
            .glassSurface(radius: 18)
    }

    // MARK: - 新发现

    private var discoverPage: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    bigCard(
                        title: "每日推荐",
                        subtitle: "每天 6 点更新 · 按你的口味挑 30 首",
                        icon: "calendar",
                        colors: [Color(red: 1.0, green: 0.42, blue: 0.34), Color(red: 0.93, green: 0.15, blue: 0.30)],
                        route: PlaylistRoute(key: "daily", title: "每日推荐", subtitle: "按你的口味挑选的 30 首")
                    )
                    bigCard(
                        title: "我喜欢的音乐",
                        subtitle: "红心歌单 · 想听的都在这",
                        icon: "heart.fill",
                        colors: [Color(red: 0.96, green: 0.20, blue: 0.44), Color(red: 0.62, green: 0.16, blue: 0.86)],
                        route: PlaylistRoute(key: "liked", title: "我喜欢的音乐", subtitle: "你的红心收藏")
                    )

                    Text("点开卡片可以看完整曲目、单首点播。")
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.4))
                }
                .padding(.horizontal, 18)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
            .background {
                ScreenAppBackground(theme: theme, playing: st.playing)
            }
            .navigationTitle("新发现")
            .toolbar { settingsToolbar }
        }
    }

    private func bigCard(title: String, subtitle: String, icon: String,
                         colors: [Color], route: PlaylistRoute) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            self.route = route
        } label: {
            HStack(spacing: 16) {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 78, height: 78)
                    .overlay(
                        Image(systemName: icon)
                            .font(.system(size: 30, weight: .semibold))
                            .foregroundStyle(.white)
                    )
                    .shadow(color: (colors.first ?? .clear).opacity(0.35), radius: 12, y: 6)
                VStack(alignment: .leading, spacing: 5) {
                    Text(title)
                        .font(.headline)
                        .foregroundStyle(.white)
                    Text(subtitle)
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.55))
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.35))
            }
            .padding(14)
            .glassSurface(radius: 16)
        }
        .buttonStyle(ScaleButtonStyle())
    }

    // MARK: - 资料库

    private var libraryPage: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(spacing: 16) {
                        libraryTile(title: "每日推荐", subtitle: "30 首", symbol: "calendar", seed: "daily",
                                    route: PlaylistRoute(key: "daily", title: "每日推荐", subtitle: "按你的口味挑选的 30 首"))
                        libraryTile(title: "我喜欢的音乐", subtitle: "红心", symbol: "heart.fill", seed: "liked",
                                    route: PlaylistRoute(key: "liked", title: "我喜欢的音乐", subtitle: "你的红心收藏"))
                    }

                    VStack(spacing: 0) {
                        rowCell(icon: "music.note.list", title: "播放列表", trailing: "2 个") {
                            route = PlaylistRoute(key: "daily", title: "每日推荐", subtitle: "按你的口味挑选的 30 首")
                        }
                        Divider().overlay(Color.white.opacity(0.10))
                        rowCell(icon: "magnifyingglass", title: "搜索全部", trailing: nil) {
                            tab = .search
                        }
                        Divider().overlay(Color.white.opacity(0.10))
                        rowCell(icon: "info.circle", title: "连接状态", trailing: service.status, action: nil)
                    }
                    .background(Color.black.opacity(0.24),
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.6)
                    )

                    Text("最近播放")
                        .font(.headline)
                        .foregroundStyle(.white)
                    libraryTile(title: st.song.isEmpty ? "未在播放" : st.song,
                                subtitle: st.artist.isEmpty ? "—" : st.artist,
                                symbol: "music.note",
                                seed: st.song.isEmpty ? "空" : st.song,
                                cover: st.cover,
                                route: nil)
                }
                .padding(.horizontal, 18)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
            .background {
                ScreenAppBackground(theme: theme, playing: st.playing)
            }
            .navigationTitle("资料库")
            .toolbar { settingsToolbar }
        }
    }

    private func rowCell(icon: String, title: String, trailing: String?, action: (() -> Void)?) -> some View {
        Button {
            action?()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.amAccent)
                    .frame(width: 22)
                Text(title)
                    .font(.subheadline)
                    .foregroundStyle(.white)
                Spacer(minLength: 0)
                if let trailing {
                    Text(trailing)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.45))
                        .lineLimit(1)
                }
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.28))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowHighlightStyle())
        .disabled(action == nil)
    }

    private func libraryTile(title: String, subtitle: String, symbol: String, seed: String,
                             cover: String = "", route: PlaylistRoute?) -> some View {
        Button {
            if let route {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                self.route = route
            }
        } label: {
            VStack(alignment: .leading, spacing: 7) {
                CoverImage(url: cover, seed: seed, size: 160, symbol: symbol)
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.45))
                    .lineLimit(1)
            }
            .frame(width: 160, alignment: .leading)
        }
        .buttonStyle(ScaleButtonStyle())
    }

    // MARK: - 搜索

    private var searchPage: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if service.searching {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text(service.searchMessage.isEmpty ? "搜索中…" : service.searchMessage)
                                .font(.footnote)
                                .foregroundStyle(.white.opacity(0.55))
                            Spacer()
                        }
                    } else if !service.searchMessage.isEmpty {
                        Text(service.searchMessage)
                            .font(.footnote)
                            .foregroundStyle(.white.opacity(0.5))
                    }

                    if !service.searchResults.isEmpty {
                        VStack(spacing: 0) {
                            ForEach(service.searchResults) { item in
                                Button {
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                    service.playSearchItem(item)
                                } label: {
                                    HStack(spacing: 12) {
                                        CoverImage(url: item.cover ?? "",
                                                   seed: item.title,
                                                   size: 46,
                                                   symbol: "music.note",
                                                   cornerRadius: 7)
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(item.title.isEmpty ? "未知歌曲" : item.title)
                                                .font(.subheadline.weight(.medium))
                                                .foregroundStyle(.white)
                                                .lineLimit(1)
                                            HStack(spacing: 6) {
                                                Text(item.artist)
                                                    .lineLimit(1)
                                                if let vip = item.vip, vip {
                                                    Text("VIP")
                                                        .font(.system(size: 9, weight: .bold))
                                                        .padding(.horizontal, 4)
                                                        .padding(.vertical, 1)
                                                        .background(Color.amAccent.opacity(0.8), in: Capsule())
                                                }
                                            }
                                            .font(.caption)
                                            .foregroundStyle(.white.opacity(0.45))
                                        }
                                        Spacer(minLength: 0)
                                        Image(systemName: "play.fill")
                                            .font(.caption)
                                            .foregroundStyle(.white.opacity(0.4))
                                    }
                                    .padding(.vertical, 9)
                                    .padding(.horizontal, 6)
                                }
                                .buttonStyle(RowHighlightStyle())
                        if item.i != (service.searchResults.last?.i ?? -1) {
                            Divider().overlay(Color.white.opacity(0.08)).padding(.leading, 56)
                        }
                    }
                }
                .background(Color.black.opacity(0.24),
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.6)
                )
            }
            }
            .padding(.horizontal, 18)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .background {
                ScreenAppBackground(theme: theme, playing: st.playing)
            }
        .navigationTitle("搜索")
        .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .always), prompt: "歌曲、歌手")
        .onSubmit(of: .search) { runSearch() }
        .toolbar { settingsToolbar }
    }
}

    private struct ScreenAppBackground: View {
        @ObservedObject var theme: Customization
        var playing: Bool

        var body: some View {
            background
                .transaction { $0.animation = nil }
        }

        @ViewBuilder
        private var background: some View {
            if #available(iOS 17.0, *) {
                // 跟随容器尺寸，避免搜索/资料库内容为空时壁纸被缩成一条。
                AppBackground(theme: theme, playing: playing)
                    .containerRelativeFrame([.horizontal, .vertical])
            } else {
                // iOS 16 兜底：使用主屏幕尺寸固定铺满。
                AppBackground(theme: theme, playing: playing)
                    .frame(width: UIScreen.main.bounds.width,
                           height: UIScreen.main.bounds.height)
                    .ignoresSafeArea()
            }
        }
    }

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
            .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
            .animation(.spring(response: 0.28, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

struct RowHighlightStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.white.opacity(configuration.isPressed ? 0.08 : 0.0))
            )
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var service: PlayerService
    @ObservedObject var theme: Customization
    @Environment(\.dismiss) private var dismiss

    @State private var addressField = ""
    @State private var baseField = ""
    @State private var tokenField = ""
    @StateObject private var githubAuth = GitHubAuthSession()
    @State private var authError = ""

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

                Section("GitHub 登录") {
                    if settings.session.isEmpty {
                        Button {
                            let b = baseField.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !b.isEmpty else { authError = "请先填写服务地址"; return }
                            authError = ""
                            githubAuth.signIn(base: b) { result in
                                Task { @MainActor in
                                    switch result {
                                    case .success(let token):
                                        settings.base = b
                                        settings.session = token
                                        settings.token = ""
                                        Task {
                                            await service.loadDevices()
                                            service.start()
                                            service.refreshMode()
                                        }
                                        dismiss()
                                    case .failure(let err):
                                        authError = err.localizedDescription
                                    }
                                }
                            }
                        } label: {
                            HStack(spacing: 8) {
                                if githubAuth.busy { ProgressView().controlSize(.small) }
                                Text(githubAuth.busy ? "等待 GitHub 授权…" : "使用 GitHub 登录")
                            }
                        }
                        if !authError.isEmpty || !githubAuth.error.isEmpty {
                            Text(authError.isEmpty ? githubAuth.error : authError)
                                .font(.footnote)
                                .foregroundStyle(.red)
                        }
                        Text("首次登录会自动注册；登录一次后自动续用，Watch 会跟随 iPhone 登录态。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        Label("已登录 GitHub", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                        Button("退出 GitHub 登录", role: .destructive) {
                            service.logout()
                            dismiss()
                        }
                    }
                }

                Section {
                    Button("保存并连接") {
                        settings.base = baseField.trimmingCharacters(in: .whitespacesAndNewlines)
                        let legacy = tokenField.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !legacy.isEmpty { settings.session = "" }
                        settings.token = legacy
                        service.start()
                        service.refreshMode()
                        dismiss()
                    }
                    Button("断开 / 停止后台媒体控制", role: .destructive) {
                        service.stop()
                    }
                }

                if !settings.session.isEmpty {
                    Section("我的设备") {
                        if service.devices.isEmpty {
                            Button("刷新设备列表") {
                                Task { await service.loadDevices() }
                            }
                        } else {
                            ForEach(service.devices) { device in
                                Button {
                                    service.selectDevice(device)
                                    dismiss()
                                } label: {
                                    HStack {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(device.name).foregroundStyle(.primary)
                                            Text(device.base_url).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                        }
                                        Spacer()
                                        if settings.base == device.base_url {
                                            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                Section("自定义壁纸") {
                    WallpaperPreview(theme: theme)
                    WallpaperPicker(theme: theme)
                }

                Section("更换 App 图标") {
                    AppIconPicker()
                }

                Section("版本 2.5 · 潇潇乐") {
                    Text("只需要电脑端运行 server.py（8000 端口），歌单、播放模式、进度条拖动都在这一路里。界面已按 iOS 26 官方 Liquid Glass 接口适配。")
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
                if !settings.session.isEmpty {
                    Task { await service.loadDevices() }
                }
            }
        }
    }
}
