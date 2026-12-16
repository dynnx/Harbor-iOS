import ActivityKit
import SwiftUI
import WidgetKit

/// One followed game on the lock screen and in the Dynamic Island.
struct SportsGameLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: SportsGameAttributes.self) { context in
            LockScreenScore(context: context)
                .activityBackgroundTint(WidgetPalette.canvas)
                .activitySystemActionForegroundColor(WidgetPalette.ink)
        } dynamicIsland: { context in
            let s = context.state, a = context.attributes
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 8) {
                        TeamBadge(abbr: a.away.abbr, color: a.away.color, size: 36)
                        Text(s.awayScore).font(.system(size: 26, weight: .heavy, design: .rounded))
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    HStack(spacing: 8) {
                        Text(s.homeScore).font(.system(size: 26, weight: .heavy, design: .rounded))
                        TeamBadge(abbr: a.home.abbr, color: a.home.color, size: 36)
                    }
                }
                DynamicIslandExpandedRegion(.center) {
                    StatusLine(state: s).font(.system(size: 13, weight: .semibold))
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Text("\(a.away.name) at \(a.home.name)").font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                }
            } compactLeading: {
                HStack(spacing: 4) {
                    TeamBadge(abbr: a.away.abbr, color: a.away.color, size: 20)
                    Text(s.awayScore).font(.system(size: 14, weight: .bold, design: .rounded))
                }
            } compactTrailing: {
                HStack(spacing: 4) {
                    Text(s.homeScore).font(.system(size: 14, weight: .bold, design: .rounded))
                    TeamBadge(abbr: a.home.abbr, color: a.home.color, size: 20)
                }
            } minimal: {
                Text(s.state == "pre" ? a.home.abbr : "\(s.awayScore)-\(s.homeScore)").font(.system(size: 11, weight: .bold, design: .rounded))
            }
        }
    }
}

private struct StatusLine: View {
    let state: SportsGameAttributes.ContentState

    var body: some View {
        if state.state == "in" {
            HStack(spacing: 4) {
                Circle().fill(WidgetPalette.live).frame(width: 6, height: 6)
                Text(state.detail).lineLimit(1)
            }
            .foregroundStyle(WidgetPalette.live)
        } else if state.state == "pre", let start = state.start, start > .now {
            Text(start, style: .timer).foregroundStyle(WidgetPalette.gold).monospacedDigit()
        } else {
            Text(state.detail).foregroundStyle(WidgetPalette.muted).lineLimit(1)
        }
    }
}

private struct LockScreenScore: View {
    let context: ActivityViewContext<SportsGameAttributes>

    var body: some View {
        let s = context.state, a = context.attributes
        VStack(spacing: 8) {
            HStack {
                Text(a.league).font(.system(size: 12, weight: .bold)).foregroundStyle(WidgetPalette.muted)
                Spacer()
                StatusLine(state: s).font(.system(size: 13, weight: .semibold))
            }
            HStack(spacing: 12) {
                team(a.away, score: s.awayScore, leading: true, show: s.state != "pre")
                Text("–").font(.system(size: 22, weight: .bold)).foregroundStyle(WidgetPalette.muted)
                team(a.home, score: s.homeScore, leading: false, show: s.state != "pre")
            }
            if context.isStale {
                Text("Open Harbor to bring the score up to date").font(.system(size: 11)).foregroundStyle(WidgetPalette.muted)
            }
        }
        .padding(14)
        .foregroundStyle(WidgetPalette.ink)
    }

    private func team(_ side: SportsGameAttributes.Side, score: String, leading: Bool, show: Bool) -> some View {
        HStack(spacing: 10) {
            if !leading, show { Text(score).font(.system(size: 30, weight: .heavy, design: .rounded)).monospacedDigit() }
            if !leading { Spacer(minLength: 0) }
            VStack(spacing: 3) {
                TeamBadge(abbr: side.abbr, color: side.color, size: 40)
                Text(side.name).font(.system(size: 11, weight: .medium)).lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: 90)
            }
            if leading { Spacer(minLength: 0) }
            if leading, show { Text(score).font(.system(size: 30, weight: .heavy, design: .rounded)).monospacedDigit() }
        }
        .frame(maxWidth: .infinity)
    }
}
