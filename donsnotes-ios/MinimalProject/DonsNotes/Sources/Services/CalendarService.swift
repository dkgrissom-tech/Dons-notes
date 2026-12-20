import Foundation
import EventKit
import Combine

// MARK: - Calendar Event Option
//
// A lightweight snapshot of one EKEvent for the new-meeting picker.
// Attendees are converted to the app's Attendee model (email-keyed) from the
// event's own participant list. Everything here lives and dies on this
// iPhone: calendar data is never sent to Groq, ElevenLabs, or anywhere else.
// Attendee emails reach the recap email draft only because the user picked
// the event, and the draft is the user's to review and send — exactly like
// attendees typed in by hand.
struct CalendarEventOption: Identifiable {
    let id: String            // EKEvent.eventIdentifier
    let title: String
    let startDate: Date
    let endDate: Date
    let isAllDay: Bool
    let attendees: [Attendee]

    var timeRangeFormatted: String {
        if isAllDay { return "All day" }
        let f = DateFormatter()
        f.dateStyle = .none
        f.timeStyle = .short
        return "\(f.string(from: startDate)) – \(f.string(from: endDate))"
    }
}

// MARK: - Calendar Service
//
// Reads the user's calendar ON THIS IPHONE ONLY, so a new meeting can be
// pre-filled with an event's title and attendees. There is no auto-record,
// no auto-join and no background monitoring: events are fetched only while
// the user is on the new-meeting screen and taps "Match a calendar event".
//
// Deployment target is iOS 17.0, so access is requested the modern way
// (requestFullAccessToEvents) and the only usage string the app needs is
// NSCalendarsFullAccessUsageDescription (see Info.plist).
final class CalendarService: ObservableObject {
    static let shared = CalendarService()

    private let eventStore = EKEventStore()

    @Published private(set) var authorizationStatus: EKAuthorizationStatus

    private init() {
        authorizationStatus = EKEventStore.authorizationStatus(for: .event)
    }

    var hasFullAccess: Bool { authorizationStatus == .fullAccess }

    func refreshAuthorizationStatus() {
        authorizationStatus = EKEventStore.authorizationStatus(for: .event)
    }

    /// iOS 17+ full-access request. Returns true when access was granted.
    @discardableResult
    func requestAccess() async -> Bool {
        do {
            let granted = try await eventStore.requestFullAccessToEvents()
            await MainActor.run { self.refreshAuthorizationStatus() }
            return granted
        } catch {
            await MainActor.run { self.refreshAuthorizationStatus() }
            return false
        }
    }

    /// Events worth offering on the new-meeting screen:
    ///   • anything overlapping "now" — still in progress, or ended within
    ///     the last 30 minutes, or starting within the next 15 minutes, and
    ///   • every remaining event later today.
    /// One predicate over today's bounds plus an end-date filter covers both.
    /// Returns [] unless full access has been granted.
    func candidateEvents(now: Date = Date()) -> [CalendarEventOption] {
        guard hasFullAccess else { return [] }
        let cal = Calendar.current
        let startOfDay = cal.startOfDay(for: now)
        guard let endOfDay = cal.date(byAdding: .day, value: 1, to: startOfDay) else { return [] }
        let predicate = eventStore.predicateForEvents(withStart: startOfDay, end: endOfDay, calendars: nil)
        // An event counts as "overlapping now / still to come" if it has not
        // been over for more than 30 minutes. Today's remaining events all
        // satisfy this automatically.
        let earliestEnd = now.addingTimeInterval(-30 * 60)
        return eventStore.events(matching: predicate)
            .filter { $0.endDate >= earliestEnd }
            .sorted { $0.startDate < $1.startDate }
            .map { event in
                let trimmedTitle = event.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                return CalendarEventOption(
                    id: event.eventIdentifier ?? UUID().uuidString,
                    title: trimmedTitle.isEmpty ? "Untitled Event" : trimmedTitle,
                    startDate: event.startDate,
                    endDate: event.endDate,
                    isAllDay: event.isAllDay,
                    attendees: attendees(from: event)
                )
            }
    }

    /// Converts an event's participants to Attendees.
    /// Skips: the current user, the event organizer (they are the person
    /// running Brioche, not a recap recipient), rooms/resources, and anyone
    /// whose participant address is not a usable email — Attendee is keyed by
    /// email and the recap draft's To: line needs a real address.
    private func attendees(from event: EKEvent) -> [Attendee] {
        guard let participants = event.attendees else { return [] }
        var seen = Set<String>()
        var result: [Attendee] = []
        for participant in participants {
            if participant.isCurrentUser { continue }
            if participant.participantType == .room || participant.participantType == .resource { continue }
            if let organizer = event.organizer,
               organizer.url == participant.url,
               organizer.name == participant.name { continue }
            // EKParticipant carries the address as a mailto: URL; strip the
            // scheme from the absolute string to get the bare address.
            var rawAddress = participant.url.absoluteString
            if rawAddress.lowercased().hasPrefix("mailto:") {
                rawAddress = String(rawAddress.dropFirst("mailto:".count))
            }
            let email = (rawAddress.removingPercentEncoding ?? rawAddress)
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            guard email.contains("@"), email.contains(".") else { continue }
            guard seen.insert(email).inserted else { continue }
            let trimmedName = participant.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let displayName = trimmedName.isEmpty
                ? String(email.split(separator: "@").first ?? "")
                : trimmedName
            result.append(Attendee(email: email, name: displayName))
        }
        return result
    }
}
