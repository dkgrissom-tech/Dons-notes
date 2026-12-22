import Foundation
import Combine

/// Campus Mode — one shared flag, persisted in UserDefaults, observed by
/// RecordingView (recap routing + consent announcement), LUMENService
/// (on-device Q&A) and ProfileView (the toggle), so all stay in sync.
///
/// When Campus Mode is ON:
///   • The end-of-session summary is a STUDENT study summary (key concepts,
///     definitions, assignments & due dates, exam alerts, study questions),
///     generated entirely ON this iPhone — see OnDeviceRecapService.
///   • Nothing about the class leaves the phone: no Groq recap, no Groq
///     speaker diarization, no cloud Q&A.
///   • A spoken recording announcement is available but OPT-IN and OFF by
///     default — meant for small study groups, never a lecture hall. No law
///     requires an app to announce itself; consent law is about consent,
///     and in one-party-consent states the student's own consent suffices.
///     Boardroom mode suppresses the announcement entirely.
/// Available to ALL users, like Boardroom and Calendar.
final class CampusSettings: ObservableObject {
    static let shared = CampusSettings()

    @Published var isEnabled: Bool {
        didSet { UserDefaults.standard.set(isEnabled, forKey: Self.defaultsKey) }
    }

    /// Spoken "this session is being recorded" announcement at start.
    /// Default OFF (lecture halls); intended for small study groups.
    @Published var announceOnStart: Bool {
        didSet { UserDefaults.standard.set(announceOnStart, forKey: Self.announceKey) }
    }

    private static let defaultsKey = "campus_mode_enabled"
    private static let announceKey = "campus_announce_on_start"

    private init() {
        isEnabled = UserDefaults.standard.bool(forKey: Self.defaultsKey)
        announceOnStart = UserDefaults.standard.bool(forKey: Self.announceKey)
    }
}
