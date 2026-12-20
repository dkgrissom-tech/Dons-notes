import Foundation

/// On-device Groq usage + cost meter. Nothing here is sent anywhere.
/// - Daily call counters (reset at local midnight)
/// - Monthly token + $ totals (reset on calendar month)
/// - Per-meeting cost: tokens spent between markMeetingStart() and finishMeeting()
///   (covers live Q&A during the meeting + summary + speaker labels).
actor GroqUsageTracker {
    static let shared = GroqUsageTracker()

    private let chatKey = "groq_chat_calls_today"
    private let transcriptionKey = "groq_transcription_calls_today"
    private let dateKey = "groq_usage_date"

    private let monthKey = "groq_usage_month"
    private let monthInKey = "groq_month_prompt_tokens"
    private let monthOutKey = "groq_month_completion_tokens"
    private let monthMeetingsKey = "groq_month_meetings"
    private let monthMeetingCostKey = "groq_month_meeting_cost"
    private let lastMeetingCostKey = "groq_last_meeting_cost"

    private var meetingStartCost: Double? = nil
    private var d: UserDefaults { .standard }

    private func resetIfNewDay() {
        let today = ISO8601DateFormatter.dateOnly.string(from: Date())
        if d.string(forKey: dateKey) != today {
            d.set(today, forKey: dateKey)
            d.set(0, forKey: chatKey)
            d.set(0, forKey: transcriptionKey)
        }
    }

    private func resetIfNewMonth() {
        let c = Calendar.current.dateComponents([.year, .month], from: Date())
        let m = "\(c.year ?? 0)-\(c.month ?? 0)"
        if d.string(forKey: monthKey) != m {
            d.set(m, forKey: monthKey)
            for k in [monthInKey, monthOutKey, monthMeetingsKey] { d.set(0, forKey: k) }
            d.set(0.0, forKey: monthMeetingCostKey)
        }
    }

    private var monthCost: Double {
        Double(d.integer(forKey: monthInKey)) / 1_000_000 * Config.groqPriceInputPerM +
        Double(d.integer(forKey: monthOutKey)) / 1_000_000 * Config.groqPriceOutputPerM
    }

    func recordChatCall(promptTokens: Int = 0, completionTokens: Int = 0) {
        resetIfNewDay(); resetIfNewMonth()
        d.set(d.integer(forKey: chatKey) + 1, forKey: chatKey)
        d.set(d.integer(forKey: monthInKey) + promptTokens, forKey: monthInKey)
        d.set(d.integer(forKey: monthOutKey) + completionTokens, forKey: monthOutKey)
    }

    func recordTranscriptionCall() {
        resetIfNewDay()
        d.set(d.integer(forKey: transcriptionKey) + 1, forKey: transcriptionKey)
    }

    func markMeetingStart() {
        resetIfNewMonth()
        meetingStartCost = monthCost
    }

    /// Returns this meeting's AI cost in USD and folds it into the monthly average.
    @discardableResult
    func finishMeeting() -> Double {
        resetIfNewMonth()
        let cost = max(0, monthCost - (meetingStartCost ?? monthCost))
        meetingStartCost = nil
        d.set(d.integer(forKey: monthMeetingsKey) + 1, forKey: monthMeetingsKey)
        d.set(d.double(forKey: monthMeetingCostKey) + cost, forKey: monthMeetingCostKey)
        d.set(cost, forKey: lastMeetingCostKey)
        return cost
    }

    func todayCounts() -> (chat: Int, transcription: Int) {
        resetIfNewDay()
        return (d.integer(forKey: chatKey), d.integer(forKey: transcriptionKey))
    }

    func monthSummary() -> (tokens: Int, costUSD: Double, meetings: Int, avgCostPerMeeting: Double?, lastMeetingCost: Double?) {
        resetIfNewMonth()
        let meetings = d.integer(forKey: monthMeetingsKey)
        let avg = meetings > 0 ? d.double(forKey: monthMeetingCostKey) / Double(meetings) : nil
        let last = d.object(forKey: lastMeetingCostKey) as? Double
        return (d.integer(forKey: monthInKey) + d.integer(forKey: monthOutKey), monthCost, meetings, avg, last)
    }
}

private extension ISO8601DateFormatter {
    static let dateOnly: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withFullDate]
        return f
    }()
}
