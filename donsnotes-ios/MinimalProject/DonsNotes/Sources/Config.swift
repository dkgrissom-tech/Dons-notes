import Foundation

// MARK: - Config
// API keys are injected via Config.xcconfig (local dev) or
// environment variables during CI build.
// Config.xcconfig is in .gitignore — never commit keys to source control.
enum Config {
    // MARK: ElevenLabs
    static let elevenLabsKey: String = {
        // In CI: injected via environment variable into xcconfig
        if let key = Bundle.main.infoDictionary?["ELEVENLABS_API_KEY"] as? String,
           !key.isEmpty, !key.hasPrefix("$(") {
            return key
        }
        return ""
    }()

    static let elevenLabsVoiceId: String = {
        if let id = Bundle.main.infoDictionary?["ELEVENLABS_VOICE_ID"] as? String,
           !id.isEmpty, !id.hasPrefix("$(") {
            return id
        }
        return "pFZP5JQG7iQjIQuC4Bku" // Lily — British female
    }()

    // MARK: Groq (paid Developer plan — pay per token)
    // llama-3.3-70b-versatile was shut down for free/dev tiers on 2026-08-16
    // (console.groq.com/docs/deprecations) and now returns 404 model_not_found.
    static let groqKey: String = {
        if let key = Bundle.main.infoDictionary?["GROQ_API_KEY"] as? String,
           !key.isEmpty, !key.hasPrefix("$(") {
            return key
        }
        return ""
    }()

    // Groq's recommended replacement for Llama 3.3 70B.
    static let groqModel = "openai/gpt-oss-120b"
    // $ per 1M tokens for groqModel (console.groq.com/docs/models, Dec 2026).
    static let groqPriceInputPerM: Double = 0.33
    static let groqPriceOutputPerM: Double = 0.71
}
