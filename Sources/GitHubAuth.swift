import AuthenticationServices
import UIKit

/// iOS 端 GitHub OAuth 登录：用 ASWebAuthenticationSession 打开服务端 /auth/github，
/// 服务端回调通过 ncremote://auth/callback 把本站 session token 返回 App。
@MainActor
final class GitHubAuthSession: NSObject, ObservableObject, ASWebAuthenticationPresentationContextProviding {
    @Published var busy = false
    @Published var error = ""
    private var flow: ASWebAuthenticationSession?

    func signIn(base: String, completion: @escaping (Result<String, Error>) -> Void) {
        let clean = base.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var comps = URLComponents(string: clean), let scheme = comps.scheme,
              ["http", "https"].contains(scheme) else {
            error = "请先填写有效的服务器地址"
            return
        }
        comps.path = "/auth/github"
        comps.queryItems = [URLQueryItem(name: "redirect_uri", value: "ncremote://auth/callback")]
        guard let authURL = comps.url else {
            error = "无法生成 GitHub 登录地址"
            return
        }
        busy = true
        error = ""
        let flow = ASWebAuthenticationSession(url: authURL, callbackURLScheme: "ncremote") { [weak self] callbackURL, err in
            Task { @MainActor in
                self?.busy = false
                if let err {
                    if (err as NSError).code == ASWebAuthenticationSessionError.canceledLogin.rawValue {
                        return
                    }
                    self?.error = "GitHub 登录失败: \(err.localizedDescription)"
                    return
                }
                guard let callbackURL,
                      let token = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false)?
                        .queryItems?.first(where: { $0.name == "token" })?.value,
                      !token.isEmpty else {
                    self?.error = "GitHub 登录未返回会话，请重试"
                    return
                }
                completion(.success(token))
            }
        }
        flow.presentationContextProvider = self
        flow.prefersEphemeralWebBrowserSession = false
        self.flow = flow
        if !flow.start() {
            busy = false
            error = "无法打开 GitHub 登录页面"
        }
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        if let window = scenes.flatMap({ $0.windows }).first(where: { $0.isKeyWindow }) {
            return window
        }
        return ASPresentationAnchor()
    }
}
