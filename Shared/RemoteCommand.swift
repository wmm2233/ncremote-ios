import Foundation

enum RemoteError: Error, LocalizedError {
    case badURL
    case badResponse(Int)

    var errorDescription: String? {
        switch self {
        case .badURL: return "服务地址无效"
        case .badResponse(let code): return "电脑端返回 \(code)"
        }
    }
}

/// 与电脑端 server.py 的 /api/* 接口通信（口令走 X-Auth-Token 头）。
enum RemoteCommand {
    static func post(path: String, body: [String: Any] = [:], base: String, token: String) async throws {
        let clean = base.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: clean.hasSuffix("/") ? clean + String(path.dropFirst()) : clean + path) else {
            throw RemoteError.badURL
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 8
        req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        req.setValue(token, forHTTPHeaderField: "X-Auth-Token")
        if !body.isEmpty {
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        } else {
            req.httpBody = Data("{}".utf8)
        }
        let (_, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw RemoteError.badResponse((resp as? HTTPURLResponse)?.statusCode ?? -1)
        }
    }
}
