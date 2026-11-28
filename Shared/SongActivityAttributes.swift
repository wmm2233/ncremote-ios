import ActivityKit
import Foundation

/// Live Activity（灵动岛 / 锁屏卡片）的数据结构。
struct SongActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var title: String
        var artist: String
        var isPlaying: Bool
        var elapsed: Double
        var duration: Double
        /// 本状态生效的时刻，进度条靠它自己走针
        var updatedAt: Date
    }

    /// 固定不变的部分：卡片里的按钮要靠这两个值回调电脑端
    var base: String
    var token: String
}
