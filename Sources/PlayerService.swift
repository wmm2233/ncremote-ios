import AVFoundation
import Foundation
import MediaPlayer
import SwiftUI

@MainActor
final class AppSettings: ObservableObject {
    @Published var base: String { didSet { UserDefaults.standard.set(base, forKey: Keys.base) } }
    @Published var token: String { didSet { UserDefaults.standard.set(token, forKey: Keys.token) } }

    private enum Keys {
        static let base = "ncr.base"
        static let token = "ncr.token"
    }

    init() {
        base = UserDefaults.standard.string(forKey: Keys.base) ?? ""
        token = UserDefaults.standard.string(forKey: Keys.token) ?? ""
    }

    /// 支持直接粘贴带 ?t= 的完整网页地址
    func applyPastedAddress(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var comps = URLComponents(string: trimmed) else { return }
        if let t = comps.queryItems?.first(where: { $0.name == "t" })?.value, !t.isEmpty {
            token = t
        }
        comps.query = nil
        comps.fragment = nil
        if let url = comps.url {
            base = url.absoluteString.hasSuffix("/") ? String(url.absoluteString.dropLast()) : url.absoluteString
        }
    }
}

@MainActor
final class PlayerService: ObservableObject {
    @Published var state = PlayerState()
    @Published var lyrics: [LyricLine] = []
    @Published var status = "未连接"
    @Published var running = false
    @Published var searchResults: [SearchItem] = []
    @Published var searching = false
    @Published var searchMessage: String = ""
    @Published var lastQuery = ""

    let settings: AppSettings
    private var pollTask: Task<Void, Never>?
    private var silentPlayer: AVAudioPlayer?
    private var lastSongKey = ""
    private var lastLiveUpdate = Date.distantPast
    private var lastLyricsRev = ""

    init(settings: AppSettings) {
        self.settings = settings
        configureRemoteCommands()
    }

    private var client: RemoteClient {
        RemoteClient(base: settings.base, token: settings.token)
    }

    // MARK: - 生命周期

    func start() {
        guard running == false else { return }
        guard !settings.base.isEmpty, !settings.token.isEmpty else {
            status = "请先在设置里填写电脑地址和口令"
            return
        }
        running = true
        activateAudioSession()
        pollTask = Task { [weak self] in
            while let self, !Task.isCancelled {
                await self.refresh()
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    func stop() {
        running = false
        pollTask?.cancel()
        pollTask = nil
        silentPlayer?.stop()
        silentPlayer = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        status = "已停止"
    }

    /// 保持一个静音音频在播，App 才能在后台持续接收锁屏按键
    private func activateAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, options: [])
        try? session.setActive(true)
        if silentPlayer == nil, let url = Bundle.main.url(forResource: "silence", withExtension: "wav") {
            silentPlayer = try? AVAudioPlayer(contentsOf: url)
            silentPlayer?.numberOfLoops = -1
            silentPlayer?.volume = 0.01
            silentPlayer?.prepareToPlay()
            silentPlayer?.play()
        }
        NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let info = note.userInfo,
                  let raw = info[AVAudioSessionInterruptionTypeKey] as? UInt,
                  AVAudioSession.InterruptionType(rawValue: raw) == .ended else { return }
            Task { @MainActor in self?.silentPlayer?.play() }
        }
    }

    // MARK: - 状态拉取

    func refresh() async {
        do {
            let st = try await client.fetchState()
            apply(st)
        } catch {
            status = "连不上电脑端（\(error.localizedDescription)）"
        }
    }

    private func apply(_ st: PlayerState) {
        let old = state
        if st != old {
            state = st
        }
        let newStatus = st.connected ? "已连接 · \(st.playing ? "播放中" : "已暂停")" : "电脑端未连上网易云"
        if newStatus != status {
            status = newStatus
        }

        let songKey = st.song + "|" + st.artist
        if songKey != lastSongKey {
            lastSongKey = songKey
            lyrics = st.lyrics ?? []
            lastLyricsRev = ""
        } else if let incoming = st.lyrics {
            lyrics = incoming
        }

        updateNowPlaying(st)
        LiveActivityController.shared.sync(
            state: st,
            base: settings.base,
            token: settings.token,
            previous: old
        )
    }

    private func updateNowPlaying(_ st: PlayerState) {
        guard !st.song.isEmpty else { return }
        var info = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
        info[MPMediaItemPropertyTitle] = st.song
        info[MPMediaItemPropertyArtist] = st.artist
        info[MPMediaItemPropertyAlbumTitle] = "网易云音乐"
        info[MPMediaItemPropertyPlaybackDuration] = st.total
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = st.current
        info[MPNowPlayingInfoPropertyPlaybackRate] = st.playing ? 1.0 : 0.0
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = st.playing ? .playing : .paused
    }

    // MARK: - 遥控指令

    private func configureRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()

        center.togglePlayPauseCommand.isEnabled = true
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            guard let self else { return .commandFailed }
            Task { @MainActor in await self.send("/api/playpause") }
            return .success
        }

        center.playCommand.isEnabled = true
        center.playCommand.addTarget { [weak self] _ in
            guard let self else { return .commandFailed }
            Task { @MainActor in
                if !self.state.playing { await self.send("/api/playpause") }
            }
            return .success
        }

        center.pauseCommand.isEnabled = true
        center.pauseCommand.addTarget { [weak self] _ in
            guard let self else { return .commandFailed }
            Task { @MainActor in
                if self.state.playing { await self.send("/api/playpause") }
            }
            return .success
        }

        center.nextTrackCommand.isEnabled = true
        center.nextTrackCommand.addTarget { [weak self] _ in
            guard let self else { return .commandFailed }
            Task { @MainActor in await self.send("/api/next") }
            return .success
        }

        center.previousTrackCommand.isEnabled = true
        center.previousTrackCommand.addTarget { [weak self] _ in
            guard let self else { return .commandFailed }
            Task { @MainActor in await self.send("/api/prev") }
            return .success
        }

        center.changePlaybackPositionCommand.isEnabled = true
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let self, let e = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            Task { @MainActor in await self.seek(to: e.positionTime) }
            return .success
        }
    }

    func togglePlay() { Task { await send("/api/playpause") } }
    func next() { Task { await send("/api/next") } }
    func previous() { Task { await send("/api/prev") } }

    func seek(to seconds: Double) async {
        await send("/api/seek", body: ["sec": max(0, seconds)])
        state.current = max(0, seconds)
        updateNowPlaying(state)
    }

    func setVolume(_ value: Double) {
        Task { await send("/api/volume", body: ["vol": min(100, max(0, value))]) }
    }

    func toggleMute() {
        Task { await send("/api/mute") }
    }

    // MARK: - 搜索 / 歌单 / 喜欢

    func runSearch(_ query: String) async {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        lastQuery = q
        searching = true
        searchMessage = "正在电脑端搜索…"
        defer { searching = false }
        do {
            let items = try await client.search(q)
            searchResults = items
            searchMessage = items.isEmpty ? "没有找到结果" : ""
        } catch {
            searchResults = []
            searchMessage = "搜索失败：\(error.localizedDescription)"
        }
    }

    func playSearchItem(_ item: SearchItem) {
        Task {
            status = "正在切歌…"
            do {
                try await client.playItem(item.i)
                try? await Task.sleep(nanoseconds: 900_000_000)
                await refresh()
            } catch {
                status = "切歌失败：\(error.localizedDescription)"
            }
        }
    }

    func playPlaylist(_ key: String, title: String) {
        Task {
            status = "正在打开\(title)…"
            do {
                try await client.playPlaylist(key)
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                await refresh()
            } catch {
                status = "打开\(title)失败：\(error.localizedDescription)"
            }
        }
    }

    /// 喜欢 / 取消喜欢，服务端返回真实状态
    func toggleLike() {
        Task {
            do {
                let liked = try await client.toggleLike()
                state.liked = liked
            } catch {
                status = "操作喜欢失败：\(error.localizedDescription)"
            }
        }
    }

    private func send(_ path: String, body: [String: Any]? = nil) async {
        do {
            try await client.send(path, body: body)
        } catch {
            status = "指令失败：\(error.localizedDescription)"
        }
    }

    /// 当前歌词高亮行
    func currentLyricIndex() -> Int? {
        guard !lyrics.isEmpty else { return nil }
        var idx: Int?
        for (i, line) in lyrics.enumerated() where line.time <= state.current + 0.2 {
            idx = i
        }
        return idx
    }
}
