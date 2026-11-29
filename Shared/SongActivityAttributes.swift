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
        /// 封面小图（48px JPEG 的 base64），灵动岛直接画，不依赖 App Group
        var coverB64: String = ""
        /// 当前歌词行
        var lyric: String = ""
    }

    /// 固定不变的部分：卡片里的按钮要靠这两个值回调电脑端
    var base: String
    var token: String
}
