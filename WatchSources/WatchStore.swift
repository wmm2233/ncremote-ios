import Foundation
import Combine
import WatchConnectivity

struct WatchLyric: Identifiable, Equatable {
    let id = UUID()
    let time: Double
    let text: String
}

struct WatchTrack: Identifiable, Equatable {
    let id: String
    let i: Int
    let title: String
    let artist: String
    let dur: String
    let cover: String
}

struct WatchState: Equatable {
    var song = ""
    var artist = ""
    var cover = ""
    var playing = false
    var current = 0.0
    var total = 0.0
    var mode = "list"
    var liked = false
    var volume = 50.0
    var lyrics: [WatchLyric] = []
    var lyricsRev = -1
    var connected = false

    var modeLabel: String {
        switch mode {
        case "single": return "单曲循环"
        case "shuffle": return "随机播放"
        case "order": return "顺序播放"
        default: return "列表循环"
        }
    }
    var modeIcon: String {
        switch mode {
        case "single": return "repeat.1"
        case "shuffle": return "shuffle"
        case "order": return "arrow.right"
        default: return "repeat"
        }
    }
}

@MainActor
final class WatchStore: NSObject, ObservableObject, WCSessionDelegate {
    @Published var base = ""
    @Published var token = ""
    @Published var session = ""
    @Published var state = WatchState()
    @Published var queue: [WatchTrack] = []
    @Published var queueKey = "liked"
    @Published var searchQuery = ""
    @Published var searchResults: [WatchTrack] = []
    @Published var searching = false
    @Published var loading = false
    @Published var message: String?

    private var pollTask: Task<Void, Never>?
    private var searchTask: Task<Void, Never>?
    private var stateAt = Date()
    private let defaults = UserDefaults.standard

    override init() {
        base = defaults.string(forKey: "ncr.base") ?? ""
        token = defaults.string(forKey: "ncr.token") ?? ""
        session = defaults.string(forKey: "ncr.session") ?? ""
        super.init()
        activateSession()
        startPolling()
        requestSettings()
    }

    func activateSession() {
        guard WCSession.isSupported() else { return }
        let s = WCSession.default
        s.delegate = self
        s.activate()
    }

    var hasLogin: Bool { !session.isEmpty || !token.isEmpty }

    func applySettings(base: String, token: String, session: String = "") {
        let b = base.trimmingCharacters(in: .whitespacesAndNewlines)
        let t = token.trimmingCharacters(in: .whitespacesAndNewlines)
        let s = session.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !b.isEmpty else { return }
        let changed = b != self.base || t != self.token || s != self.session
        self.base = b
        self.token = t
        self.session = s
        defaults.set(b, forKey: "ncr.base")
        defaults.set(t, forKey: "ncr.token")
        defaults.set(s, forKey: "ncr.session")
        if !hasLogin { message = "请在 iPhone 上登录" }
        if changed {
            state = WatchState()
            queue = []
            if hasLogin {
                startPolling()
                refreshNow()
            }
        }
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        Task { @MainActor in
            if activationState == .activated { self.requestSettings() }
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        Task { @MainActor in
            if let b = applicationContext["base"] as? String {
                let t = applicationContext["token"] as? String ?? ""
                let se = applicationContext["session"] as? String ?? ""
                self.applySettings(base: b, token: t, session: se)
            }
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        Task { @MainActor in
            if let b = message["base"] as? String {
                let t = message["token"] as? String ?? ""
                let se = message["session"] as? String ?? ""
                self.applySettings(base: b, token: t, session: se)
            }
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        Task { @MainActor in
            if message["request"] as? String == "settings" {
                replyHandler(["base": self.base, "token": self.token, "session": self.session])
            }
        }
    }

    func requestSettings() {
        guard WCSession.isSupported() else { return }
        let s = WCSession.default
        guard s.activationState == .activated, s.isReachable else { return }
        s.sendMessage(["request": "settings"], replyHandler: { [weak self] reply in
            let b = reply["base"] as? String ?? ""
            let t = reply["token"] as? String ?? ""
            let se = reply["session"] as? String ?? ""
            Task { @MainActor in self?.applySettings(base: b, token: t, session: se) }
        }, errorHandler: { _ in })
    }

    // MARK: - Networking

    private func makeURL(_ path: String, query: [URLQueryItem] = []) -> URL? {
        guard !base.isEmpty else { return nil }
        var s = base.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasSuffix("/") { s.removeLast() }
        guard var comps = URLComponents(string: s + path) else { return nil }
        var q = query
        if session.isEmpty, !token.isEmpty { q.append(URLQueryItem(name: "t", value: token)) }
        if !q.isEmpty { comps.queryItems = q }
        return comps.url
    }

    private func fetch(_ path: String, query: [URLQueryItem] = [], timeout: TimeInterval = 8) async throws -> Any {
        guard let url = makeURL(path, query: query) else { throw NSError(domain: "watch", code: 1, userInfo: [NSLocalizedDescriptionKey: "未同步 iPhone 地址"]) }
        guard hasLogin else {
            throw NSError(domain: "watch", code: 401, userInfo: [NSLocalizedDescriptionKey: "请在 iPhone 上登录"])
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = timeout
        let credential = session.isEmpty ? token : session
        req.setValue(credential, forHTTPHeaderField: "X-Auth-Token")
        if !session.isEmpty { req.setValue("Bearer \(session)", forHTTPHeaderField: "Authorization") }
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            throw NSError(domain: "watch", code: code, userInfo: [NSLocalizedDescriptionKey: "电脑端返回 \(code)"])
        }
        return try JSONSerialization.jsonObject(with: data)
    }

    private func post(_ path: String, body: [String: Any] = [:], timeout: TimeInterval = 10) async {
        guard let url = makeURL(path) else { message = "未同步 iPhone 地址"; return }
        guard hasLogin else { message = "请在 iPhone 上登录"; return }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        let credential = session.isEmpty ? token : session
        req.setValue(credential, forHTTPHeaderField: "X-Auth-Token")
        if !session.isEmpty { req.setValue("Bearer \(session)", forHTTPHeaderField: "Authorization") }
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        req.timeoutInterval = timeout
        do {
            let (_, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                message = "电脑端返回 \(code)"
                return
            }
            message = nil
        } catch {
            message = error.localizedDescription
        }
    }

    private func parseState(_ obj: Any) -> WatchState {
        guard let d = obj as? [String: Any] else { return WatchState() }
        var s = WatchState()
        s.song = d["song"] as? String ?? ""
        s.artist = d["artist"] as? String ?? ""
        s.cover = d["cover"] as? String ?? ""
        s.playing = d["playing"] as? Bool ?? false
        s.current = (d["current"] as? NSNumber)?.doubleValue ?? 0
        s.total = (d["total"] as? NSNumber)?.doubleValue ?? 0
        s.mode = d["mode"] as? String ?? "list"
        s.liked = d["liked"] as? Bool ?? false
        s.volume = (d["volume"] as? NSNumber)?.doubleValue ?? 50
        s.connected = true
        s.lyricsRev = d["lyrics_rev"] as? Int ?? -1
        if let arr = d["lyrics"] as? [[Any]] {
            s.lyrics = arr.compactMap { row in
                guard row.count >= 2 else { return nil }
                let ms = (row[0] as? NSNumber)?.doubleValue ?? 0
                return WatchLyric(time: ms > 1000 ? ms / 1000 : ms, text: row[1] as? String ?? "")
            }
        }
        return s
    }

    func refreshNow() {
        Task { await refresh() }
    }

    func refresh() async {
        do {
            let obj = try await fetch("/api/state", query: [URLQueryItem(name: "rev", value: String(state.lyricsRev))])
            let parsed = parseState(obj)
            state = parsed
            stateAt = Date()
            message = nil
        } catch {
            state.connected = false
            message = error.localizedDescription
        }
    }

    func startPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                let interval: UInt64 = (self?.base.contains("loca.lt") ?? false) ? 1_000_000_000 : 600_000_000
                try? await Task.sleep(nanoseconds: interval)
            }
        }
    }

    var position: Double {
        let elapsed = state.playing ? Date().timeIntervalSince(stateAt) : 0
        return min(max(0, state.current + elapsed), max(0, state.total))
    }

    // MARK: - Commands

    func togglePlay() {
        let wasPlaying = state.playing
        state.playing.toggle()
        Task {
            await post("/api/playpause")
            if self.state.playing != wasPlaying { await self.refresh() }
        }
    }

    func next() { Task { await post("/api/next"); await refresh() } }
    func previous() { Task { await post("/api/prev"); await refresh() } }

    private var volumeTask: Task<Void, Never>?

    func setVolume(_ value: Int) {
        let clamped = min(max(0, value), 100)
        state.volume = Double(clamped)
        volumeTask?.cancel()
        volumeTask = Task {
            try? await Task.sleep(nanoseconds: 80_000_000)
            guard !Task.isCancelled else { return }
            await post("/api/volume", body: ["vol": Double(clamped)])
        }
    }

    func toggleLike() {
        state.liked.toggle()
        Task { await post("/api/like"); await refresh() }
    }

    func seek(_ sec: Double) {
        let clamped = min(max(0, sec), max(0, state.total))
        state.current = clamped
        stateAt = Date()
        Task { await post("/api/seek", body: ["sec": clamped]) }
    }

    func setMode(_ mode: String) {
        state.mode = mode
        Task { await post("/api/mode", body: ["mode": mode]); await refresh() }
    }

    func playTrack(key: String, title: String, artist: String, index: Int) {
        Task {
            await post("/api/play", body: ["key": key, "i": index, "title": title, "artist": artist])
            await refresh()
        }
    }

    func playPlaylist(key: String) {
        Task {
            await post("/api/playlist", body: ["key": key])
            await refresh()
        }
    }

    func loadQueue(key: String = "liked") async {
        queueKey = key
        loading = true
        defer { loading = false }
        do {
            let obj = try await fetch("/api/playlist/tracks", query: [URLQueryItem(name: "key", value: key), URLQueryItem(name: "full", value: "1")], timeout: 20)
            guard let d = obj as? [String: Any], let arr = d["items"] as? [[String: Any]] else { queue = []; return }
            queue = arr.enumerated().map { idx, x in
                WatchTrack(id: "\(key)-\(idx)", i: x["i"] as? Int ?? idx,
                           title: x["title"] as? String ?? "", artist: x["artist"] as? String ?? "",
                           dur: x["dur"] as? String ?? "", cover: x["cover"] as? String ?? "")
            }
        } catch {
            queue = []
            message = error.localizedDescription
        }
    }

    func scheduleSearch(_ q: String) {
        searchTask?.cancel()
        let term = q.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { searchResults = []; searching = false; return }
        searchTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            await self?.search(term)
        }
    }

    func search(_ q: String? = nil) async {
        let term = (q ?? searchQuery).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { searchResults = []; return }
        searching = true
        defer { searching = false }
        do {
            let obj = try await fetch("/api/search", query: [URLQueryItem(name: "q", value: term)], timeout: 15)
            guard let d = obj as? [String: Any], let arr = d["items"] as? [[String: Any]] else { searchResults = []; return }
            searchResults = arr.enumerated().map { idx, x in
                WatchTrack(id: "search-\(idx)", i: x["i"] as? Int ?? idx,
                           title: x["title"] as? String ?? "", artist: x["artist"] as? String ?? "",
                           dur: x["dur"] as? String ?? "", cover: x["cover"] as? String ?? "")
            }
        } catch {
            searchResults = []
            message = error.localizedDescription
        }
    }
}

func watchHighRes(_ url: String) -> URL? {
    guard !url.isEmpty else { return nil }
    var s = url
    if let r = s.range(of: #"thumbnail=\d+y\d+"#, options: .regularExpression) {
        s.replaceSubrange(r, with: "thumbnail=320y320")
    }
    return URL(string: s)
}
