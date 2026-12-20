import Foundation

/// Build 86 — Bulletproof, no-backend architecture.
/// Audio, meetings, and contacts all live on-device.
/// AI calls go directly to Groq chat. Audio is never uploaded anywhere —
/// transcription happens on-device via Apple Speech (see RecordingView).
class RealAPIService: ObservableObject, APIServiceProtocol {

    // MARK: - Local-only fetches
    func fetchMeetings() async throws -> [Meeting] {
        return MeetingCacheService.shared.loadMeetings()
            .sorted(by: { $0.createdAt > $1.createdAt })
    }

    func fetchMeetingDetails(id: UUID) async throws -> Meeting {
        guard let m = MeetingCacheService.shared.loadMeetings().first(where: { $0.id == id }) else {
            throw NSError(domain: "RealAPIService", code: 404,
                          userInfo: [NSLocalizedDescriptionKey: "Meeting not found"])
        }
        return m
    }

    func sendRecapEmail(id: UUID) async throws {
        // Recap email is handled by the mailto: flow in MeetingDetailView.
        // Kept for protocol compatibility but does nothing server-side.
    }

    func fetchContacts() async throws -> [Attendee] {
        return LocalContactsStore.shared.load()
    }

    func saveContact(attendee: Attendee) async throws {
        LocalContactsStore.shared.save(attendee)
    }

    // MARK: - AI (now talks directly to Groq, no backend)
    func askAI(question: String, context: String) async throws -> String {
        let system = """
        You are Brioche, a calm, concise meeting assistant. Answer questions about the meeting context the user gives you. Keep answers short — 2-4 sentences unless asked for detail. Never invent facts not in the context.
        """
        let user = """
        Meeting context:
        \(context)

        Question: \(question)
        """

        let messages: [GroqClient.ChatMessage] = [
            .init(role: "system", content: system),
            .init(role: "user", content: user)
        ]

        return try await GroqClient.chat(messages: messages, temperature: 0.3, timeoutSeconds: 20)
    }
}
