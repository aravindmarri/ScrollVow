import DeviceActivity
import SwiftUI

// The Device Activity report extension.
//
// Apple only exposes real usage figures inside this extension. It runs in a
// sandbox that can render a view and nothing else: it cannot write to the App
// Group, cannot reach the network, and cannot hand numbers back to the app.
// The Flutter UI therefore embeds the *rendered view* (see
// UsageReportViewFactory in the Runner target) and never sees the data. That
// boundary is Apple's privacy design, and ScrollVow does not try to get
// around it.

extension DeviceActivityReport.Context {
    /// Must match the identifier used by the Runner target.
    static let scrollVowTotalActivity = Self("scrollvow.totalActivity")
}

@main
struct ScrollVowReportExtension: DeviceActivityReportExtension {
    var body: some DeviceActivityReportScene {
        TotalActivityReport { summary in
            TotalActivityView(summary: summary)
        }
    }
}

/// What the view needs, already formatted.
struct UsageSummary {
    var totalText: String
    var averageText: String
    var hasData: Bool
}

struct TotalActivityReport: DeviceActivityReportScene {
    let context: DeviceActivityReport.Context = .scrollVowTotalActivity
    let content: (UsageSummary) -> TotalActivityView

    func makeConfiguration(representing data: DeviceActivityResults<DeviceActivityData>) async -> UsageSummary {
        var total: TimeInterval = 0
        var segments = 0
        for await deviceData in data {
            for await segment in deviceData.activitySegments {
                total += segment.totalActivityDuration
                segments += 1
            }
        }

        guard segments > 0, total > 0 else {
            return UsageSummary(totalText: "No activity", averageText: "", hasData: false)
        }

        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.hour, .minute]
        formatter.unitsStyle = .abbreviated
        formatter.zeroFormattingBehavior = .dropAll

        let totalText = formatter.string(from: total) ?? "No activity"
        let averageText = formatter.string(from: total / Double(segments)).map { "\($0) per day on average" } ?? ""
        return UsageSummary(totalText: totalText, averageText: averageText, hasData: true)
    }
}

struct TotalActivityView: View {
    let summary: UsageSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Time in your blocked apps and sites")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Text(summary.totalText)
                .font(.system(.largeTitle, design: .rounded).weight(.semibold))
                .foregroundStyle(.primary)
                .minimumScaleFactor(0.6)
                .lineLimit(1)
            if summary.hasData, !summary.averageText.isEmpty {
                Text(summary.averageText)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Text("Measured by iOS Screen Time for the selected period.")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .accessibilityElement(children: .combine)
    }
}
