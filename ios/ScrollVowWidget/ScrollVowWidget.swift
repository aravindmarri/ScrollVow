import ActivityKit
import SwiftUI
import WidgetKit

// Home Screen and Lock Screen widgets.
//
// They read the policy from the App Group, never write it, and work it out
// with the same evaluator that enforces (`WidgetSnapshot`). Only the kind of
// protection is shown, never a schedule's or vow's own name: a Lock Screen is
// visible to anyone nearby. Tapping a widget opens ScrollVow.
//
// The same extension draws the Live Activity the app starts while a window
// that ends within eight hours is on (`LiveActivityController`).

@main
struct ScrollVowWidgets: WidgetBundle {
    var body: some Widget {
        ProtectionWidget()
        ProtectionLiveActivity()
    }
}

struct ProtectionEntry: TimelineEntry {
    var date: Date
    var snapshot: WidgetSnapshot
}

struct ProtectionProvider: TimelineProvider {
    func placeholder(in context: Context) -> ProtectionEntry {
        let now = Date()
        return ProtectionEntry(
            date: now,
            snapshot: WidgetSnapshot(date: now, state: .protected(kind: "Office hours", until: now.addingTimeInterval(3 * 3600)))
        )
    }

    func getSnapshot(in context: Context, completion: @escaping (ProtectionEntry) -> Void) {
        if context.isPreview {
            completion(placeholder(in: context))
            return
        }
        let now = Date()
        completion(ProtectionEntry(date: now, snapshot: WidgetSnapshot.make(policy: Self.policy(), at: now, timeZone: .current)))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ProtectionEntry>) -> Void) {
        let now = Date()
        let snapshots = WidgetSnapshot.timeline(policy: Self.policy(), from: now, timeZone: .current)
        let entries = snapshots.map { ProtectionEntry(date: $0.date, snapshot: $0) }
        // Read again within the hour anyway: the app also asks for a reload
        // after every change, but a change applied by the monitor extension
        // at a boundary does not.
        let refresh = min(entries.last?.date.addingTimeInterval(60) ?? now, now.addingTimeInterval(3600))
        completion(Timeline(entries: entries, policy: .after(max(refresh, now.addingTimeInterval(60)))))
    }

    private static func policy() -> PolicyDocument? {
        guard let directory = StateDirectory.appGroup() else { return nil }
        if case .loaded(let policy, _) = PolicyStore(directory: directory).load() {
            return policy
        }
        return nil
    }
}

struct ProtectionWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ScrollVowProtection", provider: ProtectionProvider()) { entry in
            ProtectionWidgetView(entry: entry)
        }
        .configurationDisplayName("Protection")
        .description("Whether ScrollVow protects you now, and until when.")
        .supportedFamilies([.systemSmall, .accessoryRectangular, .accessoryCircular, .accessoryInline])
    }
}

private let copper = Color(red: 201.0 / 255.0, green: 139.0 / 255.0, blue: 99.0 / 255.0)
private let obsidian = Color(red: 16.0 / 255.0, green: 17.0 / 255.0, blue: 20.0 / 255.0)

struct ProtectionWidgetView: View {
    @Environment(\.widgetFamily) private var family
    var entry: ProtectionEntry

    private var isProtected: Bool {
        if case .protected = entry.snapshot.state { return true }
        return false
    }

    private var symbol: String {
        switch entry.snapshot.state {
        case .notSetUp: return "exclamationmark.shield"
        case .protected: return "lock.shield.fill"
        case .free: return "shield"
        }
    }

    private var title: String {
        switch entry.snapshot.state {
        case .notSetUp: return "Not set up"
        case .protected(let kind, _): return kind
        case .free: return "Free"
        }
    }

    /// "until 17:00", "from 23:00", or a short explanation.
    private var detail: String {
        switch entry.snapshot.state {
        case .notSetUp:
            return "Open ScrollVow"
        case .protected(_, let until):
            guard let until else { return "around the clock" }
            return "until \(until.formatted(date: .omitted, time: .shortened))"
        case .free(let next, let kind):
            guard let next else { return "nothing scheduled" }
            let time = next.formatted(date: .omitted, time: .shortened)
            return kind.map { "\($0) at \(time)" } ?? "next at \(time)"
        }
    }

    var body: some View {
        content
            .containerBackground(for: .widget) {
                if family == .systemSmall { obsidian } else { Color.clear }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(isProtected ? "Protected, \(title), \(detail)" : "\(title), \(detail)")
    }

    @ViewBuilder
    private var content: some View {
        switch family {
        case .accessoryInline:
            Label("\(title) \(detail)", systemImage: symbol)
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: symbol).font(.title2)
            }
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 2) {
                Label("ScrollVow", systemImage: symbol).font(.caption2)
                Text(title).font(.headline).widgetAccentable()
                Text(detail).font(.caption)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        default:
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: symbol)
                    .font(.title2)
                    .foregroundStyle(isProtected ? copper : Color.white.opacity(0.7))
                Spacer(minLength: 0)
                Text(isProtected ? "Protected" : "ScrollVow")
                    .font(.caption)
                    .foregroundStyle(Color.white.opacity(0.7))
                Text(title)
                    .font(.headline)
                    .foregroundStyle(Color.white)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(Color.white.opacity(0.85))
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }
}

// MARK: - Live Activity

struct ProtectionLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ProtectionActivityAttributes.self) { context in
            ProtectionActivityView(state: context.state, isStale: context.isStale)
                .activityBackgroundTint(obsidian)
                .activitySystemActionForegroundColor(copper)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(context.state.kind, systemImage: "lock.shield.fill")
                        .font(.headline)
                        .foregroundStyle(copper)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Countdown(until: context.state.until)
                        .font(.title3.monospacedDigit())
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Text(verbatim: context.isStale ? "Ended. Open ScrollVow to see what is next." : "Protected until \(ProtectionLiveActivity.time(context.state.until))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } compactLeading: {
                Image(systemName: "lock.shield.fill").foregroundStyle(copper)
            } compactTrailing: {
                Countdown(until: context.state.until)
                    .monospacedDigit()
                    .frame(maxWidth: 56)
            } minimal: {
                Image(systemName: "lock.shield.fill").foregroundStyle(copper)
            }
        }
    }

    static func time(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }
}

/// Time left, counting down without the app running. Never given a range
/// that ends before it starts.
private struct Countdown: View {
    var until: Date

    var body: some View {
        let start = min(Date(), until)
        Text(timerInterval: start...until, countsDown: true)
            .multilineTextAlignment(.trailing)
    }
}

private struct ProtectionActivityView: View {
    var state: ProtectionActivityAttributes.ContentState
    var isStale: Bool

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: isStale ? "shield" : "lock.shield.fill")
                .font(.title2)
                .foregroundStyle(copper)
            VStack(alignment: .leading, spacing: 2) {
                Text(isStale ? "ScrollVow" : "Protected")
                    .font(.caption)
                    .foregroundStyle(Color.white.opacity(0.7))
                Text(state.kind)
                    .font(.headline)
                    .foregroundStyle(.white)
                Text(verbatim: isStale ? "Ended at \(ProtectionLiveActivity.time(state.until))" : "until \(ProtectionLiveActivity.time(state.until))")
                    .font(.caption)
                    .foregroundStyle(Color.white.opacity(0.7))
            }
            Spacer(minLength: 0)
            if !isStale {
                Countdown(until: state.until)
                    .font(.title2.monospacedDigit())
                    .foregroundStyle(.white)
            }
        }
        .padding()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isStale
            ? "\(state.kind) ended at \(ProtectionLiveActivity.time(state.until))"
            : "Protected, \(state.kind), until \(ProtectionLiveActivity.time(state.until))")
    }
}
