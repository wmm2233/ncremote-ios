import Foundation

/// 与 server.py 的 /api/state 返回体一一对应。
struct LyricLine: Decodable, Hashable {
    let time: Double
    let text: String

    init(from decoder: Decoder) throws {
        var container = try decoder.unkeyedContainer()
        time = (try? container.decode(Double.self)) ?? 0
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
    var lyrics: [LyricLine]?

    enum CodingKeys: String, CodingKey {
        case song, artist, current, total, playing, connected, loading, volume, muted, lyrics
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
        lyrics = try? c.decodeIfPresent([LyricLine].self, forKey: .lyrics)
    }
}

final class RemoteClient {
    var base: String
    var token: String

    init(base: String, token: String) {
        self.base = base
        self.token = token
    }

    private func url(_ path: String) -> URL? {
        let clean = base.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        let joined = clean.hasSuffix("/") ? clean + String(path.dropFirst()) : clean + path
        return URL(string: joined)
    }

    private func request(path: String, method: String = "GET", body: [String: Any]? = nil) -> URLRequest? {
        guard let url = url(path) else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = 6
        req.setValue(token, forHTTPHeaderField: "X-Auth-Token")
        if let body {
            req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
            req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        }
        return req
    }

    func fetchState() async throws -> PlayerState {
        guard let req = request(path: "/api/state") else { throw RemoteError.badURL }
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw RemoteError.badResponse(-1) }
        guard http.statusCode == 200 else { throw RemoteError.badResponse(http.statusCode) }
        return try JSONDecoder().decode(PlayerState.self, from: data)
    }

    func send(_ path: String, body: [String: Any]? = nil) async throws {
        guard let req = request(path: path, method: "POST", body: body ?? [:]) else { throw RemoteError.badURL }
        let (_, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw RemoteError.badResponse((resp as? HTTPURLResponse)?.statusCode ?? -1)
        }
    }
}
