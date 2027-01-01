import AVFoundation
import Foundation
import ImageIO
import MediaPlayer
import SwiftUI
import UIKit

@MainActor
final class AppSettings: ObservableObject {
    @Published var base: String { didSet { UserDefaults.standard.set(base, forKey: Keys.base) } }
    @Published var token: String { didSet { UserDefaults.standard.set(token, forKey: Keys.token) } }
    /// GitHub OAuth 签发的本站 session token；非空时优先于旧访问口令。
    @Published var session: String { didSet { UserDefaults.standard.set(session, forKey: Keys.session) } }
    /// 账号中心（Mac 登录入口），即使切换到 Windows 设备也保留它来刷新设备列表。
    @Published var accountBase: String { didSet { UserDefaults.standard.set(accountBase, forKey: Keys.accountBase) } }
    @Published var selectedDeviceId: Int { didSet { UserDefaults.standard.set(selectedDeviceId, forKey: Keys.selectedDeviceId) } }

    private enum Keys {
        static let base = "ncr.base"
        static let token = "ncr.token"
        static let session = "ncr.session"
        static let accountBase = "ncr.accountBase"
        static let selectedDeviceId = "ncr.selectedDeviceId"
    }

    var hasLogin: Bool { !session.isEmpty || !token.isEmpty }

    init() {
        base = UserDefaults.standard.string(forKey: Keys.base) ?? ""
        token = UserDefaults.standard.string(forKey: Keys.token) ?? ""
        session = UserDefaults.standard.string(forKey: Keys.session) ?? ""
        accountBase = UserDefaults.standard.string(forKey: Keys.accountBase) ?? ""
        selectedDeviceId = UserDefaults.standard.integer(forKey: Keys.selectedDeviceId)
    }

    /// 支持直接粘贴带 ?t= 的完整网页地址
    func applyPastedAddress(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var comps = URLComponents(string: trimmed) else { return }
        if let t = comps.queryItems?.first(where: { $0.name == "t" })?.value, !t.isEmpty {
            token = t
            session = ""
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
    @Published var devices: [RemoteDevice] = []
    @Published var running = false
    @Published var searchResults: [SearchItem] = []
    @Published var searching = false
    @Published var searchMessage: String = ""
    @Published var lastQuery = ""

    // v1.2：歌单曲目 / 播放模式 / 播放键兜底
    @Published var tracks: [TrackItem] = []
    @Published var tracksTitle: String = ""
    @Published var tracksKey: String = ""
    @Published var tracksLoading = false
    @Published var tracksMessage: String = ""
    @Published var mode: PlayMode = .list
    @Published var modePending = false
    @Published var transportPending = false

    /// 本地先翻面，避免等服务器往返那一拍（v1.3 延迟优化）
    @Published var optimisticPlaying: Bool?
    /// 拖动音量时的本地值，松手清空
    @Published var volumeDragValue: Double?
    /// 灵动岛用的小封面（96px JPEG base64）
    @Published var coverTiny: String = ""
    private var coverKey = ""
    /// 音量目标值：在电脑端确认之前一直压住服务端回传的旧值，避免滑杆乱跳
    private var volumeTarget: Double?
    private var volumeHoldUntil = Date.distantPast
    /// 系统“正在播放”卡片 / 灵动岛的封面
    private var artworkKey = ""
    private var artworkImage: UIImage?
    private var artworkItem: MPMediaItemArtwork?
    private var artworkTask: Task<Void, Never>?
    private var artworkRetryURL = ""
    private var artworkRetryAt = Date.distantPast
    /// 系统媒体卡片写得太频繁会让灵动岛反复重绘封面；按秒/状态变化节流。
    private var lastNowPlayingSong = ""
    private var lastNowPlayingPlaying = false
    private var lastNowPlayingSecond = -1.0

    let settings: AppSettings
    private var pollTask: Task<Void, Never>?
    private var silentPlayer: AVAudioPlayer?
    private var lastSongKey = ""
    private var lastLiveUpdate = Date.distantPast
    private var lastLyricsRev = ""
    private var serverPlaying = false
    private var volumePending: Double?
    private var volumeFlushTask: Task<Void, Never>?
    private var volumeSending = false
    /// 最近一次服务端状态的时间，用来在两个轮询之间平滑推算播放进度
    private var stateSyncedAt = Date()
    /// 模式切换：本地先翻面，串行发送；连点时只发最后的目标。
    private var modeDesired: PlayMode?
    private var modeTask: Task<Void, Never>?
    private var deviceRefreshTask: Task<Void, Never>?

    let sessionRequiredMessage = "请在 iPhone 上登录 GitHub 后使用"

    init(settings: AppSettings) {
        self.settings = settings
        configureRemoteCommands()
    }

    private var client: RemoteClient {
        RemoteClient(base: settings.base, token: settings.token, session: settings.session,
                     bridge: Self.bridgeAddress(for: settings.base))
    }

    /// 增强服务地址：与主服务同一台电脑的 8001 端口
    static func bridgeAddress(for base: String) -> String? {
        guard var comps = URLComponents(string: base.trimmingCharacters(in: .whitespacesAndNewlines)),
              let host = comps.host, !host.isEmpty else { return nil }
        comps.port = 8001
        return comps.url?.absoluteString
    }

    // MARK: - 生命周期

    /// 退出 GitHub 会话，并通知服务端删除 session。
    /// 登录后从账号拉取设备列表（第一项通常是 Windows 固定地址）。
    func loadDevices() async {
        let account = settings.accountBase.isEmpty ? "https://wmm2233-mac-2026.loca.lt" : settings.accountBase
        let accountClient = RemoteClient(base: account, token: "", session: settings.session, bridge: nil)
        do {
            let list = try await accountClient.fetchDevices()
            devices = list
            // 自动检测：选中的电脑临时隧道地址变了，自动切换过去。
            if settings.selectedDeviceId != 0,
               let d = list.first(where: { $0.id == settings.selectedDeviceId }),
               d.base_url != settings.base {
                let wasRunning = running
                settings.base = d.base_url
                settings.token = d.token ?? ""
                if wasRunning {
                    stop()
                    start()
                }
            }
        } catch {
            // 保留已同步列表
        }
    }

    /// 切换账号下某台电脑。session 始终保留，Windows 使用设备自带 legacy token。
    func selectDevice(_ device: RemoteDevice) {
        settings.base = device.base_url
        settings.token = device.token ?? ""
        settings.selectedDeviceId = device.id
        stop()
        start()
    }

    func logout() {
        let oldClient = client
        settings.session = ""
        settings.token = ""
        settings.accountBase = ""
        deviceRefreshTask?.cancel()
        deviceRefreshTask = nil
        stop()
        status = "已退出登录"
        Task { await oldClient.logout() }
    }

    func start() {
        guard running == false else { return }
        guard !settings.base.isEmpty, settings.hasLogin else {
            status = sessionRequiredMessage
            return
        }
        running = true
        activateAudioSession()
        if !settings.session.isEmpty {
            deviceRefreshTask?.cancel()
            deviceRefreshTask = Task { @MainActor [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 30 * 1_000_000_000)
                    if Task.isCancelled { break }
                    await self?.loadDevices()
                }
            }
        }
        pollTask = Task { [weak self] in
            while let self, !Task.isCancelled {
                await self.refresh()
                // Localtunnel 对高频请求会 429/503；公网地址降频到 1s，局域网保持 200ms。
                let host = self.settings.base.lowercased()
                let isPublic = host.contains("loca.lt") || host.contains("trycloudflare.com")
                try? await Task.sleep(nanoseconds: isPublic ? 1_000_000_000 : 200_000_000)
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
        artworkTask?.cancel()
        artworkTask = nil
        artworkKey = ""
        artworkImage = nil
        artworkItem = nil
        lastNowPlayingSong = ""
        lastNowPlayingPlaying = false
        lastNowPlayingSecond = -1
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

    /// 当前歌词版本号，用于让服务端跳过没变化的歌词（省一半以上流量与解析时间）
    private var lyricsRev: Int = -1

    func refresh() async {
        do {
            let st = try await client.fetchState(rev: lyricsRev)
            apply(st)
        } catch {
            status = "连不上电脑端（\(error.localizedDescription)）"
        }
    }

    private func apply(_ st: PlayerState) {
        var active = st
        // 音量：松手后服务端可能还要一两拍才追上；在确认之前一直显示本地目标值，
        // 否则 320ms 的轮询会把滑杆拽回旧位置，看起来就是“音量乱跳”。
        if let target = volumeTarget {
            active.volume = target
            if abs(st.volume - target) < 0.5 || Date() > volumeHoldUntil {
                volumeTarget = nil
            }
        }
        serverPlaying = st.playing
        if let pending = optimisticPlaying {
            if st.playing == pending {
                optimisticPlaying = nil
            } else {
                active.playing = pending      // 指令还在路上，界面先保持本地判断，避免跳动
            }
        }
        let old = state
        if active != old {
            state = active
        }
        stateSyncedAt = Date()
        if active.lyricsRev >= 0 { lyricsRev = active.lyricsRev }
        // 服务端状态里带模式；没有待发送指令时保持和电脑端同步。
        if !active.mode.isEmpty, !modePending, modeDesired == nil {
            let incoming = PlayMode.parse(active.mode)
            if incoming != mode {
                mode = incoming
            }
        }
        let newStatus = active.connected ? "已连接 · \(active.playing ? "播放中" : "已暂停")" : "电脑端未连上网易云"
        if newStatus != status {
            status = newStatus
        }

        let songKey = active.song + "|" + active.artist
        if songKey != lastSongKey {
            lastSongKey = songKey
            lyrics = active.lyrics ?? []
            lastLyricsRev = ""
        } else if let fresh = active.lyrics {
            lyrics = fresh
        }

        updateNowPlaying(active)
        refreshCoverTiny(active)
    }

    private func updateNowPlaying(_ st: PlayerState) {
        guard !st.song.isEmpty else { return }
        // 封面 URL 可能比状态字段晚一拍到；每次都要检查，但只有真正换图才下载。
        refreshArtwork(st.cover)

        let songChanged = st.song != lastNowPlayingSong
        let playingChanged = st.playing != lastNowPlayingPlaying
        let secondAdvanced = abs(st.current - lastNowPlayingSecond) >= 0.9
        guard songChanged || playingChanged || secondAdvanced else { return }
        lastNowPlayingSong = st.song
        lastNowPlayingPlaying = st.playing
        lastNowPlayingSecond = st.current

        var info = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
        info[MPMediaItemPropertyTitle] = st.song
        info[MPMediaItemPropertyArtist] = st.artist
        info[MPMediaItemPropertyAlbumTitle] = "网易云音乐"
        info[MPNowPlayingInfoPropertyMediaType] = MPNowPlayingInfoMediaType.audio.rawValue
        info[MPMediaItemPropertyPlaybackDuration] = st.total
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = st.current
        info[MPNowPlayingInfoPropertyPlaybackRate] = st.playing ? 1.0 : 0.0
        if let item = artworkItem {
            info[MPMediaItemPropertyArtwork] = item
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = st.playing ? .playing : .paused
    }

    /// 系统媒体卡片（锁屏 / 灵动岛）不会自己根据 URL 拉封面，必须显式塞 artwork。
    /// 只在新封面真正下载完成后创建一次 MPMediaItemArtwork，避免 200ms 轮询
    /// 反复替换同一个 artwork 对象导致灵动岛闪烁。
    private func refreshArtwork(_ urlString: String) {
        // 某些轮询拍封面字段会短暂为空；此时保留上一张，别把系统卡片清空造成闪烁。
        guard !urlString.isEmpty else { return }
        let target = Self.highResCoverURL(urlString)
        guard target != artworkKey else { return }
        if target == artworkRetryURL, Date() < artworkRetryAt { return }
        guard let url = URL(string: target) else { return }

        artworkKey = target
        artworkRetryURL = ""
        artworkTask?.cancel()
        artworkTask = Task { [weak self] in
            guard let (data, _) = try? await URLSession.shared.data(from: url), !Task.isCancelled else {
                self?.markArtworkFailed(target)
                return
            }
            guard let image = Self.downsampleArtwork(data), !Task.isCancelled else {
                self?.markArtworkFailed(target)
                return
            }
            guard let self, self.artworkKey == target else { return }
            let item = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
            self.artworkImage = image
            self.artworkItem = item
            CoverImageCache.shared.store(image, for: url)
            var info = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
            info[MPMediaItemPropertyArtwork] = item
            if !self.state.song.isEmpty {
                info[MPMediaItemPropertyTitle] = self.state.song
                info[MPMediaItemPropertyArtist] = self.state.artist
            }
            MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        }
    }

    private func markArtworkFailed(_ target: String) {
        guard artworkKey == target else { return }
        artworkKey = ""
        artworkRetryURL = target
        artworkRetryAt = Date().addingTimeInterval(5)
    }

    /// 网易云返回的封面默认 320；锁屏/灵动岛大图会因此发糊。
    /// 统一请求 1024（网易云上限通常 640），并改用 JPEG，避免 WebP 解码/缩放发虚。
    private static func highResCoverURL(_ raw: String) -> String {
        var value = raw
        if let range = value.range(of: #"thumbnail=\d+y\d+"#, options: .regularExpression) {
            value.replaceSubrange(range, with: "thumbnail=1024y1024")
        }
        value = value.replacingOccurrences(of: "type=webp", with: "type=jpg")
        return value
    }

    private static func downsampleArtwork(_ data: Data) -> UIImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 1200,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else {
            return UIImage(data: data)
        }
        return UIImage(cgImage: cg)
    }

    // MARK: - 遥控指令

    private func configureRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()

        center.togglePlayPauseCommand.isEnabled = true
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            guard let self else { return .commandFailed }
            Task { @MainActor in await self.performToggle() }
            return .success
        }

        center.playCommand.isEnabled = true
        center.playCommand.addTarget { [weak self] _ in
            guard let self else { return .commandFailed }
            Task { @MainActor in
                if !self.state.playing { await self.performToggle() }
            }
            return .success
        }

        center.pauseCommand.isEnabled = true
        center.pauseCommand.addTarget { [weak self] _ in
            guard let self else { return .commandFailed }
            Task { @MainActor in
                if self.state.playing { await self.performToggle() }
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

    func togglePlay() { Task { await performToggle() } }

    /// 播放/暂停：本地先翻面（界面零延迟），再用 80ms 轮询确认电脑端是否真的切过去了。
    /// 服务端已改为 Ctrl+P 兜底，所以一次指令通常就够。
    func performToggle() async {
        guard !transportPending else { return }
        transportPending = true
        defer { transportPending = false }

        let expected = !state.playing
        optimisticPlaying = expected
        state.playing = expected
        status = "已发送播放指令…"

        await send("/api/playpause")
        if await waitForPlaying(expected, within: 0.3) { return }

        // 第一枪没落地：再补一枪（服务端三层兜底通常这时就成）
        await send("/api/playpause")
        if await waitForPlaying(expected, within: 0.7) { return }

        optimisticPlaying = nil
        state.playing = !expected
        status = "电脑端没响应播放键，请确认网易云窗口没有被最小化或独占"
    }

    /// 轮询到电脑端状态与预期一致为止
    private func waitForPlaying(_ expected: Bool, within seconds: Double) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            await refresh()
            if serverPlaying == expected {
                optimisticPlaying = nil
                state.playing = expected
                return true
            }
            try? await Task.sleep(nanoseconds: 80_000_000)
        }
        return serverPlaying == expected
    }

    func next() {
        Task {
            await send("/api/next")
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            await refresh()
        }
    }

    func previous() {
        Task {
            await send("/api/prev")
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            await refresh()
        }
    }

    func seek(to seconds: Double) async {
        await send("/api/seek", body: ["sec": max(0, seconds)])
        state.current = max(0, seconds)
        stateSyncedAt = Date()
        updateNowPlaying(state)
    }

    /// 两个轮询之间按本地时间平滑推进，避免歌词/进度条每 200ms 才跳一下
    func estimatedPosition(at date: Date = Date()) -> Double {
        guard state.playing else { return state.current }
        let delta = max(0, min(2.0, date.timeIntervalSince(stateSyncedAt)))
        let value = state.current + delta
        if state.total > 0 {
            return min(state.total, value)
        }
        return value
    }

    /// 按给定时间找当前歌词行（+0.15s 容差，避免同一行闪回）
    func lyricIndex(at time: Double) -> Int? {
        guard !lyrics.isEmpty else { return nil }
        var idx: Int?
        for (i, line) in lyrics.enumerated() where line.time <= time + 0.15 {
            idx = i
        }
        return idx
    }

    /// 无极音量：界面跟手，网络侧 40ms 合并一次，只发最后一个值。
    /// 目标值会一直保留到电脑端回传的值追上为止（最多 4 秒）。
    func setVolumeContinuous(_ value: Double) {
        let v = min(100, max(0, value))
        volumeDragValue = v
        state.volume = v
        volumePending = v
        volumeTarget = v
        volumeHoldUntil = Date().addingTimeInterval(4)
        startVolumeFlush()
    }

    /// 松手：立刻把最后的值补发一次
    func endVolumeDrag() {
        flushVolume()
        volumeDragValue = nil
        if volumeTarget != nil {
            volumeHoldUntil = Date().addingTimeInterval(4)
        }
    }

    func setVolume(_ value: Double) {
        setVolumeContinuous(value)
        endVolumeDrag()
    }

    private func startVolumeFlush() {
        guard volumeFlushTask == nil else { return }
        volumeFlushTask = Task { [weak self] in
            while true {
                try? await Task.sleep(nanoseconds: 40_000_000)
                guard let self else { return }
                guard self.volumePending != nil else {
                    self.volumeFlushTask = nil
                    return
                }
                self.flushVolume()
            }
        }
    }

    private func flushVolume() {
        // 串行发送：一次只让一个音量请求在飞，避免旧请求后到、把电脑音量拨回去
        guard !volumeSending, let v = volumePending else { return }
        volumePending = nil
        volumeSending = true
        Task {
            await send("/api/volume", body: ["vol": v])
            volumeSending = false
        }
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

    // MARK: - 歌单曲目 / 播放模式

    /// 读取歌单曲目列表（打开歌单详情页时调用）
    func loadTracks(key: String, title: String) async {
        tracksKey = key
        tracksTitle = title
        tracksLoading = true
        tracksMessage = "正在读取歌单…"
        do {
            let items = try await client.fetchTracks(key: key)
            tracks = items
            tracksMessage = items.isEmpty ? "没读到曲目：请在电脑上启动 v12_bridge.py" : ""
        } catch {
            tracks = []
            tracksMessage = "读取歌单失败：\(error.localizedDescription)"
        }
        tracksLoading = false
    }

    /// 点歌单里某一首，单独播放
    func playTrack(_ item: TrackItem) {
        Task {
            status = "正在播放《\(item.title)》…"
            do {
                try await client.playTrack(key: tracksKey, index: item.i, title: item.title, artist: item.artist)
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                await refresh()
            } catch {
                status = "点播失败：\(error.localizedDescription)"
            }
        }
    }

    /// 播放整张歌单（从第一首开始）
    func playWholePlaylist(key: String, title: String) {
        playPlaylist(key, title: title)
    }

    func refreshMode() {
        guard !modePending else { return }
        Task {
            if let m = try? await client.fetchMode(), !modePending { mode = m }
        }
    }

    /// 切到下一个播放模式：列表循环 → 单曲循环 → 随机播放 → 顺序播放
    /// 图标立即翻面；请求串行，连点只保留最后一个目标，避免多次往返。
    func cycleMode() {
        let base = modeDesired ?? mode
        enqueueMode(base.next)
    }

    func setMode(_ target: PlayMode) {
        enqueueMode(target)
    }

    private func enqueueMode(_ target: PlayMode) {
        modeDesired = target
        mode = target
        modePending = true
        guard modeTask == nil else { return }
        modeTask = Task { await self.flushModes() }
    }

    private func flushModes() async {
        while let target = modeDesired {
            modeDesired = nil
            do {
                let actual = try await client.setMode(target)
                if modeDesired == nil {
                    mode = actual
                }
                status = "播放模式：\(actual.label)"
            } catch {
                modeDesired = nil
                if let actual = try? await client.fetchMode() {
                    mode = actual
                }
                status = "切换播放模式失败：\(error.localizedDescription)"
                break
            }
        }
        // 末次点击可能正好落在上一轮请求返回之后：先把 task 置空，
        // 若仍有待发送目标就立即续跑，避免“本地已翻面、服务端没收到”。
        modeTask = nil
        if modeDesired != nil {
            modeTask = Task { await self.flushModes() }
        } else {
            modePending = false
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

    private func refreshCoverTiny(_ st: PlayerState) {
        guard st.cover != coverKey else { return }
        coverKey = st.cover
        coverTiny = ""
        guard !st.cover.isEmpty, let url = URL(string: st.cover) else { return }
        Task { [weak self] in
            guard let (data, _) = try? await URLSession.shared.data(from: url),
                  let image = UIImage(data: data),
                  let small = image.ncResized(side: 96),
                  let jpg = small.jpegData(compressionQuality: 0.5) else { return }
            await MainActor.run {
                guard let self else { return }
                self.coverTiny = jpg.base64EncodedString()
            }
        }
    }

    func uploadCustomIcon(_ image: UIImage) async -> Bool {
        guard let jpg = image.jpegData(compressionQuality: 0.95) else { return false }
        do {
            try await client.uploadIcon(pngBase64: jpg.base64EncodedString())
            return true
        } catch {
            return false
        }
    }

    /// 当前歌词那一行（灵动岛/锁屏用）
    func currentLyricText() -> String {
        guard let idx = currentLyricIndex(), idx < lyrics.count else { return "" }
        return lyrics[idx].text
    }

    /// 当前歌词高亮行（用平滑后的本地时间）
    func currentLyricIndex() -> Int? {
        lyricIndex(at: estimatedPosition())
    }
}
