// Voice reminders (docs/adr/0026-voice-reminders.md): "Remind me to call Sam at 5" on the watch
// becomes a reminder in the iPhone's Reminders app, in the default list, with an alert at that
// time. iOS shows the alert, and Garmin Connect mirrors it to the watch like any notification.
// Apple's EventKit (iOS 17+): requestFullAccessToReminders, EKReminder, EKAlarm.
import EventKit
import UIKit

@MainActor
final class Reminders: ObservableObject {
    static let shared = Reminders()

    enum Outcome {
        case added
        case notAllowed                 // the user hasn't allowed Reminders (or said no)
        case failed(String)
    }

    private let store = EKEventStore()
    @Published private(set) var status = EKEventStore.authorizationStatus(for: .reminder)

    var allowed: Bool { status == .fullAccess }
    var notAsked: Bool { status == .notDetermined }
    var statusText: String {
        switch status {
        case .fullAccess: return "Allowed"
        case .notDetermined: return "Not asked yet"
        case .denied, .restricted: return "Not allowed. Turn it on in iPhone Settings → AgentFlow → Reminders."
        default: return "Not allowed"
        }
    }

    /// Shows Apple's prompt. Only works while the app is on screen.
    @discardableResult
    func requestAccess() async -> Bool {
        let ok = (try? await store.requestFullAccessToReminders()) ?? false
        status = EKEventStore.authorizationStatus(for: .reminder)
        return ok
    }

    func refresh() { status = EKEventStore.authorizationStatus(for: .reminder) }

    /// Adds the reminder. With a time it also gets an alert then; without one it just goes on the list.
    func add(title: String, due: Date?, notes: String?) async -> Outcome {
        refresh()
        if status == .notDetermined && UIApplication.shared.applicationState == .active {
            await requestAccess()
        }
        guard allowed else { return .notAllowed }
        guard let list = store.defaultCalendarForNewReminders() else {
            return .failed("No Reminders list to add to. Open the Reminders app once.")
        }
        let r = EKReminder(eventStore: store)
        r.calendar = list
        r.title = title
        r.notes = notes
        if let due {
            r.dueDateComponents = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: due)
            r.addAlarm(EKAlarm(absoluteDate: due))
        }
        do {
            try store.save(r, commit: true)
            return .added
        } catch {
            return .failed("Couldn't add the reminder: \(error.localizedDescription)")
        }
    }
}
