import Foundation

// MARK: - Launch pricing (Dec 2026)
//   Free      — 2 meetings / calendar month
//   Pro       — $9.99/mo (ora_pro_monthly_999) or $59.99/yr (ora_pro_annual_5999)
//               7-day free trial on ANNUAL only
//   Lifetime  — $149 one-time founding price (ora_lifetime_149)
//
// Feature lists below must only name things that are built and shipping.
// Calendar integration and Boardroom silent mode are NOT built — do not list them.

enum SubscriptionTier: String, CaseIterable, Identifiable {
    case free
    case pro
    case lifetime

    var id: String { self.rawValue }

    var title: String {
        switch self {
        case .free:     return "Free"
        case .pro:      return "Brioche Pro"
        case .lifetime: return "Lifetime"
        }
    }

    /// Fallback display price when StoreKit products haven't loaded.
    var price: String {
        switch self {
        case .free:     return "$0"
        case .pro:      return "$9.99/mo"
        case .lifetime: return "$149"
        }
    }

    var badge: String? {
        switch self {
        case .pro:      return "POPULAR"
        case .lifetime: return "FOUNDING"
        default:        return nil
        }
    }

    var features: [String] {
        switch self {
        case .free:
            return [
                "\(UsageLimits.freeMeetingsPerMonth) meetings per month",
                "Live transcript",
                "AI recap & action items — draft ready to send",
                "Speaker-labeled transcript",
                "Meetings stay on your device"
            ]
        case .pro:
            return [
                "Everything in Free",
                "Unlimited meetings",
                "Ask Brioche: live Q&A during meetings",
                "Ask Brioche across all your meetings"
            ]
        case .lifetime:
            return [
                "Everything in Brioche Pro",
                "One-time payment — no subscription",
                "Founding price for early supporters"
            ]
        }
    }

    var isHighlighted: Bool { self == .pro }
}

// MARK: - Free plan meter
enum UsageLimits {
    static let freeMeetingsPerMonth = 2
}

/// Counts meetings started this calendar month (local time) for the free plan.
/// Counted at recording start so a stopped/abandoned recording still counts once.
final class MeetingQuota {
    static let shared = MeetingQuota()
    private let monthKey = "quota_month"
    private let countKey = "quota_meetings_this_month"
    private init() {}

    private var currentMonth: String {
        let c = Calendar.current.dateComponents([.year, .month], from: Date())
        return "\(c.year ?? 0)-\(c.month ?? 0)"
    }

    private func rollIfNeeded() {
        let d = UserDefaults.standard
        if d.string(forKey: monthKey) != currentMonth {
            d.set(currentMonth, forKey: monthKey)
            d.set(0, forKey: countKey)
        }
    }

    var usedThisMonth: Int {
        rollIfNeeded()
        return UserDefaults.standard.integer(forKey: countKey)
    }

    var remainingFree: Int { max(0, UsageLimits.freeMeetingsPerMonth - usedThisMonth) }

    func recordMeetingStarted() {
        rollIfNeeded()
        UserDefaults.standard.set(usedThisMonth + 1, forKey: countKey)
    }
}
