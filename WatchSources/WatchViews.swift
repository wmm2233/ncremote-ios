import SwiftUI

struct WatchRootView: View {
    @EnvironmentObject var store: WatchStore

    var body: some View {
        NavigationView {
            if store.hasLogin {
                menuList
                    .navigationTitle("潇潇乐")
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "person.crop.circle.badge.exclamationmark")
                        .font(.system(size: 28))
                        .foregroundStyle(.secondary)
                    Text("请在 iPhone 上登录")
                        .font(.system(size: 14, weight: .semibold))
                        .multilineTextAlignment(.center)
                    Text("打开潇潇乐，在设置里使用 GitHub 登录")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.horizontal, 8)
                .navigationTitle("潇潇乐")
            }
        }
        .navigationViewStyle(.stack)
    }

    private var menuList: some View {
        List {
            HStack(spacing: 6) {
                NavigationLink { WatchSearchView() } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "magnifyingglass")
                        Text("歌曲、歌手")
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .font(.system(size: 12, weight: .semibold))
                }
                NavigationLink { WatchSearchView(openKeyboard: true) } label: {
                    Image(systemName: "keyboard")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(.ultraThinMaterial))
                        .overlay(Circle().stroke(.white.opacity(0.18), lineWidth: 0.5))
                }
                .buttonStyle(.plain)
            }
            NavigationLink { WatchPlayerView() } label: {
                Label("主页", systemImage: "house.fill")
            }
            NavigationLink { WatchRadioView() } label: {
                Label("广播", systemImage: "dot.radiowaves.left.and.right")
            }
            NavigationLink { WatchLibraryView() } label: {
                Label("资料库", systemImage: "music.note.list")
            }
        }
    }
}

struct WatchSearchView: View {
    @EnvironmentObject var store: WatchStore
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var showKeyboard = false
    let openKeyboard: Bool

    init(openKeyboard: Bool = false) {
        self.openKeyboard = openKeyboard
    }

    var body: some View {
        Group {
            if showKeyboard {
                WatchKeyboardView(text: $query,
                                  onSubmit: { showKeyboard = false; runSearch() },
                                  onCancel: {
                                      if openKeyboard { dismiss() } else { showKeyboard = false }
                                  })
            } else {
                List {
                    HStack(spacing: 6) {
                        TextField("歌曲、歌手", text: $query)
                            .font(.system(size: 12))
                            .onSubmit { runSearch() }
                        Button { showKeyboard = true } label: {
                            Image(systemName: "keyboard")
                                .font(.system(size: 13, weight: .semibold))
                                .frame(width: 32, height: 32)
                                .background(Circle().fill(.ultraThinMaterial))
                        }
                        .buttonStyle(.plain)
                    }
                    if store.searching {
                        HStack(spacing: 5) { ProgressView(); Text("搜索中…").font(.caption) }
                    } else if !store.searchResults.isEmpty {
                        ForEach(store.searchResults) { t in
                            Button {
                                store.playTrack(key: "search", title: t.title, artist: t.artist, index: t.i)
                            } label: {
                                WatchTrackRow(track: t)
                            }
                            .buttonStyle(.plain)
                        }
                    } else if !query.trimmingCharacters(in: .whitespaces).isEmpty {
                        Text("输入歌名或歌手后点搜索").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("搜索")
        .onAppear {
            if openKeyboard { showKeyboard = true }
            if store.searchQuery != query {
                query = store.searchQuery
            }
        }
    }

    private func runSearch() {
        store.searchQuery = query
        Task { await store.search(query) }
    }
}

struct WatchKeyboardView: View {
    @Binding var text: String
    var onSubmit: () -> Void
    var onCancel: () -> Void
    @State private var composing = ""
    @State private var candidates: [String] = []
    private let keys = ["A","B","C","D","E","F","G","H","I","J","K","L","M","N","O","P","Q","R","S","T","U","V","W","X","Y","Z","⌫","空格","清空"]
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 2), count: 5)

    var body: some View {
        ScrollView {
            VStack(spacing: 1) {
                Text((text + composing).isEmpty ? "输入歌名或歌手（拼音）" : text + composing)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle((text + composing).isEmpty ? .secondary : .primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .lineLimit(1)
                    .padding(.horizontal, 3)
                if !composing.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 3) {
                            ForEach(candidates.prefix(8), id: \.self) { c in
                                Button {
                                    commit(c)
                                } label: {
                                    Text(c)
                                        .font(.system(size: 11, weight: .semibold))
                                        .padding(.horizontal, 5)
                                }
                                .buttonStyle(.bordered)
                                .tint(.pink)
                            }
                        }
                    }
                    .frame(height: 21)
                }
                LazyVGrid(columns: columns, spacing: 1) {
                    ForEach(keys, id: \.self) { key in
                        Button {
                            tap(key)
                        } label: {
                            Text(key)
                                .font(.system(size: key.count > 1 ? 8 : 10, weight: .semibold))
                                .foregroundStyle(key == "空格" || key == "清空" ? Color.white : Color.pink)
                                .frame(maxWidth: .infinity, minHeight: 16)
                                .background(RoundedRectangle(cornerRadius: 6).fill(key == "空格" || key == "清空" ? Color.gray.opacity(0.35) : Color.pink.opacity(0.22)))
                        }
                        .buttonStyle(.plain)
                    }
                }
                HStack(spacing: 5) {
                    Button { onCancel() } label: {
                        Text("取消")
                            .font(.system(size: 10, weight: .semibold))
                            .frame(maxWidth: .infinity, minHeight: 20)
                            .background(RoundedRectangle(cornerRadius: 7).fill(Color.gray.opacity(0.35)))
                    }
                    .buttonStyle(.plain)
                    Button { finalizeComposing(); onSubmit() } label: {
                        Text("搜索")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity, minHeight: 20)
                            .background(RoundedRectangle(cornerRadius: 7).fill(Color.pink))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 2)
        }
        .navigationTitle("键盘")

    }

    private func tap(_ key: String) {
        switch key {
        case "⌫":
            if !composing.isEmpty { composing.removeLast() }
            else if !text.isEmpty { text.removeLast() }
            candidates = PinyinCandidates.suggestions(for: composing)
        case "空格":
            if composing.isEmpty { text += " " }
            else if let first = candidates.first { commit(first) }
            else { text += composing; composing = ""; candidates = [] }
        case "清空":
            text = ""; composing = ""; candidates = []
        default:
            if composing.count < 24 { composing += key.lowercased() }
            candidates = PinyinCandidates.suggestions(for: composing)
        }
    }

    private func commit(_ value: String) {
        if text.count + value.count <= 40 { text += value }
        composing = ""; candidates = []
    }

    private func finalizeComposing() {
        if composing.isEmpty { return }
        if let first = candidates.first { commit(first) }
        else { commit(composing) }
    }
}

struct WatchTrackRow: View {
    let track: WatchTrack

    var body: some View {
        HStack(spacing: 8) {
            WatchCover(url: track.cover, size: 38)
            VStack(alignment: .leading, spacing: 1) {
                Text(track.title.isEmpty ? "未知歌曲" : track.title)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                Text(track.artist)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
    }
}

@MainActor
final class WatchImageLoader: ObservableObject {
    @Published var image: UIImage?
    private static let cache = NSCache<NSString, UIImage>()
    private var current: String?

    func load(_ urlString: String) async {
        guard let url = watchHighRes(urlString) else {
            image = nil
            current = nil
            return
        }
        if current == urlString, image != nil { return }
        current = urlString
        let key = url.absoluteString as NSString
        if let cached = Self.cache.object(forKey: key) {
            image = cached
            return
        }
        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            guard !Task.isCancelled,
                  (response as? HTTPURLResponse)?.statusCode ?? 200 < 400,
                  let img = UIImage(data: data) else { return }
            Self.cache.setObject(img, forKey: key)
            image = img
        } catch {
            // Keep previous artwork; placeholder is shown until a retry succeeds.
        }
    }
}

struct WatchCover: View {
    let url: String
    let size: CGFloat
    @StateObject private var loader = WatchImageLoader()

    var body: some View {
        Group {
            if let img = loader.image {
                Image(uiImage: img).resizable().scaledToFill()
            } else {
                coverPlaceholder
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.18, style: .continuous))
        .task(id: url) {
            await loader.load(url)
        }
    }

    private var coverPlaceholder: some View {
        ZStack {
            LinearGradient(colors: [Color.pink.opacity(0.7), Color.orange.opacity(0.5), Color.purple.opacity(0.7)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Image(systemName: "music.note")
                .font(.system(size: size * 0.36, weight: .semibold))
                .foregroundStyle(.white.opacity(0.9))
        }
    }
}

struct WatchPlayerView: View {
    @EnvironmentObject var store: WatchStore
    @Environment(\.dismiss) private var dismiss
    @State private var crownVolume: Double = 50
    @State private var crownReady = false

    var body: some View {
        VStack(spacing: 5) {
                WatchCover(url: store.state.cover, size: 62)
                    .shadow(color: .black.opacity(0.3), radius: 10, y: 5)
                Text(store.state.song.isEmpty ? "未在播放" : store.state.song)
                    .font(.system(size: 12, weight: .bold))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                Text(store.state.artist.isEmpty ? (store.state.connected ? "潇潇乐" : "等待 iPhone 同步地址") : store.state.artist)
                    .font(.system(size: 9))
                    .foregroundStyle(.pink)
                    .lineLimit(1)
                HStack(spacing: 12) {
                    Button { store.previous() } label: { Image(systemName: "backward.fill") }
                        .buttonStyle(.bordered)
                    Button { store.togglePlay() } label: {
                        Image(systemName: store.state.playing ? "pause.fill" : "play.fill")
                            .font(.system(size: 16, weight: .bold))
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.pink)
                    Button { store.next() } label: { Image(systemName: "forward.fill") }
                        .buttonStyle(.bordered)
                }
                .padding(.top, 2)
                HStack(spacing: 4) {
                    Image(systemName: "speaker.wave.2.fill")
                        .font(.system(size: 9))
                    Text("音量 \(Int(crownVolume))")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 1)
            }
            .padding(.horizontal, 4)
            .padding(.bottom, 3)
        .onAppear {
            crownVolume = store.state.volume
            crownReady = true
        }
        .onChange(of: crownVolume) { _, value in
            guard crownReady else { return }
            store.setVolume(Int(value.rounded()))
        }
        .digitalCrownRotation($crownVolume, from: 0, through: 100, by: 1,
                              sensitivity: .medium, isContinuous: false,
                              isHapticFeedbackEnabled: true)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button { dismiss() } label: { Image(systemName: "xmark") }
            }
        }
        .overlay(alignment: .topTrailing) {
            NavigationLink { WatchQueueView() } label: {
                Image(systemName: store.state.modeIcon)
                    .font(.system(size: 14, weight: .semibold))
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(.ultraThinMaterial))
                    .overlay(Circle().stroke(.white.opacity(0.18), lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .padding(.top, -20)
            .padding(.trailing, 0)
        }
    }

    private func fmt(_ sec: Double) -> String {
        let s = Int(max(0, sec))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

struct WatchRadioView: View {
    @EnvironmentObject var store: WatchStore

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                Image(systemName: "dot.radiowaves.left.and.right")
                    .font(.system(size: 34))
                    .foregroundStyle(.pink)
                Text(store.state.connected ? "已连接电脑端" : "未连接电脑端")
                    .font(.headline)
                if !store.state.song.isEmpty {
                    Text(store.state.song).font(.caption).lineLimit(1)
                    Text(store.state.artist).font(.caption2).foregroundStyle(.secondary)
                }
                NavigationLink("打开播放页") { WatchPlayerView() }
                    .buttonStyle(.bordered)
            }
            .frame(maxWidth: .infinity)
            .padding()
        }
        .navigationTitle("广播")
    }
}

struct WatchLibraryView: View {
    var body: some View {
        List {
            NavigationLink { WatchPlaylistView(key: "daily", title: "每日推荐") } label: {
                Label("每日推荐", systemImage: "calendar")
            }
            NavigationLink { WatchPlaylistView(key: "liked", title: "我喜欢的音乐") } label: {
                Label("我喜欢的音乐", systemImage: "heart.fill")
            }
        }
        .navigationTitle("资料库")
    }
}

struct WatchPlaylistView: View {
    @EnvironmentObject var store: WatchStore
    let key: String
    let title: String
    @State private var items: [WatchTrack] = []
    @State private var loading = true

    var body: some View {
        List {
            Section {
                Button {
                    store.playPlaylist(key: key)
                } label: {
                    Label("播放整张歌单", systemImage: "play.fill")
                }
            }
            if loading {
                HStack { ProgressView(); Text("正在读取歌单…").font(.caption) }
            } else if items.isEmpty {
                Text("歌单为空").font(.caption).foregroundStyle(.secondary)
            } else {
                ForEach(items) { t in
                    Button {
                        store.playTrack(key: key, title: t.title, artist: t.artist, index: t.i)
                    } label: {
                        WatchTrackRow(track: t)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .navigationTitle(title)
        .task {
            loading = true
            await store.loadQueue(key: key)
            items = store.queue
            loading = false
        }
    }
}

struct WatchQueueView: View {
    @EnvironmentObject var store: WatchStore
    private let modes: [(String, String)] = [
        ("shuffle", "随机"), ("order", "顺序"), ("list", "列表"), ("single", "单曲")
    ]

    var body: some View {
        List {
            Section("播放顺序") {
                HStack(spacing: 6) {
                    ForEach(modes, id: \.0) { m in
                        Button {
                            store.setMode(m.0)
                        } label: {
                            VStack(spacing: 2) {
                                Image(systemName: icon(m.0)).font(.system(size: 13))
                                Text(m.1).font(.system(size: 8))
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .tint(store.state.mode == m.0 ? .pink : .gray)
                    }
                }
            }
            Section("继续播放") {
                if store.queue.isEmpty {
                    Text("暂无队列，播放一首歌后显示").font(.caption).foregroundStyle(.secondary)
                } else {
                    ForEach(store.queue) { t in
                        Button {
                            store.playTrack(key: store.queueKey, title: t.title, artist: t.artist, index: t.i)
                        } label: {
                            WatchTrackRow(track: t)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .navigationTitle("队列")
        .task { await store.loadQueue(key: store.queueKey) }
    }

    private func icon(_ mode: String) -> String {
        switch mode {
        case "single": return "repeat.1"
        case "shuffle": return "shuffle"
        case "order": return "arrow.right"
        default: return "repeat"
        }
    }
}
