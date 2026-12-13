import SwiftUI

struct ProfileView: View {
    @ObservedObject var profileService = ProfileService.shared
    @ObservedObject var subscriptionService = SubscriptionService.shared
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
                let text = "I've been using Brioche to record meetings and get AI recaps on my iPhone. Try it free: https://testflight.apple.com/join/5YckE6M7"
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

    // MARK: - Actions
    private func shareCode() {
        // iOS 18 crash-proof: show via SwiftUI sheet instead of presenting on rootViewController
        isShowingShareSheet = true
    }
}
