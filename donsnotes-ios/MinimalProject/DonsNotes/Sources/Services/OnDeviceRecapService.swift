import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// On-device student recap for Campus Mode. Two engines, one guarantee:
/// NOTHING leaves the phone.
///
/// 1. Apple Intelligence (iOS 26+, Foundation Models): the transcript is
///    chunked, each chunk is reduced to study notes, and a final pass
///    assembles the structured student summary.
/// 2. Extractive fallback (any iOS 17+ device): sentence scoring over the
///    transcript with student keyword sets. Weaker prose, same structure,
///    same privacy guarantee — Campus Mode never falls back to the cloud.
///
/// Output mirrors RecordingView.SummaryResult's shape: the full structured
/// text becomes `summary`; ASSIGNMENTS AND DUE DATES + EXAM AND TEST ALERTS
/// bullets also become `actionItems` (shown as "Assignments & Deadlines").
enum OnDeviceRecapService {

    struct StudentRecap {
        let summary: String
        let actionItems: [String]
    }

    enum CampusError: Error {
        case appleIntelligenceUnavailable
    }

    static let sectionHeaders: Set<String> = [
        "LECTURE SUMMARY", "KEY CONCEPTS", "DEFINITIONS AND KEY TERMS",
        "ASSIGNMENTS AND DUE DATES", "EXAM AND TEST ALERTS",
        "PROFESSOR EMPHASIS", "STUDY QUESTIONS"
    ]

    // MARK: - Student recap

    static func generateStudentRecap(transcript: String) async -> StudentRecap {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            if let recap = try? await FMEngine.studentRecap(transcript: transcript) {
                return recap
            }
        }
        #endif
        return extractiveRecap(transcript: transcript)
    }

    // MARK: - Mid-meeting Q&A (Campus Mode)

    /// One-sentence spoken answer, generated on-device. Throws
    /// `appleIntelligenceUnavailable` when this iPhone cannot run Apple
    /// Intelligence — the caller answers honestly instead of using the cloud.
    static func answerOnDevice(question: String, context: String) async throws -> String {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            return try await FMEngine.answer(question: question, context: context)
        }
        #endif
        throw CampusError.appleIntelligenceUnavailable
    }

    static var isAppleIntelligenceAvailable: Bool {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            return FMEngine.isAvailable
        }
        #endif
        return false
    }

    // MARK: - Shared parsing (same contract as RecordingView.summarizeWithGroq)

    static func parse(sectionsText text: String) -> StudentRecap {
        var items: [String] = []
        var currentSection = ""
        for line in text.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let upper = trimmed.uppercased()
            if sectionHeaders.contains(upper) {
                currentSection = upper
                continue
            }
            if (currentSection == "ASSIGNMENTS AND DUE DATES" || currentSection == "EXAM AND TEST ALERTS"),
               trimmed.hasPrefix("- ") {
                items.append(String(trimmed.dropFirst(2)))
            }
        }
        return StudentRecap(summary: text.trimmingCharacters(in: .whitespacesAndNewlines),
                            actionItems: items)
    }

    // MARK: - Extractive fallback (no Apple Intelligence required)

    private static let assignmentMarkers = [
        "homework", "assignment", "due", "submit", "turn in", "hand in",
        "problem set", "essay", "paper is", "project", "read chapter",
        "reading for", "quiz", "exam", "midterm", "final exam", "test on"
    ]
    private static let definitionMarkers = [
        " is defined as ", " is called ", " known as ", " refers to ",
        " means ", " is when ", " definition of "
    ]
    private static let emphasisMarkers = [
        "important", "on the test", "on the exam", "on the final",
        "remember", "key point", "will be on", "make sure", "note that",
        "pay attention", "this matters"
    ]

    static func extractiveRecap(transcript: String) -> StudentRecap {
        let sentences = splitSentences(transcript)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.count > 25 }
        guard !sentences.isEmpty else {
            return StudentRecap(summary: "LECTURE SUMMARY\nThe transcript was too short to build study notes from.", actionItems: [])
        }

        func containsAny(_ s: String, _ markers: [String]) -> Bool {
            let low = s.lowercased()
            return markers.contains { low.contains($0) }
        }

        let assignments = sentences.filter { containsAny($0, assignmentMarkers) }
        let definitions = sentences.filter { containsAny($0, definitionMarkers) }
        let emphasis = sentences.filter { containsAny($0, emphasisMarkers) }
        let concepts = sentences.filter {
            containsAny($0, definitionMarkers) || containsAny($0, emphasisMarkers)
        }

        // Lecture summary: the opening sentences plus the two longest
        // content-bearing sentences, restored to spoken order.
        var summaryPicks = Array(sentences.prefix(2))
        let byLength = sentences.sorted { $0.count > $1.count }
        for s in byLength.prefix(2) where !summaryPicks.contains(s) {
            summaryPicks.append(s)
        }
        let orderedSummary = sentences.filter { summaryPicks.contains($0) }

        var out: [String] = []
        out.append("LECTURE SUMMARY")
        out.append(orderedSummary.joined(separator: " "))
        if !concepts.isEmpty {
            out.append("")
            out.append("KEY CONCEPTS")
            out.append(contentsOf: dedup(concepts, limit: 6).map { "- \($0)" })
        }
        if !definitions.isEmpty {
            out.append("")
            out.append("DEFINITIONS AND KEY TERMS")
            out.append(contentsOf: dedup(definitions, limit: 6).map { "- \($0)" })
        }
        if !assignments.isEmpty {
            out.append("")
            out.append("ASSIGNMENTS AND DUE DATES")
            out.append(contentsOf: dedup(assignments, limit: 8).map { "- \($0)" })
        }
        if !emphasis.isEmpty {
            out.append("")
            out.append("PROFESSOR EMPHASIS")
            out.append(contentsOf: dedup(emphasis, limit: 5).map { "- \($0)" })
        }
        out.append("")
        out.append("STUDY QUESTIONS")
        out.append("- Review the key concepts above and say each one back in your own words.")
        out.append("- Work through every assignment listed above before its due date.")

        let text = out.joined(separator: "\n")
        return parse(sectionsText: text)
    }

    private static func dedup(_ items: [String], limit: Int) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for item in items where seen.insert(item).inserted {
            result.append(item)
            if result.count >= limit { break }
        }
        return result
    }

    static func splitSentences(_ text: String) -> [String] {
        var sentences: [String] = []
        text.enumerateSubstrings(in: text.startIndex..<text.endIndex, options: [.bySentences, .localized]) { substring, _, _, _ in
            if let s = substring { sentences.append(s) }
        }
        return sentences
    }

    /// Split a long transcript into ~maxChars chunks at sentence boundaries,
    /// so each Foundation Models call stays inside its context window.
    static func chunks(of text: String, maxChars: Int = 6000) -> [String] {
        guard text.count > maxChars else { return [text] }
        var result: [String] = []
        var current = ""
        for sentence in splitSentences(text) {
            if current.count + sentence.count > maxChars, !current.isEmpty {
                result.append(current)
                current = ""
            }
            current += sentence
        }
        if !current.isEmpty { result.append(current) }
        return result
    }
}

// MARK: - Apple Intelligence engine (iOS 26+, isolated behind availability)

#if canImport(FoundationModels)
@available(iOS 26.0, *)
private enum FMEngine {

    static var isAvailable: Bool {
        SystemLanguageModel.default.isAvailable
    }

    static func studentRecap(transcript: String) async throws -> OnDeviceRecapService.StudentRecap {
        guard isAvailable else { throw OnDeviceRecapService.CampusError.appleIntelligenceUnavailable }

        // Map: reduce each chunk to raw study notes.
        var notes: [String] = []
        for chunk in OnDeviceRecapService.chunks(of: transcript) {
            let session = LanguageModelSession(instructions: """
                You extract study notes from lecture transcripts. Bullets only. \
                Keep exact dates, numbers, names and terms exactly as spoken.
                """)
            let response = try await session.respond(to: """
                Extract study notes from this lecture excerpt: key concepts, definitions \
                (term and what it means), assignments with due dates, exam or test mentions, \
                and anything the professor emphasized as important. One bullet per item, \
                each starting with "- ". If a category has nothing, skip it.

                \(chunk)
                """)
            notes.append(response.content)
        }

        // Reduce: assemble the structured student summary from the notes.
        // Long lectures: condense the notes in passes instead of truncating,
        // so assignments/exam alerts at the end of class are never dropped.
        var combined = notes.joined(separator: "\n")
        while combined.count > 9000 {
            var condensed: [String] = []
            for part in OnDeviceRecapService.chunks(of: combined, maxChars: 6000) {
                let session = LanguageModelSession(instructions: """
                    You condense lecture study notes. Bullets only, each starting                     with "- ". Keep every assignment, due date, exam mention,                     definition and emphasized point exactly as written. Merge                     duplicates; drop nothing dated.
                    """)
                let response = try await session.respond(to: part)
                condensed.append(response.content)
            }
            let next = condensed.joined(separator: "\n")
            if next.count >= combined.count { break }
            combined = next
        }
        let finalSession = LanguageModelSession(instructions: """
            You write student study summaries from lecture notes. Use the EXACT section \
            headers given, each on its own line in ALL CAPS, no colon, no markdown, no \
            emojis. Bullets start with "- ". Skip a section only if there is genuinely \
            nothing for it.
            """)
        let response = try await finalSession.respond(to: """
            Build a student study summary from these lecture notes with these EXACT \
            section headers, in this order:

            LECTURE SUMMARY
            A 2-4 sentence paragraph on what the class covered.

            KEY CONCEPTS
            - The main ideas a student must understand.

            DEFINITIONS AND KEY TERMS
            - Term — definition. One bullet per term.

            ASSIGNMENTS AND DUE DATES
            - Assignment and when it is due, exactly as stated. Omit section if none.

            EXAM AND TEST ALERTS
            - Exam/quiz dates and what they cover. Omit section if none.

            PROFESSOR EMPHASIS
            - Anything the professor flagged as important or likely to be tested.

            STUDY QUESTIONS
            - 3-5 questions a student should be able to answer after reviewing.

            Notes:
            \(combined)
            """)
        return OnDeviceRecapService.parse(sectionsText: response.content)
    }

    static func answer(question: String, context: String) async throws -> String {
        guard isAvailable else { throw OnDeviceRecapService.CampusError.appleIntelligenceUnavailable }
        let session = LanguageModelSession(instructions: """
            You are BRIOCHE, an AI class assistant. Answer in ONE sentence, 20 words \
            max. Be direct. No filler phrases.
            """)
        let prompt = context.isEmpty
            ? question
            : "Class transcript:\n\(context.prefix(3000))\n\nQuestion: \(question)"
        let response = try await session.respond(to: prompt)
        return response.content.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
#endif
