import SwiftUI
import EventKit

// MARK: - Calendar Event Picker
//
// Shown from the new-meeting screen when the user taps "Match a calendar
// event". Lists today's events (still running, just finished, or still to
// come) from CalendarService; tapping one pre-fills the meeting title and
// attendees in RecordingView. Picking is the only thing this view does —
// no auto-record, no auto-join.
//
// Denied / not-yet-granted states are handled here too, so the user always
// gets a calm explanation instead of an empty screen. If access is denied,
// the app works exactly as before (manual title + attendees).
struct CalendarEventPickerView: View {
    @ObservedObject var calendarService = CalendarService.shared
    let onPick: (CalendarEventOption) -> Void

    @Environment(\.dismiss) var dismiss
    @State private var events: [CalendarEventOption] = []

    var body: some View {
        NavigationView {
            ZStack {
                LM.Colors.void.ignoresSafeArea()
                content
            }
            .navigationTitle("Match a Calendar Event")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") { dismiss() }
                        .foregroundColor(LM.Colors.textSecondary)
                }
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            calendarService.refreshAuthorizationStatus()
            reload()
        }
    }

    @ViewBuilder
    private var content: some View {
        switch calendarService.authorizationStatus {
        case .fullAccess:
            if events.isEmpty {
                emptyState(
                    icon: "calendar.badge.exclamationmark",
                    message: "No more events on your calendar today. You can still add the title and attendees by hand."
                )
            } else {
                eventList
            }
        case .notDetermined:
            VStack(spacing: LM.Space.md) {
                emptyState(
                    icon: "calendar.badge.plus",
                    message: "Let Brioche read your calendar — on this iPhone only — and it can pre-fill a meeting's title and attendees from an event you pick. Your calendar is never uploaded."
                )
                LUMENButton(title: "Allow Calendar Access", icon: "calendar", style: .primary) {
                    Task {
                        if await calendarService.requestAccess() {
                            reload()
                        }
                    }
                }
                .padding(.horizontal, LM.Space.md)
            }
        case .writeOnly:
            emptyState(
                icon: "calendar.badge.exclamationmark",
                message: "Calendar is set to add-events-only, which Brioche can't read. Allow full access in Settings → Privacy & Security → Calendars to pre-fill meetings from your events — or just add the title and attendees by hand."
            )
        default:
            emptyState(
                icon: "calendar.badge.exclamationmark",
                message: "Calendar access is off, so Brioche can't pre-fill this meeting. Everything works as before — add the title and attendees by hand. To turn it on: Settings → Privacy & Security → Calendars → Brioche."
            )
        }
    }

    private var eventList: some View {
        ScrollView {
            VStack(spacing: 2) {
                ForEach(events) { option in
                    Button {
                        onPick(option)
                        dismiss()
                    } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(option.title)
                                    .font(LM.Fonts.text(14, weight: .medium))
                                    .foregroundColor(LM.Colors.textPrimary)
                                    .multilineTextAlignment(.leading)
                                Text(option.timeRangeFormatted)
                                    .font(LM.Fonts.mono(11))
                                    .foregroundColor(LM.Colors.cyan)
                                if !option.attendees.isEmpty {
                                    Text(option.attendees.map { $0.name }.joined(separator: ", "))
                                        .font(LM.Fonts.text(11))
                                        .foregroundColor(LM.Colors.textTertiary)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                }
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(LM.Fonts.text(11))
                                .foregroundColor(LM.Colors.textTertiary)
                        }
                        .padding(.horizontal, LM.Space.md)
                        .padding(.vertical, 12)
                        .background(LM.Colors.surface)
                        .contentShape(Rectangle())
                    }
                }
            }
            .cornerRadius(LM.Radius.md)
            .overlay(RoundedRectangle(cornerRadius: LM.Radius.md).stroke(LM.Colors.borderDim, lineWidth: 1))
            .padding(.horizontal, LM.Space.md)
            .padding(.top, LM.Space.md)
        }
    }

    private func emptyState(icon: String, message: String) -> some View {
        VStack(spacing: LM.Space.md) {
            Image(systemName: icon)
                .font(LM.Fonts.text(34))
                .foregroundColor(LM.Colors.textTertiary)
            Text(message)
                .font(LM.Fonts.text(13))
                .foregroundColor(LM.Colors.textSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, LM.Space.xl)
        }
        .padding(.top, LM.Space.xxl)
        .frame(maxWidth: .infinity)
    }

    private func reload() {
        events = calendarService.candidateEvents()
    }
}
