import Foundation
import WatchConnectivity
import Combine

/// Sends the current server address / access token to the paired Apple Watch.
@MainActor
final class WatchSyncManager: NSObject, ObservableObject, WCSessionDelegate {
    static let shared = WatchSyncManager()

    private var cancellables = Set<AnyCancellable>()
    private var lastContext: [String: Any] = [:]

    func start(settings: AppSettings) {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        session.delegate = self
        session.activate()

        settings.$base
            .combineLatest(settings.$token, settings.$session)
            .receive(on: RunLoop.main)
            .sink { [weak self] base, token, session in
                self?.push(base: base, token: token, session: session)
            }
            .store(in: &cancellables)
    }

    func push(base: String, token: String, session: String = "") {
        let b = base.trimmingCharacters(in: .whitespacesAndNewlines)
        let t = token.trimmingCharacters(in: .whitespacesAndNewlines)
        let s = session.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !b.isEmpty else { return }
        lastContext = ["base": b, "token": t, "session": s]
        let session = WCSession.default
        guard session.activationState == .activated else { return }
        try? session.updateApplicationContext(lastContext)
        if session.isReachable {
            session.sendMessage(lastContext, replyHandler: nil, errorHandler: nil)
        }
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        Task { @MainActor in
            if activationState == .activated, !self.lastContext.isEmpty {
                try? session.updateApplicationContext(self.lastContext)
                if session.isReachable { session.sendMessage(self.lastContext, replyHandler: nil, errorHandler: nil) }
            }
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        Task { @MainActor in
            if message["request"] as? String == "settings" {
                replyHandler(self.lastContext)
            }
        }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}
    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        Task { @MainActor in session.activate() }
    }
}
