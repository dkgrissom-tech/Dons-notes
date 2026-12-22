import SwiftUI
import EventKit
import UIKit

struct ProfileView: View {
    @ObservedObject var profileService = ProfileService.shared
    @ObservedObject var subscriptionService = SubscriptionService.shared
    @ObservedObject var boardroomSettings = BoardroomSettings.shared
    @ObservedObject var campusSettings = CampusSettings.shared
    @ObservedObject var calendarService = CalendarService.shared
    @State private var name: String = ""
    @State private var isShowingPricing = false
    @State private var isShowingShareSheet = false
    @State private var todayChat: Int = 0
    @State private var todayTrans: Int = 0
    @State private var monthTokens: Int = 0
    @State private var monthCost: Double = 0
    @State private var avgCostPerMeeting: Double? = nil
    @Environment(\.dismiss) var dismiss

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("User Information")) {
                    TextField("Display Name", text: $name)
                }

                // MARK: - Boardroom Mode
                Section(header: Text("Boardroom Mode"),
                        footer: Text("Brioche never speaks aloud — mid-meeting answers appear on screen only, and the recording screen switches to a small, discreet indicator. You can also switch this on the recording screen.")) {
                    Toggle("Boardroom (silent) mode", isOn: $boardroomSettings.isEnabled)
                }

                // MARK: - Campus Mode
                Section(header: Text("Campus Mode"),
                        footer: Text("For lectures and classes. Summaries are written for students — key concepts, definitions, assignments and due dates, exam alerts and study questions — and generated on this iPhone (Apple Intelligence where available). In Campus Mode nothing about your class leaves this phone: no cloud recap and no speaker labels. Check your syllabus or ask your professor before recording a class — rules vary. The spoken announcement is for small study groups, off by default, and Boardroom mode always silences it.")) {
                    Toggle("Campus mode (students)", isOn: $campusSettings.isEnabled)
                    if campusSettings.isEnabled {
                        Toggle("Announce recording aloud (study groups)", isOn: $campusSettings.announceOnStart)
                    }
                }

                // MARK: - Calendar
                Section(header: Text("Calendar"),
                        footer: Text("Your calendar is read on this iPhone only, to title a meeting and pre-fill its attendees. Nothing from your calendar is uploaded.")) {
                    calendarSettingsContent
                }

                // MARK: - Share
                Section(header: Text("Share Brioche")) {
                    Button(action: shareCode) {
                        Label("Tell a friend about Brioche", systemImage: "square.and.arrow.up")
                    }
                }

                // MARK: - Usage
                Section(header: Text("Usage")) {
                    if !subscriptionService.hasPro {
                        HStack {
                            Text("Free meetings this month")
                            Spacer()
                            Text("\(MeetingQuota.shared.usedThisMonth) of \(UsageLimits.freeMeetingsPerMonth)").foregroundColor(.secondary)
                        }
                    }
                    HStack {
                        Text("AI calls today")
                        Spacer()
                        Text("\(todayChat)").foregroundColor(.secondary)
                    }
                    // Internal cost meter — TestFlight/Xcode builds only, never shown in App Store builds.
                    if subscriptionService.isSandboxBuild {
                    HStack {
                        Text("AI tokens this month")
                        Spacer()
                        Text("\(monthTokens.formatted())").foregroundColor(.secondary)
                    }
                    HStack {
                        Text("Est. AI cost this month")
                        Spacer()
                        Text(String(format: "$%.3f", monthCost)).foregroundColor(.secondary)
                    }
                    HStack {
                        Text("Avg. AI cost per meeting")
                        Spacer()
                        Text(avgCostPerMeeting.map { String(format: "$%.4f", $0) } ?? "—").foregroundColor(.secondary)
                    }
                    }
                }

                // MARK: - Subscription
                Section(header: Text("Subscription")) {
                    HStack {
                        Text("Current Plan")
                        Spacer()
                        Text(subscriptionService.currentTier.title)
                            .foregroundColor(.secondary)
                    }

                    Button("View Plans & Pricing") {
                        isShowingPricing = true
                    }
                }

                Section {
                    Button("Save") {
                        profileService.saveName(name)
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .navigationTitle("Profile Settings")
            .onAppear {
                self.name = profileService.userName
                calendarService.refreshAuthorizationStatus()
            }
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Close") {
                        dismiss()
                    }
                }
            }
            .sheet(isPresented: $isShowingPricing) {
                PlansView()
            }
            .sheet(isPresented: $isShowingShareSheet) {
                let text = "I've been using Brioche to record meetings and get AI recaps on my iPhone. Try it free: https://apps.apple.com/app/id6777510925"
                ShareSheet(items: [text])
            }
        }
        .task {
            let counts = await GroqUsageTracker.shared.todayCounts()
            todayChat = counts.chat
            todayTrans = counts.transcription
            let m = await GroqUsageTracker.shared.monthSummary()
            monthTokens = m.tokens
            monthCost = m.costUSD
            avgCostPerMeeting = m.avgCostPerMeeting
        }
    }

    // MARK: - Calendar Settings Content
    // One calm state per authorization status. Denied is not an error — the
    // app works exactly as it did before calendar existed (manual title and
    // attendees); the text just says so and points at the system setting.
    @ViewBuilder
    private var calendarSettingsContent: some View {
        switch calendarService.authorizationStatus {
        case .fullAccess:
            Label("Calendar access is on", systemImage: "calendar.badge.checkmark")
            Text("When you start a meeting, you can pick an event to pre-fill its title and attendees.")
                .font(.footnote)
                .foregroundColor(.secondary)
        case .notDetermined:
            Text("Calendar is off. Turn it on and Brioche can pre-fill a new meeting's title and attendees from an event you pick.")
                .font(.footnote)
                .foregroundColor(.secondary)
            Button("Allow Calendar Access") {
                Task { await calendarService.requestAccess() }
            }
        case .writeOnly:
            Text("Calendar is set to add-events-only, which Brioche can't read. Allow full access to pre-fill meetings from your events.")
                .font(.footnote)
                .foregroundColor(.secondary)
            Button("Allow Full Calendar Access") {
                Task { await calendarService.requestAccess() }
            }
        default:
            Text("Calendar is off, so meetings can't be pre-filled from your events. Everything else works as before — just add the title and attendees by hand. To turn it on later: Settings → Privacy & Security → Calendars → Brioche.")
                .font(.footnote)
                .foregroundColor(.secondary)
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
        }
    }

    // MARK: - Actions
    private func shareCode() {
        // iOS 18 crash-proof: show via SwiftUI sheet instead of presenting on rootViewController
        isShowingShareSheet = true
    }
}
