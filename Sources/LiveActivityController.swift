import ActivityKit
import Foundation

/// 管理灵动岛 / 锁屏的 Live Activity 生命周期。
@MainActor
final class LiveActivityController {
    static let shared = LiveActivityController()

    private var activity: Activity<SongActivityAttributes>?
    private var lastSongKey = ""
    private var lastPlaying = false
    private var lastUpdate = Date.distantPast
    private var currentBase = ""
    private var lastCover = ""
    private var lastLyric = ""
    private var currentToken = ""

    private init() {}

    func sync(state: PlayerState, base: String, token: String, previous: PlayerState,
              coverB64: String = "", lyric: String = "") {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        guard !state.song.isEmpty, !base.isEmpty, !token.isEmpty else {
            end()
            return
        }

        let content = SongActivityAttributes.ContentState(
            title: state.song,
            artist: state.artist,
            isPlaying: state.playing,
            elapsed: state.current,
            duration: state.total,
            updatedAt: Date(),
            coverB64: coverB64,
            lyric: lyric
        )

        if activity == nil {
            request(content: content, base: base, token: token, songKey: state.song + "|" + state.artist, playing: state.playing)
            return
        }

        let songKey = state.song + "|" + state.artist
        let serverChanged = base != currentBase || token != currentToken
        let songChanged = songKey != lastSongKey
        let playChanged = state.playing != lastPlaying
        let metaChanged = coverB64 != lastCover || lyric != lastLyric
        let stale = Date().timeIntervalSince(lastUpdate) > 20

        guard serverChanged || songChanged || playChanged || metaChanged || stale else { return }

        lastSongKey = songKey
        lastPlaying = state.playing
        currentBase = base
        currentToken = token
        lastCover = coverB64
        lastLyric = lyric
        lastUpdate = Date()

        let target = activity
        Task {
            await target?.update(ActivityContent(state: content, staleDate: nil))
        }
    }

    private func request(content: SongActivityAttributes.ContentState, base: String, token: String, songKey: String, playing: Bool) {
        do {
            activity = try Activity.request(
                attributes: SongActivityAttributes(base: base, token: token),
                content: ActivityContent(state: content, staleDate: nil),
                pushType: nil
            )
            lastSongKey = songKey
            lastPlaying = playing
            lastCover = content.coverB64
            lastLyric = content.lyric
            currentBase = base
            currentToken = token
            lastUpdate = Date()
        } catch {
            // 用户关闭了实时活动开关时会抛错，静默忽略即可
            activity = nil
        }
    }

    func end() {
        let target = activity
        activity = nil
        lastSongKey = ""
        Task {
            await target?.end(nil, dismissalPolicy: .immediate)
        }
    }
}
