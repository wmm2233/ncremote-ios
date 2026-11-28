import SwiftUI

struct ContentView: View {
    @ObservedObject var service: PlayerService
    @ObservedObject var settings: AppSettings

    @State private var showSettings = false
    @State private var dragValue: Double?

    private var st: PlayerState { service.state }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    nowPlayingCard
                    progressBlock
                    transportBlock
                    volumeBlock
                    lyricsBlock
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 24)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("网易云遥控")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showSettings = true
                    } label: {
                        Image(systemName: "gearshape")
                    }
                }
            }
            .sheet(isPresented: $showSettings) {
                SettingsView(settings: settings, service: service)
            }
        }
        .task {
            if settings.base.isEmpty || settings.token.isEmpty {
                showSettings = true
            } else {
                service.start()
            }
        }
    }

    // MARK: - 卡片

    private var nowPlayingCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(st.song.isEmpty ? "等待音乐播放…" : st.song)
                .font(.title2.weight(.semibold))
                .lineLimit(2)
            Text(st.artist.isEmpty ? " " : st.artist)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Text(service.status)
                .font(.caption)
                .foregroundStyle(st.connected ? Color.green : Color.orange)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 16).fill(Color(.secondarySystemGroupedBackground)))
    }

    private var progressBlock: some View {
        VStack(spacing: 4) {
            Slider(
                value: Binding(
                    get: { dragValue ?? st.current },
                    set: { dragValue = $0 }
                ),
                in: 0...max(st.total, 1),
                onEditingChanged: { editing in
                    guard !editing, let value = dragValue else { return }
                    dragValue = nil
                    Task { await service.seek(to: value) }
                }
            )
            HStack {
                Text(formatTime(dragValue ?? st.current))
                Spacer()
                Text(formatTime(st.total))
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    private var transportBlock: some View {
        HStack(spacing: 28) {
            Button { service.previous() } label: {
                Image(systemName: "backward.fill").font(.title2)
            }
            Button { service.togglePlay() } label: {
                Image(systemName: st.playing ? "pause.circle.fill" : "play.circle.fill")
                    .font(.system(size: 52))
            }
            Button { service.next() } label: {
                Image(systemName: "forward.fill").font(.title2)
            }
        }
        .buttonStyle(.plain)
    }

    private var volumeBlock: some View {
        HStack(spacing: 12) {
            Button { service.toggleMute() } label: {
                Image(systemName: st.muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
            }
            .buttonStyle(.plain)
            Slider(
                value: Binding(get: { st.volume }, set: { service.setVolume($0) }),
                in: 0...100
            )
            Text("\(Int(st.volume))")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 28, alignment: .trailing)
        }
    }

    private var lyricsBlock: some View {
        let index = service.currentLyricIndex()
        return VStack(alignment: .leading, spacing: 10) {
            Text("歌词").font(.headline)
            if service.lyrics.isEmpty {
                Text(st.loading ? "歌词加载中…" : "暂无歌词")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 12) {
                            ForEach(Array(service.lyrics.enumerated()), id: \.offset) { i, line in
                                Text(line.text)
                                    .font(.callout)
                                    .foregroundStyle(i == index ? Color.primary : Color.secondary)
                                    .fontWeight(i == index ? .semibold : .regular)
                                    .id(i)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: 220)
                    .onChange(of: index) { _, newValue in
                        guard let newValue else { return }
                        withAnimation(.easeInOut(duration: 0.25)) {
                            proxy.scrollTo(newValue, anchor: .center)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 16).fill(Color(.secondarySystemGroupedBackground)))
    }

    private func formatTime(_ value: Double) -> String {
        guard value.isFinite, value > 0 else { return "0:00" }
        let total = Int(value)
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var service: PlayerService
    @Environment(\.dismiss) private var dismiss

    @State private var addressField = ""
    @State private var baseField = ""
    @State private var tokenField = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("粘贴电脑上的访问地址") {
                    TextField("http://192.168.1.222:8000/?t=xxx", text: $addressField)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    Button("解析并填入") {
                        settings.applyPastedAddress(addressField)
                        baseField = settings.base
                        tokenField = settings.token
                    }
                }

                Section("手动填写") {
                    TextField("服务地址，如 http://192.168.1.222:8000", text: $baseField)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    TextField("访问口令", text: $tokenField)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }

                Section {
                    Button("保存并连接") {
                        settings.base = baseField.trimmingCharacters(in: .whitespacesAndNewlines)
                        settings.token = tokenField.trimmingCharacters(in: .whitespacesAndNewlines)
                        service.start()
                        dismiss()
                    }
                    Button("断开 / 停止后台媒体控制", role: .destructive) {
                        service.stop()
                    }
                }

                Section("说明") {
                    Text("电脑端先运行「启动遥控.bat」，然后把这个地址填进来。锁屏与灵动岛的控制需要 App 保持后台音频在播，不要上滑杀掉。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("设置")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .onAppear {
                baseField = settings.base
                tokenField = settings.token
            }
        }
    }
}
