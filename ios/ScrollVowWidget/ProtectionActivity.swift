import ActivityKit
import Foundation

// The Live Activity's data, shared by the app, which starts and updates it,
// and the widget extension, which draws it. Compiled into both targets (see
// tool/xcodeproj/generate.py). Only the kind of protection and its end: never
// a schedule's or vow's name, never what is blocked.
struct ProtectionActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var kind: String
        var until: Date
    }
}
