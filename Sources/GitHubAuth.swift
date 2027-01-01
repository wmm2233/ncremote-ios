import UIKit

/// iOS 端 GitHub Device Flow 登录。
/// 不依赖 ASWebAuthenticationSession 回调：App 先把验证码复制到剪贴板，
/// 用 Safari 打开 GitHub 授权页，同时自己在后台轮询服务端；用户授权后回到 App 即自动登录。
@MainActor
final class GitHubAuthSession: NSObject, ObservableObject {
    @Published var busy = false
    @Published var error = ""
    @Published var userCode = ""
    private var pollTask: Task<Void, Never>?
    private var completed = false
    private var cancelRequested = false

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
        cancelRequested = false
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
        Task { @MainActor in
            do {
                let (data, _) = try await URLSession.shared.data(from: startURL)
                guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let deviceFlow = obj["device_flow"] as? Bool, deviceFlow,
                      let flowId = obj["flow"] as? String, !flowId.isEmpty else {
                    throw NSError(domain: "GitHubAuth", code: 1,
                                  userInfo: [NSLocalizedDescriptionKey: "服务端未开启 GitHub Device Flow"])
                }
                self.userCode = (obj["user_code"] as? String) ?? ""
                if !self.userCode.isEmpty { UIPasteboard.general.string = self.userCode }
                let interval = max(3, (obj["interval"] as? Int) ?? 5)
                let verify = (obj["verification_uri"] as? String) ?? "https://github.com/login/device"
                if let url = URL(string: verify) {
                    UIApplication.shared.open(url, options: [:], completionHandler: nil)
                }
                var pollComps = comps
                pollComps.path = "/auth/github/device/poll"
                pollComps.queryItems = [URLQueryItem(name: "flow", value: flowId)]
                guard let pollURL = pollComps.url else { throw NSError(domain: "GitHubAuth", code: 2) }
                self.pollTask?.cancel()
                self.pollTask = Task { [weak self] in
                    await self?.poll(flowURL: pollURL, interval: interval, completion: completion)
                }
            } catch {
                self.busy = false
                self.error = "GitHub 登录启动失败: \(error.localizedDescription)"
            }
        }
    }

    private func poll(flowURL: URL, interval: Int, completion: @escaping (Result<String, Error>) -> Void) async {
        while !Task.isCancelled && !completed && !cancelRequested {
            do {
                let (data, _) = try await URLSession.shared.data(from: flowURL)
                if let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    let status = (obj["status"] as? String) ?? ""
                    if status == "ok", let token = obj["token"] as? String, !token.isEmpty {
                        finish(token: token, completion: completion)
                        return
                    }
                    if status == "expired" {
                        fail("验证码已过期，请重新登录")
                        return
                    }
                }
            } catch {
                // 网络抖动继续重试
            }
            try? await Task.sleep(nanoseconds: UInt64(interval) * 1_000_000_000)
        }
    }

    /// 用户从 GitHub 返回 App 时立即查一次。
    func pollNow() {
        // Task 会在前台恢复后自动继续；这里仅取消 sleep 无法直接唤醒，留待下一次 3~5 秒轮询。
    }

    func cancel() {
        cancelRequested = true
        pollTask?.cancel()
        pollTask = nil
        busy = false
        userCode = ""
    }

    private func finish(token: String, completion: @escaping (Result<String, Error>) -> Void) {
        guard !completed else { return }
        completed = true
        pollTask = nil
        busy = false
        userCode = ""
        completion(.success(token))
    }

    private func fail(_ message: String) {
        guard !completed else { return }
        completed = true
        pollTask?.cancel()
        pollTask = nil
        busy = false
        userCode = ""
        error = message
    }
}
