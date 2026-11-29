import ActivityKit
import AppIntents
import SwiftUI
import UIKit
import WidgetKit

extension ActivityViewContext where Attributes == SongActivityAttributes {
    var coverImage: UIImage? {
        guard !state.coverB64.isEmpty, let data = Data(base64Encoded: state.coverB64) else { return nil }
        return UIImage(data: data)
    }
}

struct NowPlayingLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: SongActivityAttributes.self) { context in
            LockScreenCard(context: context)
                .padding(14)
                .activityBackgroundTint(Color.black.opacity(0.35))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 8) {
                        CoverThumb(context: context, size: 34)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(context.state.title)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                            Text(context.state.artist)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(timeText(context))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 8) {
                        if !context.state.lyric.isEmpty {
                            Text(context.state.lyric)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        ProgressView(timerInterval: interval(context), countsDown: false)
                            .progressViewStyle(.linear)
                            .tint(.pink)
                        HStack(spacing: 24) {
                            Button(intent: PreviousTrackIntent(base: context.attributes.base,
                                                               token: context.attributes.token)) {
                                Image(systemName: "backward.fill")
                            }
                            Button(intent: PlayPauseIntent(base: context.attributes.base,
                                                          token: context.attributes.token)) {
                                Image(systemName: context.state.isPlaying ? "pause.fill" : "play.fill")
                            }
                            Button(intent: NextTrackIntent(base: context.attributes.base,
                                                          token: context.attributes.token)) {
                                Image(systemName: "forward.fill")
                            }
                        }
                        .buttonStyle(.plain)
                        .font(.callout)
                    }
                }
            } compactLeading: {
                Image(systemName: "music.note")
                    .foregroundStyle(.pink)
            } compactTrailing: {
                Text(shortTime(context))
                    .font(.caption2.monospacedDigit())
            } minimal: {
                Image(systemName: "music.note")
                    .foregroundStyle(.pink)
            }
        }
    }

    private func interval(_ context: ActivityViewContext<SongActivityAttributes>) -> ClosedRange<Date> {
        let start = context.state.updatedAt.addingTimeInterval(-context.state.elapsed)
        let end = start.addingTimeInterval(max(context.state.duration, 60))
        return start...max(start.addingTimeInterval(1), end)
    }

    private func timeText(_ context: ActivityViewContext<SongActivityAttributes>) -> String {
        "\(short(context.state.elapsed)) / \(short(context.state.duration))"
    }

    private func shortTime(_ context: ActivityViewContext<SongActivityAttributes>) -> String {
        short(context.state.elapsed)
    }

    private func short(_ value: Double) -> String {
        guard value.isFinite, value > 0 else { return "0:00" }
        let total = Int(value)
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

struct CoverThumb: View {
    let context: ActivityViewContext<SongActivityAttributes>
    let size: CGFloat

    var body: some View {
        Group {
            if let img = context.coverImage {
                Image(uiImage: img).resizable().scaledToFill()
            } else {
                ZStack {
                    LinearGradient(colors: [.pink.opacity(0.85), .purple.opacity(0.7)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: "music.note")
                        .font(.system(size: size * 0.4, weight: .semibold))
                        .foregroundStyle(.white)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size > 28 ? 8 : 5, style: .continuous))
    }
}

struct LockScreenCard: View {
    let context: ActivityViewContext<SongActivityAttributes>

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                CoverThumb(context: context, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(context.state.title)
                        .font(.headline)
                        .lineLimit(1)
                    Text(context.state.artist)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
            }
            if !context.state.lyric.isEmpty {
                Text(context.state.lyric)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            ProgressView(timerInterval: {
                let start = context.state.updatedAt.addingTimeInterval(-context.state.elapsed)
                let end = start.addingTimeInterval(max(context.state.duration, 60))
                return start...max(start.addingTimeInterval(1), end)
            }(), countsDown: false)
            .progressViewStyle(.linear)
            .tint(.pink)
            HStack(spacing: 28) {
                Button(intent: PreviousTrackIntent(base: context.attributes.base,
                                                   token: context.attributes.token)) {
                    Image(systemName: "backward.fill")
                }
                Button(intent: PlayPauseIntent(base: context.attributes.base,
                                               token: context.attributes.token)) {
                    Image(systemName: context.state.isPlaying ? "pause.fill" : "play.fill")
                        .font(.title3)
                }
                Button(intent: NextTrackIntent(base: context.attributes.base,
                                               token: context.attributes.token)) {
                    Image(systemName: "forward.fill")
                }
            }
            .buttonStyle(.plain)
            .font(.callout)
        }
    }
}

@main
struct NCRemoteWidgetBundle: WidgetBundle {
    var body: some Widget {
        NowPlayingLiveActivity()
    }
}
