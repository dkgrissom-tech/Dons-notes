import Foundation
import Combine

// MARK: - Boardroom (Silent) Mode Settings
//
// Boardroom mode makes Brioche discreet in a room full of people:
//   • Mid-meeting Q&A answers are NEVER spoken aloud — no speech synthesis at all.
//     The answer appears as the on-screen text card (LUMENResponseOverlay) instead.
//   • Any other spoken output (the "Yes." wake acknowledgement, the "I'm on it."
//     ack) is suppressed too — every TTS entry point in LUMENService funnels
//     through one gate that checks this flag.
//   • The recording screen swaps the large animated orb for a small, dim
//     recording indicator (see RecordingView.discreetRecordingCluster).
//
// The wake-word listener itself is untouched: Brioche still hears "Brioche"
// and still answers — silently, on screen.
//
// The flag is a plain UserDefaults bool, persisted across launches, shared by
// LUMENService (speech gate), RecordingView (quick toggle + discreet UI) and
// ProfileView (Settings toggle). Available to ALL users, free and Pro alike —
// it is a discretion feature, not a premium extra, so SubscriptionService is
// never consulted for it.
final class BoardroomSettings: ObservableObject {
    static let shared = BoardroomSettings()

    private let storageKey = "boardroom_mode_enabled"

    @Published var isEnabled: Bool {
        didSet { UserDefaults.standard.set(isEnabled, forKey: storageKey) }
    }

    private init() {
        isEnabled = UserDefaults.standard.bool(forKey: storageKey)
    }

    func setEnabled(_ enabled: Bool) {
        isEnabled = enabled
    }

    func toggle() {
        isEnabled.toggle()
    }
}
