import EventKit
import Foundation

/// Reads calendars and their events for LifeSync, only while the app runs.
///
/// Read only: ScrollVow never writes to a calendar. Nothing read here is kept
/// by the native side, logged or put in the diagnostics file. The Flutter side
/// shows it and turns what the user chooses into ordinary policy changes,
/// which the strict-mode engine judges like any other. A calendar change
/// therefore never alters protection on its own.
@MainActor
final class CalendarReader {
    /// The furthest ahead LifeSync reads.
    static let maxDays = 14

    /// The most occurrences returned at once.
    static let maxEvents = 300

    enum Access: String {
        case notDetermined, restricted, denied, fullAccess, writeOnly
    }

    struct Calendar {
        var id: String
        var title: String
        var source: String
    }

    struct Occurrence {
        var key: String
        var calendarId: String
        var title: String
        var start: Date
        var end: Date
        var isAllDay: Bool
        var isRecurring: Bool
    }

    private let store = EKEventStore()

    func access() -> Access {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .notDetermined: return .notDetermined
        case .restricted: return .restricted
        case .denied: return .denied
        case .fullAccess: return .fullAccess
        case .writeOnly: return .writeOnly
        // `.authorized` is not reported to apps built for iOS 17 and later,
        // which is the oldest system ScrollVow runs on.
        default: return .denied
        }
    }

    /// Asks once; iOS shows its own prompt only while the status is not yet
    /// determined. A refusal is reported as the status, not as an error.
    func requestAccess() async -> Access {
        do {
            _ = try await store.requestFullAccessToEvents()
        } catch {
            return access()
        }
        return access()
    }

    func calendars() -> [Calendar] {
        guard access() == .fullAccess else { return [] }
        return store.calendars(for: .event)
            .map { Calendar(id: $0.calendarIdentifier, title: $0.title, source: $0.source?.title ?? "") }
            .sorted { ($0.source, $0.title) < ($1.source, $1.title) }
    }

    func occurrences(calendarIds: [String], from start: Date, days: Int) -> [Occurrence] {
        guard access() == .fullAccess, !calendarIds.isEmpty else { return [] }
        let wanted = Set(calendarIds)
        let calendars = store.calendars(for: .event).filter { wanted.contains($0.calendarIdentifier) }
        guard !calendars.isEmpty else { return [] }
        let span = min(max(days, 1), Self.maxDays)
        guard let end = Foundation.Calendar.current.date(byAdding: .day, value: span, to: start) else {
            return []
        }
        // Repeating events come back as one event per occurrence.
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: calendars)
        return store.events(matching: predicate)
            .filter { $0.status != .canceled }
            .sorted { $0.startDate < $1.startDate }
            .prefix(Self.maxEvents)
            .map { event in
                let identifier = event.eventIdentifier ?? event.calendarItemIdentifier
                return Occurrence(
                    key: "\(identifier)@\(Int(event.startDate.timeIntervalSince1970))",
                    calendarId: event.calendar?.calendarIdentifier ?? "",
                    title: event.title ?? "",
                    start: event.startDate,
                    end: event.endDate,
                    isAllDay: event.isAllDay,
                    isRecurring: event.hasRecurrenceRules
                )
            }
    }
}
