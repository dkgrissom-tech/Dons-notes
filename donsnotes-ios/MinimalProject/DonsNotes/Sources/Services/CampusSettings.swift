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
///   • Recording is announced aloud when the session starts (consent),
///     unless Boardroom mode is on (Boardroom's never-speak rule wins).
/// Available to ALL users, like Boardroom and Calendar.
final class CampusSettings: ObservableObject {
    static let shared = CampusSettings()

    @Published var isEnabled: Bool {
        didSet { UserDefaults.standard.set(isEnabled, forKey: Self.defaultsKey) }
    }

    private static let defaultsKey = "campus_mode_enabled"

    private init() {
        isEnabled = UserDefaults.standard.bool(forKey: Self.defaultsKey)
    }
}
