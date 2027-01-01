import Foundation

/// 与 server.py 的 /api/state 返回体一一对应。
struct LyricLine: Decodable, Hashable {
    let time: Double
    let text: String

    init(from decoder: Decoder) throws {
        var container = try decoder.unkeyedContainer()
        let raw = (try? container.decode(Double.self)) ?? 0
        // 服务端网易云歌词时间戳是毫秒；统一换算成秒，歌词才能按播放时间滚动。
        time = raw > 1000 ? raw / 1000.0 : raw
        text = (try? container.decode(String.self)) ?? ""
    }
}

struct PlayerState: Decodable, Equatable {
    var song: String = ""
    var artist: String = ""
    var current: Double = 0
    var total: Double = 0
    var playing: Bool = false
    var connected: Bool = false
    var loading: Bool = false
    var volume: Double = 50
    var muted: Bool = false
    var liked: Bool = false
    var cover: String = ""
    var mode: String = ""
    var lyricsRev: Int = -1
    var lyrics: [LyricLine]?

    enum CodingKeys: String, CodingKey {
        case song, artist, current, total, playing, connected, loading, volume, muted, liked, cover, mode, lyrics
        case lyricsRev = "lyrics_rev"
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        song = (try? c.decode(String.self, forKey: .song)) ?? ""
        artist = (try? c.decode(String.self, forKey: .artist)) ?? ""
        current = (try? c.decode(Double.self, forKey: .current)) ?? 0
        total = (try? c.decode(Double.self, forKey: .total)) ?? 0
        playing = (try? c.decode(Bool.self, forKey: .playing)) ?? false
        connected = (try? c.decode(Bool.self, forKey: .connected)) ?? false
        loading = (try? c.decode(Bool.self, forKey: .loading)) ?? false
        volume = (try? c.decode(Double.self, forKey: .volume)) ?? 50
        muted = (try? c.decode(Bool.self, forKey: .muted)) ?? false
        liked = (try? c.decode(Bool.self, forKey: .liked)) ?? false
        cover = (try? c.decodeIfPresent(String.self, forKey: .cover)) ?? ""
        mode = (try? c.decodeIfPresent(String.self, forKey: .mode)) ?? ""
        lyricsRev = (try? c.decodeIfPresent(Int.self, forKey: .lyricsRev)) ?? -1
        lyrics = try? c.decodeIfPresent([LyricLine].self, forKey: .lyrics)
    }
}

/// 搜索结果条目，对应服务端 /api/search 的 items
struct SearchItem: Decodable, Identifiable, Equatable {
    let i: Int
    let id: String
    let title: String
    let artist: String
    let dur: String?
    let vip: Bool?
    let cover: String?

    var stableID: Int { i }
}

/// 歌单里的一首歌
struct TrackItem: Decodable, Identifiable, Equatable {
    let i: Int
    let title: String
    let artist: String
    let dur: String?
    let cover: String?

    var id: Int { i }
}

struct LikeState: Decodable {
    let ok: Bool
    let liked: Bool

    private enum CodingKeys: String, CodingKey { case ok, liked }
}

/// 播放模式：列表循环 / 单曲循环 / 随机播放 / 顺序播放
enum PlayMode: String, CaseIterable, Decodable {
    case list
    case single
    case shuffle
    case order

    var label: String {
        switch self {
        case .list: return "列表循环"
        case .single: return "单曲循环"
        case .shuffle: return "随机播放"
        case .order: return "顺序播放"
        }
    }

    var icon: String {
        switch self {
        case .list: return "repeat"
        case .single: return "repeat.1"
        case .shuffle: return "shuffle"
        case .order: return "arrow.right"
        }
    }

    var next: PlayMode {
        switch self {
        case .list: return .single
        case .single: return .shuffle
        case .shuffle: return .order
        case .order: return .list
        }
    }

    static func parse(_ raw: String?) -> PlayMode {
        guard let raw else { return .list }
        let lower = raw.lowercased()
        if lower.contains("single") || lower.contains("单曲") || lower.contains("one") { return .single }
        if lower.contains("shuffle") || lower.contains("random") || lower.contains("随机") { return .shuffle }
        if lower.contains("order") || lower.contains("sequence") || lower.contains("顺序") { return .order }
        if lower.contains("list") || lower.contains("loop") || lower.contains("repeat")
            || lower.contains("列表") || lower.contains("循环") { return .list }
        return .list
    }
}

struct RemoteDevice: Decodable, Identifiable, Equatable {
    let id: Int
    let name: String
    let base_url: String
    let token: String?
    let auth_mode: String?
}

struct DeviceListResponse: Decodable {
    let ok: Bool
    let devices: [RemoteDevice]?
    let error: String?
}

struct ModeState: Decodable {
    let ok: Bool
    let mode: String?
    let error: String?
}

final class RemoteClient {
    var base: String
    var token: String
    var session: String
    /// 增强服务（v12_bridge.py，默认同机 8001 端口），负责歌单曲目、播放模式、备用播放控制
    var bridge: String?

    init(base: String, token: String, session: String = "", bridge: String? = nil) {
        self.base = base
        self.token = token
        self.session = session
        self.bridge = bridge
    }

    // MARK: - 请求组装

    private func url(_ path: String, on overrideBase: String? = nil) -> URL? {
        let clean = (overrideBase ?? base).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        let joined = clean.hasSuffix("/") ? clean + String(path.dropFirst()) : clean + path
        return URL(string: joined)
    }

    private func request(path: String, method: String = "GET", body: [String: Any]? = nil,
                         on overrideBase: String? = nil, timeout: Double = 6) -> URLRequest? {
        guard let url = url(path, on: overrideBase) else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = timeout
        // 同时携带旧口令与 GitHub session：切到使用 legacy token 的 Windows 设备时仍可鉴权。
        if !token.isEmpty {
            req.setValue(token, forHTTPHeaderField: "X-Auth-Token")
        }
        if !session.isEmpty {
            req.setValue("Bearer \(session)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
            req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        }
        return req
    }

    private func data(for req: URLRequest) async throws -> Data {
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw RemoteError.badResponse((resp as? HTTPURLResponse)?.statusCode ?? -1)
        }
        return data
    }

    func fetchDevices() async throws -> [RemoteDevice] {
        guard let req = request(path: "/api/devices", timeout: 10) else { throw RemoteError.badURL }
        let data = try await data(for: req)
        let resp = try JSONDecoder().decode(DeviceListResponse.self, from: data)
        return resp.devices ?? []
    }

    func fetchState(rev: Int = -1) async throws -> PlayerState {
        guard let req = request(path: "/api/state?rev=\(rev)") else { throw RemoteError.badURL }
        let data = try await data(for: req)
        return try JSONDecoder().decode(PlayerState.self, from: data)
    }

    func send(_ path: String, body: [String: Any]? = nil) async throws {
        guard let req = request(path: path, method: "POST", body: body ?? [:]) else { throw RemoteError.badURL }
        _ = try await data(for: req)
    }

    /// 注销本站 session；即使网络失败，本地也会清掉 token。
    func logout() async {
        guard let req = request(path: "/auth/logout", method: "POST", body: [:], timeout: 5) else { return }
        _ = try? await data(for: req)
    }

    /// 优先走增强服务，失败则回落主服务
    private func sendPreferBridge(_ path: String, body: [String: Any]? = nil) async throws {
        if let bridge, !bridge.isEmpty,
           let req = request(path: path, method: "POST", body: body ?? [:], on: bridge, timeout: 15),
           (try? await data(for: req)) != nil {
            return
        }
        try await send(path, body: body)
    }

    // MARK: - 搜索 / 歌单 / 喜欢

    /// 在电脑端客户端里搜索，返回单曲列表
    func search(_ query: String) async throws -> [SearchItem] {
        let q = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        guard let req = request(path: "/api/search?q=\(q)", timeout: 20), !query.isEmpty else {
            throw RemoteError.badURL
        }
        let data = try await data(for: req)
        struct Wrapper: Decodable {
            let ok: Bool
            let items: [SearchItem]?
            let error: String?
        }
        let w = try JSONDecoder().decode(Wrapper.self, from: data)
        if !w.ok { throw RemoteError.badResponse(-2) }
        return w.items ?? []
    }

    /// 播放搜索结果里的第 index 条
    func playItem(_ index: Int) async throws {
        try await send("/api/play", body: ["i": index])
    }

    /// key: daily / liked / radar
    func playPlaylist(_ key: String) async throws {
        try await send("/api/playlist", body: ["key": key])
    }

    /// 切换当前歌曲的“喜欢”，返回切换后的状态
    func toggleLike() async throws -> Bool {
        guard let req = request(path: "/api/like", method: "POST", body: [:]) else { throw RemoteError.badURL }
        let data = try await data(for: req)
        return (try? JSONDecoder().decode(LikeState.self, from: data))?.liked ?? false
    }

    // MARK: - v1.2 新增：歌单曲目 / 点单首播放 / 播放模式

    /// 读取歌单曲目列表（full=1 让电脑端把懒加载的行滚完，返回完整歌单）
    func fetchTracks(key: String) async throws -> [TrackItem] {
        let k = key.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? key
        if let bridge, !bridge.isEmpty,
           let req = request(path: "/api/playlist/tracks?key=\(k)&full=1", on: bridge, timeout: 55),
           let data = try? await data(for: req) {
            return try decodeTracks(data)
        }
        guard let req = request(path: "/api/playlist/tracks?key=\(k)&full=1", timeout: 55) else {
            throw RemoteError.badURL
        }
        return try decodeTracks(try await data(for: req))
    }

    private func decodeTracks(_ data: Data) throws -> [TrackItem] {
        struct Wrapper: Decodable {
            let ok: Bool
            let items: [TrackItem]?
            let error: String?
        }
        let w = try JSONDecoder().decode(Wrapper.self, from: data)
        if !w.ok { throw RemoteError.badResponse(-2) }
        return w.items ?? []
    }

    /// 播放歌单里第 index 首（单独点播）；带上歌名/歌手，列表是虚拟滚动时也能点中
    func playTrack(key: String, index: Int, title: String = "", artist: String = "") async throws {
        try await sendPreferBridge("/api/play", body: ["key": key, "i": index, "title": title, "artist": artist])
    }

    /// 读取当前播放模式。服务端已把模式缓存在状态里，不再走 bridge/额外 CDP 会话。
    func fetchMode() async throws -> PlayMode {
        guard let req = request(path: "/api/mode", timeout: 10) else { throw RemoteError.badURL }
        let data = try await data(for: req)
        let w = try JSONDecoder().decode(ModeState.self, from: data)
        guard w.ok, let raw = w.mode, !raw.isEmpty else {
            throw RemoteError.badResponse(-2)
        }
        return PlayMode.parse(raw)
    }

    /// 设置播放模式；服务端返回实际生效模式，不再二次 GET。
    @discardableResult
    func setMode(_ mode: PlayMode) async throws -> PlayMode {
        guard let req = request(path: "/api/mode", method: "POST",
                                body: ["mode": mode.rawValue], timeout: 20) else {
            throw RemoteError.badURL
        }
        let data = try await data(for: req)
        let w = try JSONDecoder().decode(ModeState.self, from: data)
        guard w.ok, let raw = w.mode, !raw.isEmpty else {
            throw RemoteError.badResponse(-2)
        }
        return PlayMode.parse(raw)
    }

    /// 把自定义图标送到电脑端保存（下次打包编进 App）
    func uploadIcon(pngBase64: String) async throws {
        try await send("/api/icon", body: ["png_b64": pngBase64])
    }

    /// 备用播放/暂停：直接点客户端播放条上的按钮，不受搜索框焦点影响
    func forcePlayPause() async throws {
        guard let bridge, !bridge.isEmpty,
              let req = request(path: "/api/playpause", method: "POST", body: [:], on: bridge, timeout: 10) else {
            throw RemoteError.badURL
        }
        _ = try await data(for: req)
    }
}
