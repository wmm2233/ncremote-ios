import AppIntents
import Foundation

/// 灵动岛 / 锁屏卡片上的按钮。iOS 17 起 Live Activity 支持可点击的 App Intent，
/// 点按后系统会唤醒 App 执行下面的 perform()，直接打 HTTP 到电脑端。
/// 服务地址和口令被当作参数写死在卡片里，所以不需要 App Group 共享容器。
struct PlayPauseIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "播放/暂停"

    @Parameter(title: "base") var base: String
    @Parameter(title: "token") var token: String

    init() {}

    init(base: String, token: String) {
        self.base = base
        self.token = token
    }

    func perform() async throws -> some IntentResult {
        try await RemoteCommand.post(path: "/api/playpause", base: base, token: token)
        return .result()
    }
}

struct NextTrackIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "下一首"

    @Parameter(title: "base") var base: String
    @Parameter(title: "token") var token: String

    init() {}

    init(base: String, token: String) {
        self.base = base
        self.token = token
    }

    func perform() async throws -> some IntentResult {
        try await RemoteCommand.post(path: "/api/next", base: base, token: token)
        return .result()
    }
}

struct PreviousTrackIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "上一首"

    @Parameter(title: "base") var base: String
    @Parameter(title: "token") var token: String

    init() {}

    init(base: String, token: String) {
        self.base = base
        self.token = token
    }

    func perform() async throws -> some IntentResult {
        try await RemoteCommand.post(path: "/api/prev", base: base, token: token)
        return .result()
    }
}
