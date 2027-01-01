import AuthenticationServices
import UIKit

/// iOS 端 GitHub 登录。
/// 先通过服务端 /auth/github?format=json 创建 Device Flow，再在 ASWebAuthenticationSession
/// 中展示验证码页面；App 自己轮询服务端，授权完成后主动关闭网页并完成登录，不依赖网页回调。
@MainActor
final class GitHubAuthSession: NSObject, ObservableObject, ASWebAuthenticationPresentationContextProviding {
    @Published var busy = false
    @Published var error = ""
    @Published var userCode = ""
    private var webFlow: ASWebAuthenticationSession?
    private var pollTask: Task<Void, Never>?
    private var completed = false

    func signIn(base: String, completion: @escaping (Result<String, Error>) -> Void) {
        let clean = base.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var comps = URLComponents(string: clean), let scheme = comps.scheme,
              ["http", "https"].contains(scheme) else {
            error = "请先填写有效的服务器地址"
            return
        }
        busy = true
        error = ""
        userCode = ""
        completed = false
        // 1. 向服务端创建一个 Device Flow（JSON）
        var startComps = comps
        startComps.path = "/auth/github"
        startComps.queryItems = [
            URLQueryItem(name: "format", value: "json"),
            URLQueryItem(name: "redirect_uri", value: "ncremote://auth/callback")
        ]
        guard let startURL = startComps.url else {
            busy = false
            error = "无法生成 GitHub 登录地址"
            return
        }
        let startTask = Task { @MainActor in
            do {
                let (data, _) = try await URLSession.shared.data(from: startURL)
                guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let deviceFlow = obj["device_flow"] as? Bool, deviceFlow,
                      let flowId = obj["flow"] as? String, !flowId.isEmpty else {
                    throw NSError(domain: "GitHubAuth", code: 1,
                                  userInfo: [NSLocalizedDescriptionKey: "服务端未开启 GitHub Device Flow"])
                }
                self.userCode = (obj["user_code"] as? String) ?? ""
                let interval = max(5, (obj["interval"] as? Int) ?? 5)
                var pageComps = comps
                pageComps.path = "/auth/github/device/page"
                pageComps.queryItems = [URLQueryItem(name: "flow", value: flowId)]
                guard let pageURL = pageComps.url else { throw NSError(domain: "GitHubAuth", code: 2) }
                self.openWebAndPoll(pageURL: pageURL, flowId: flowId, interval: interval,
                                    completion: completion)
            } catch {
                self.busy = false
                self.error = "GitHub 登录启动失败: \(error.localizedDescription)"
            }
        }
        _ = startTask
    }

    private func openWebAndPoll(pageURL: URL, flowId: String, interval: Int,
                                completion: @escaping (Result<String, Error>) -> Void) {
        let session = ASWebAuthenticationSession(url: pageURL, callbackURLScheme: "ncremote") { [weak self] callbackURL, err in
            Task { @MainActor in
                guard let self else { return }
                if let token = Self.token(from: callbackURL) {
                    self.finish(token: token, completion: completion)
                    return
                }
                if let err {
                    if (err as NSError).code == ASWebAuthenticationSessionError.canceledLogin.rawValue {
                        if !self.completed { self.stopWaiting() }
                        return
                    }
                    if !self.completed { self.fail("GitHub 登录失败: \(err.localizedDescription)") }
                } else if !self.completed {
                    self.fail("GitHub 登录未返回会话，请重试")
                }
            }
        }
        session.presentationContextProvider = self
        session.prefersEphemeralWebBrowserSession = false
        webFlow = session
        guard session.start() else {
            fail("无法打开 GitHub 登录页面")
            return
        }
        // 2. App 自己轮询：即使 GitHub 授权成功页不自动跳转，也能自动完成登录并关闭网页。
        pollTask?.cancel()
        pollTask = Task { @MainActor in
            while !Task.isCancelled && !self.completed {
                try? await Task.sleep(nanoseconds: UInt64(interval) * 1_000_000_000)
                if Task.isCancelled || self.completed { break }
                guard var c = URLComponents(url: pageURL, resolvingAgainstBaseURL: false) else { break }
                c.path = "/auth/github/device/poll"
                c.queryItems = [URLQueryItem(name: "flow", value: flowId)]
                guard let pollURL = c.url else { break }
                do {
                    let (data, _) = try await URLSession.shared.data(from: pollURL)
                    guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
                    let status = (obj["status"] as? String) ?? ""
                    if status == "ok", let token = obj["token"] as? String, !token.isEmpty {
                        self.finish(token: token, completion: completion)
                        break
                    }
                    if status == "expired" {
                        self.fail("验证码过期，请重新登录")
                        break
                    }
                } catch {
                    // 网络抖动继续重试
                }
            }
        }
    }

    private static func token(from url: URL?) -> String? {
        guard let url else { return nil }
        return URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "token" })?.value
    }

    private func finish(token: String, completion: @escaping (Result<String, Error>) -> Void) {
        guard !completed else { return }
        completed = true
        pollTask?.cancel()
        pollTask = nil
        webFlow?.cancel()
        webFlow = nil
        busy = false
        userCode = ""
        completion(.success(token))
    }

    private func fail(_ message: String) {
        guard !completed else { return }
        completed = true
        stopWaiting()
        error = message
    }

    private func stopWaiting() {
        busy = false
        pollTask?.cancel()
        pollTask = nil
        webFlow = nil
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        if let window = scenes.flatMap({ $0.windows }).first(where: { $0.isKeyWindow }) {
            return window
        }
        return ASPresentationAnchor()
    }
}
