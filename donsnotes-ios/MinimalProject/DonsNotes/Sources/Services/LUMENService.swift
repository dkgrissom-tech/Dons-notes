import Foundation
import AVFoundation
import Combine

// MARK: - LUMEN Insight (logged Q&A)
struct LUMENInsight: Identifiable, Codable {
    let id: UUID
    let question: String
    let answer: String
    let timestamp: Date

    init(question: String, answer: String) {
        self.id = UUID()
        self.question = question
        self.answer = answer
        self.timestamp = Date()
    }
}

// MARK: - LUMEN Service
final class LUMENService: ObservableObject {

    // State
    @Published var orbState: LUMENOrbState = .idle
    @Published var isVoiceEnabled: Bool = true
    @Published var currentQuestion: String = ""
    @Published var currentAnswer: String = ""
    @Published var isShowingResponse: Bool = false
    @Published var insights: [LUMENInsight] = []
    // Meeting-only transcript: human conversation text, Brioche triggers/answers stripped out.
    // Built in real time as transcript grows. Use this for email summary, not speechService.transcript.
    @Published var meetingTranscript: String = ""
    @Published var isProcessing: Bool = false
    @Published var isAwake: Bool = false     // true after orb tap, waiting for question
    @Published var isShowingPaywall: Bool = false  // triggers PlansView sheet when free user tries AI

    // Trigger detection
    private let triggerWords = ["hey", "ora"]

    // SpeechRecognizerService delivers the FULL cumulative transcript on every update,
    // so we track how many words we've already scanned and only look at new ones.
    private var lastProcessedWordCount: Int = 0
    private var alreadyTriggered: Bool = false

    // Cross-chunk lookback: keep the last word from the previous scan so a trigger split
    // as "...hey" then "lumen..." across two updates is still detected.
    private var tailBuffer: [String] = []

    // Tracks end position of last Brioche exchange in cumulative transcript — used to build meetingTranscript
    var lastOraExchangeEndIndex: Int = 0  // internal — used by RecordingView to capture tail text
    // Tracks the start of the current Brioche trigger in the raw transcript
    private var currentTriggerStartIndex: Int = 0

    // Question capture after the trigger fires.
    private var captureNextSentence: Bool = false
    private var questionBuffer: String = ""
    private var triggerDetectedAt: Date? = nil

    // Audio synthesis (Apple on-device speech — no voice API, no key)
    private var speakTask: Task<Void, Never>?   // tracks in-flight TTS so we can cancel it
    private let speechSynthesizer = AVSpeechSynthesizer()
    private lazy var speechDelegate: SpeechSynthEndDelegate = SpeechSynthEndDelegate()

    private let groqKey = Config.groqKey
    private let groqModel = Config.groqModel

    private let voiceToggleKey = "lumen_voice_enabled"

    init() {
        isVoiceEnabled = UserDefaults.standard.object(forKey: voiceToggleKey) as? Bool ?? true
    }

    // MARK: - Voice Toggle
    func setVoiceEnabled(_ enabled: Bool) {
        isVoiceEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: voiceToggleKey)
    }

    // MARK: - Boardroom (Silent) Mode
    // When Boardroom mode is on, Brioche must never make a sound. Every TTS
    // entry point — speak(), speakWake(), speakAck() and the spoken answer in
    // triggerQuestion — funnels through `canSpeak`, so this one gate silences
    // them all. Wake-word listening is NOT gated: Brioche still hears the
    // trigger and still answers, the answer just lands on screen as text
    // (currentAnswer + isShowingResponse drive LUMENResponseOverlay).
    var isBoardroomModeEnabled: Bool { BoardroomSettings.shared.isEnabled }
    private var canSpeak: Bool { isVoiceEnabled && !isBoardroomModeEnabled }

    // MARK: - Transcript Processing
    //
    // Character offset of the END of the last "ora" match we already handled.
    // We only look for new "ora" occurrences AFTER this position so the cumulative
    // transcript can't re-fire the same trigger.
    private var lastTriggerCharIndex: Int = 0

    // Silence-based endpointing for the question after "Brioche" trigger.
    // Wait this long after the LAST transcript update before sending the question.
    private let silenceWaitSeconds: Double = 2.5

    // Minimum question length in characters before we'll even consider sending.
    private let minQuestionChars: Int = 8

    // Hard ceiling — if user has been talking continuously past this, just send.
    private let maxQuestionSeconds: Double = 15.0

    // Tracks the last time we saw a transcript update after the trigger fired.
    private var lastQuestionUpdateAt: Date? = nil
    private var pendingQuestion: String = ""
    private var pendingContext: String = ""
    private var silenceFireTask: Task<Void, Never>? = nil

    func processTranscript(_ text: String, fullContext: String) {
        guard !text.isEmpty else { return }

        let lower = text.lowercased()

        // TAP-TO-WAKE: if orb was tapped, collect everything spoken after the wake timestamp.
        if isAwake {
            guard let wakeTime = wakeTimestamp,
                  Date().timeIntervalSince(wakeTime) > 0 else { return }

            // Strip the transcript content that existed at tap time.
            // If the recognizer reset and the transcript is now SHORTER than our
            // snapshot, the new content is entirely post-tap — use all of it.
            let question: String
            if text.count > wakeTranscriptSnapshot.count && text.hasPrefix(wakeTranscriptSnapshot) {
                // Normal case: transcript grew past snapshot
                question = String(text.dropFirst(wakeTranscriptSnapshot.count))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            } else if text.count <= wakeTranscriptSnapshot.count {
                // Recognizer reset — the whole new transcript is post-tap
                question = text.trimmingCharacters(in: .whitespacesAndNewlines)
            } else {
                // Transcript grew but doesn't share prefix — use everything after snapshot length
                question = String(text.dropFirst(min(wakeTranscriptSnapshot.count, text.count)))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }

            if question.count >= minQuestionChars {
                bufferQuestionAndWaitForSilence(question: question, context: fullContext)
            }
            return
        }

        // If we already fired a trigger and are waiting for the question, accumulate it.
        if captureNextSentence {
            accumulatePostTriggerQuestion(text, fullContext: fullContext)
            return
        }

        // Look for a NEW "ora" trigger — one that appears AFTER the last trigger position.
        // lastTriggerCharIndex advances each time so the cumulative transcript never re-fires.
        // Word-boundary regex prevents "aura", "flora", "aurora" from false-triggering.
        let searchStart = lower.index(lower.startIndex, offsetBy: min(lastTriggerCharIndex, lower.count))
        let sliceOffset = lower.distance(from: lower.startIndex, to: searchStart)
        let searchSlice = String(lower[searchStart...])

        // Wake word "Brioche" (+ mishearings). Legacy "ora"/"aura" still trigger for existing testers.
        guard let range = searchSlice.range(of: #"(?<![a-z])(?:brioche|bree?osh|ora|aura)(?![a-z])"#, options: .regularExpression) else { return }

        // Mark the end of this trigger so future calls skip past it.
        let rangeEndInSlice = searchSlice.distance(from: searchSlice.startIndex, to: range.upperBound)
        let newTriggerEnd = sliceOffset + rangeEndInSlice

        // Capture meeting text BEFORE this trigger as clean human conversation
        let triggerStartInFull = sliceOffset + searchSlice.distance(from: searchSlice.startIndex, to: range.lowerBound)
        currentTriggerStartIndex = triggerStartInFull
        if triggerStartInFull > lastOraExchangeEndIndex {
            let meetingChunk = String(text[text.index(text.startIndex, offsetBy: min(lastOraExchangeEndIndex, text.count))..<text.index(text.startIndex, offsetBy: min(triggerStartInFull, text.count))])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !meetingChunk.isEmpty {
                Task { @MainActor in
                    if !self.meetingTranscript.isEmpty { self.meetingTranscript += " " }
                    self.meetingTranscript += meetingChunk
                }
            }
        }
        lastTriggerCharIndex = newTriggerEnd

        Task { @MainActor in self.orbState = .triggered }

        // Everything after "ora" in the original text is the start of the question.
        let origStart = text.index(text.startIndex, offsetBy: min(newTriggerEnd, text.count))
        let afterTrigger = String(text[origStart...]).trimmingCharacters(in: .whitespacesAndNewlines)

        if afterTrigger.count > 3 {
            bufferQuestionAndWaitForSilence(question: afterTrigger, context: fullContext)
        } else {
            captureNextSentence = true
            triggerDetectedAt = Date()
        }
    }

    // Called from the transcript observer when captureNextSentence is true.
    // Accumulates everything spoken after the trigger and fires via silence buffer.
    private func accumulatePostTriggerQuestion(_ text: String, fullContext: String) {
        guard captureNextSentence else { return }
        let origStart = text.index(text.startIndex, offsetBy: min(lastTriggerCharIndex, text.count))
        var afterTrigger = String(text[origStart...]).trimmingCharacters(in: .whitespacesAndNewlines)

        // Strip leading misheard trigger noise (e.g. "aura", "a aura", "hora").
        // The recogniser sometimes transcribes "Brioche" as these variants — drop them
        // so Groq gets a clean question without the garbled prefix.
        let noisePrefixes = ["brioche", "breosh", "breeosh", "bri oche", "ora", "aura", "aura aura", "aura aura aura", "hora", "o ra", "orah", "orra", "a aura", "the ora"]
        let lowerAfter = afterTrigger.lowercased()
        for noise in noisePrefixes {
            if lowerAfter.hasPrefix(noise) {
                // If there is a sentence boundary after the noise, start fresh there.
                if let dotRange = afterTrigger.range(of: #"[.!?]\s+"#, options: .regularExpression) {
                    afterTrigger = String(afterTrigger[dotRange.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                } else {
                    // No boundary — just drop the noise word itself.
                    let wordEnd = afterTrigger.index(afterTrigger.startIndex, offsetBy: min(noise.count, afterTrigger.count))
                    afterTrigger = String(afterTrigger[wordEnd...]).trimmingCharacters(in: .whitespacesAndNewlines)
                }
                break
            }
        }

        guard afterTrigger.count > 3 else { return }
        // Feed into silence buffer — it will fire after silenceWaitSeconds of quiet.
        bufferQuestionAndWaitForSilence(question: afterTrigger, context: fullContext)
    }

    // Buffer the latest partial and (re)start a silence countdown.
    // Each time a new partial arrives, we reset the timer.
    // When the user actually stops talking for `silenceWaitSeconds`, we fire.
    private func bufferQuestionAndWaitForSilence(question: String, context: String) {
        pendingQuestion = question
        pendingContext = context
        lastQuestionUpdateAt = Date()

        // Cancel any previously scheduled fire — we got a new word.
        silenceFireTask?.cancel()
        silenceFireTask = Task { [weak self] in
            guard let self = self else { return }
            try? await Task.sleep(nanoseconds: UInt64(self.silenceWaitSeconds * 1_000_000_000))
            if Task.isCancelled { return }
            await self.fireBufferedQuestionIfReady()
        }
    }

    @MainActor
    private func fireBufferedQuestionIfReady() async {
        guard !pendingQuestion.isEmpty else { return }

        let q = pendingQuestion
        let ctx = pendingContext

        // Reset state BEFORE firing so a late partial doesn't double-send.
        captureNextSentence = false
        isAwake = false
        pendingQuestion = ""
        pendingContext = ""
        questionBuffer = ""
        triggerDetectedAt = nil
        lastQuestionUpdateAt = nil

        triggerQuestion(question: q, context: ctx)
    }

    // Abort question capture only if NOTHING was ever heard within 8s of the trigger.
    func checkTriggerTimeout() {
        guard captureNextSentence, let triggeredAt = triggerDetectedAt else { return }

        // Long ceiling — user is rambling, send what we have.
        if let updated = lastQuestionUpdateAt,
           Date().timeIntervalSince(triggeredAt) > maxQuestionSeconds,
           !pendingQuestion.isEmpty {
            silenceFireTask?.cancel()
            Task { @MainActor in await fireBufferedQuestionIfReady() }
            return
        }

        // True silence — they never said anything after "lumen". Bail.
        if Date().timeIntervalSince(triggeredAt) > 8.0 &&
            pendingQuestion.isEmpty &&
            questionBuffer.trimmingCharacters(in: .whitespaces).isEmpty {
            captureNextSentence = false
            questionBuffer = ""
            orbState = .listening
        }
    }

    // MARK: - Ask Claude
    func triggerQuestion(question: String, context: String) {
        guard !question.isEmpty else { return }
        // Paywall: Brioche AI requires Brioche Pro or Lifetime
        guard SubscriptionService.shared.canUseOraAI else {
            Task { @MainActor in
                self.orbState = .listening
                self.isAwake = false
                self.isShowingPaywall = true
            }
            return
        }

        // Reset trigger state so Brioche can be called again in the same session.
        // Note: lastTriggerCharIndex is intentionally NOT reset here — it marks how far
        // into the cumulative transcript we've already processed, preventing the same
        // "ora" word from re-firing after the response completes.
        alreadyTriggered = false
        captureNextSentence = false
        isAwake = false
        questionBuffer = ""
        triggerDetectedAt = nil
        lastQuestionUpdateAt = nil

        Task { @MainActor in
            self.isProcessing = true
            self.currentQuestion = question
            self.orbState = .triggered      // thinking flash
        }

        Task {
            do {
                let answer = try await askGroq(question: question, context: context)
                await MainActor.run {
                    self.currentAnswer = answer
                    self.isShowingResponse = true
                    self.isProcessing = false
                    self.orbState = .responding   // speaking
                    let insight = LUMENInsight(question: question, answer: answer)
                    self.insights.insert(insight, at: 0)
                    if self.canSpeak {
                        // Run as a stored task so stopSpeaking() can cancel it
                        self.speakTask?.cancel()
                        self.speakTask = Task {
                            await self.speak(text: "I'm on it.")
                            guard !Task.isCancelled else { return }
                            try? await Task.sleep(nanoseconds: 300_000_000) // 0.3s gap
                            guard !Task.isCancelled else { return }
                            await self.speak(text: answer)
                            // Guarantee clean state so next "Brioche" trigger is always heard
                            await MainActor.run {
                                self.orbState = .listening
                                self.isProcessing = false
                                // Record where the Brioche exchange ended in the raw transcript
                                // so next meeting text segment starts after this point
                                self.lastOraExchangeEndIndex = self.lastTriggerCharIndex
                            }
                        }
                    } else {
                        // No speech — return to listening shortly.
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: UInt64(0.6 * 1_000_000_000))
                            self.orbState = .listening
                        }
                    }
                }
            } catch {
                let msg = error.localizedDescription
                await MainActor.run {
                    self.currentAnswer = "Error: \(msg)"
                    self.isShowingResponse = true
                    self.isProcessing = false
                    self.orbState = .listening
                }
            }
        }
    }

    // Manual ask (from post-meeting chat)
    func ask(question: String, context: String) async -> String {
        do {
            return try await askGroq(question: question, context: context)
        } catch {
            return "Brioche couldn't respond (\(error.localizedDescription)). Check your connection."
        }
    }

    // Live Q&A — routed through GroqClient so model, params and cost tracking stay in one place.
    // Campus Mode: answers are generated ON this iPhone instead — nothing leaves the phone.
    private func askGroq(question: String, context: String) async throws -> String {
        if CampusSettings.shared.isEnabled {
            do {
                return try await OnDeviceRecapService.answerOnDevice(question: question, context: context)
            } catch {
                return "Campus Mode keeps answers on this iPhone, and this iPhone can't generate them — Apple Intelligence is unavailable here. Your recording is unaffected."
            }
        }
        let systemPrompt = "You are BRIOCHE, an AI meeting assistant. Answer in ONE sentence, 20 words max. Be direct. No filler phrases."
        let userMessage = context.isEmpty
            ? question
            : "Meeting transcript:\n\(context.prefix(3000))\n\nQuestion: \(question)"
        return try await GroqClient.chat(messages: [
            .init(role: "system", content: systemPrompt),
            .init(role: "user", content: userMessage)
        ], temperature: 0.3, maxCompletionTokens: 400, timeoutSeconds: 20)
    }

    // MARK: - On-device TTS (AVSpeechSynthesizer — free, offline, nothing leaves the phone)
    func speak(text: String) async {
        guard canSpeak else { return }
        await speakUtterance(text)
    }

    /// Campus Mode consent announcement, spoken when a class session starts.
    /// Boardroom's never-speak rule still wins; the user's voice preference
    /// does not gate this — announcing the recording is the point.
    func announceRecordingConsent() {
        guard !isBoardroomModeEnabled else { return }
        Task { await speakUtterance("This session is being recorded for personal study notes, with Brioche.") }
    }

    private func speakUtterance(_ text: String) async {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = Self.britishVoice()
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate
        utterance.volume = 1.0

        await MainActor.run {
            speechSynthesizer.delegate = speechDelegate
            speechDelegate.onFinish = { [weak self] in
                Task { @MainActor in self?.orbState = .listening }
            }
            // SpeechRecognizerService already owns AVAudioSession as .playAndRecord
            // + .defaultToSpeaker — do NOT reconfigure it here. Calling setCategory
            // mid-recognition tears down the engine tap and kills the transcript.
            // The synthesizer plays through the existing session automatically.
            speechSynthesizer.speak(utterance)
        }
    }

    /// Best available British voice: Daniel (Premium > Enhanced > default),
    /// else the best en-GB voice installed, else the en-GB default.
    private static func britishVoice() -> AVSpeechSynthesisVoice? {
        let gbVoices = AVSpeechSynthesisVoice.speechVoices().filter { $0.language == "en-GB" }
        let daniels = gbVoices.filter { $0.name.contains("Daniel") }
        if let daniel = daniels.first(where: { $0.quality == .premium })
            ?? daniels.first(where: { $0.quality == .enhanced })
            ?? daniels.first {
            return daniel
        }
        if let best = gbVoices.first(where: { $0.quality == .premium })
            ?? gbVoices.first(where: { $0.quality == .enhanced }) {
            return best
        }
        return AVSpeechSynthesisVoice(language: "en-GB")
    }

    // Call this to immediately cut off Brioche mid-speech
    func stopSpeaking() {
        speakTask?.cancel()
        speakTask = nil
        speechSynthesizer.stopSpeaking(at: .immediate)
        Task { @MainActor in self.orbState = .listening }
    }

    // Quick spoken acknowledgement when the trigger fires, before the answer is ready.
    // Called immediately when user taps the orb to wake LUMEN.
    func speakWake() {
        guard canSpeak else { return }
        Task { await speak(text: "Yes.") }
    }

    // Called just before delivering the answer.
    func speakAck() {
        guard canSpeak else { return }
        Task { await speak(text: "I'm on it.") }
    }

    func dismissResponse() {
        isShowingResponse = false
    }

    // Called when user taps the orb during recording.
    // Plays "Yes." and waits for them to speak their question.
    // isAwake is intentionally delayed 1.5s so the TTS audio ("Yes.") doesn't
    // bleed into the speech recogniser and get captured as the question.
    func orbTapped(currentTranscript: String) {
        // Block if already awake, processing, or currently speaking (prevents repeat/glitch)
        guard !isAwake, !isProcessing, orbState != .responding else { return }
        orbState = .triggered
        speakWake()  // British guy says "Yes."
        // Delay activating question-capture until TTS has finished speaking (~1.5s)
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(1.5 * 1_000_000_000))
            guard let self = self else { return }
            // Snapshot the transcript TEXT (not just length) at this exact moment.
            // This handles recognizer resets — if transcript shrinks post-tap we
            // still know what was there before and treat everything new as the question.
            self.wakeTranscriptSnapshot = currentTranscript
            self.wakeTranscriptLength = currentTranscript.count  // kept for reset()
            self.wakeTimestamp = Date()
            self.isAwake = true
            self.orbState = .listening
        }
    }

    // Timestamp of when the orb was tapped — we ignore ANY transcript content
    // that arrives before this moment, so TTS bleed and recognizer resets don't matter.
    // We also track the transcript text that existed at tap time so we can strip it.
    private var wakeTimestamp: Date? = nil
    private var wakeTranscriptSnapshot: String = ""
    private var wakeTranscriptLength: Int = 0  // kept for reset()

    func reset() {
        alreadyTriggered = false
        isAwake = false
        wakeTranscriptLength = 0
        wakeTranscriptSnapshot = ""
        wakeTimestamp = nil
        lastProcessedWordCount = 0
        lastTriggerCharIndex = 0
        captureNextSentence = false
        questionBuffer = ""
        tailBuffer = []
        triggerDetectedAt = nil
        orbState = .idle
        isShowingResponse = false
    }
}

// MARK: - Speech Synthesizer Delegate (returns the orb to listening when speech ends or is cut off)
private final class SpeechSynthEndDelegate: NSObject, AVSpeechSynthesizerDelegate {
    var onFinish: (() -> Void)?
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        onFinish?()
    }
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        onFinish?()
    }
}
