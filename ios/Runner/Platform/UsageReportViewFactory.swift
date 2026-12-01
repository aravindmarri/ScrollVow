import DeviceActivity
import FamilyControls
import Flutter
import SwiftUI
import UIKit

extension DeviceActivityReport.Context {
    /// Must match the identifier declared by the report extension.
    static let scrollVowTotalActivity = Self("scrollvow.totalActivity")
}

/// Embeds Apple's `DeviceActivityReport` view in the Flutter UI.
///
/// The view is rendered by the sandboxed report extension. The app supplies a
/// filter (which tokens, which days) and receives pixels - never the usage
/// figures themselves. That is Apple's privacy boundary for Screen Time data
/// and the reason ScrollVow shows real usage only inside this view.
final class UsageReportViewFactory: NSObject, FlutterPlatformViewFactory {
    static let viewType = "scrollvow/usage_report"

    func create(
        withFrame frame: CGRect,
        viewIdentifier viewId: Int64,
        arguments args: Any?
    ) -> FlutterPlatformView {
        let requestedDays = (args as? [String: Any])?["days"] as? Int ?? 7
        return UsageReportPlatformView(frame: frame, days: min(max(requestedDays, 1), 30))
    }

    func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol {
        FlutterStandardMessageCodec.sharedInstance()
    }
}

final class UsageReportPlatformView: NSObject, FlutterPlatformView {
    private let container: UIView
    private let host: UIHostingController<AnyView>

    init(frame: CGRect, days: Int) {
        container = UIView(frame: frame)
        container.backgroundColor = .clear
        host = UIHostingController(rootView: UsageReportPlatformView.content(days: days))
        super.init()

        host.view.backgroundColor = .clear
        host.view.frame = container.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.addSubview(host.view)
    }

    func view() -> UIView {
        container
    }

    private static func content(days: Int) -> AnyView {
        let selection = StateDirectory.appGroup().flatMap { SelectionStore(directory: $0).load(slot: SelectionList.mainSlot) }
        guard let selection, !SelectionStore.isEmpty(selection) else {
            return AnyView(
                Text("Choose what to block to see how much time those apps take.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
            )
        }

        let calendar = Calendar.current
        let now = Date()
        let startOfToday = calendar.startOfDay(for: now)
        let start = calendar.date(byAdding: .day, value: -(days - 1), to: startOfToday) ?? startOfToday
        let filter = DeviceActivityFilter(
            segment: .daily(during: DateInterval(start: start, end: now)),
            users: .all,
            devices: .all,
            applications: selection.applicationTokens,
            categories: selection.categoryTokens,
            webDomains: selection.webDomainTokens
        )
        return AnyView(DeviceActivityReport(.scrollVowTotalActivity, filter: filter))
    }
}
