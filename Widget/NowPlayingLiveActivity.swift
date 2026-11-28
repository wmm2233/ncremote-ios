import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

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
                        Image(systemName: "music.note")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.pink)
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

struct LockScreenCard: View {
    let context: ActivityViewContext<SongActivityAttributes>

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "music.note")
                    .font(.headline)
                    .foregroundStyle(.pink)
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
