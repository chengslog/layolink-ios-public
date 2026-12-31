import Foundation

/// One pass at a time: capture, text inference, local speech, then re-arm.
/// The utterance and recognition IDs are distinct from the chat and request.
struct SpokenConversation: Identifiable, Equatable {
    enum Phase: String { case listening = "聆听", thinking = "思考", answering = "回答", muted = "静音", error = "异常" }
    struct Turn: Equatable {
        let session: UUID
        let take: UUID
        let text: String
        let context: [String]
        var attempt = UUID()
        var messageID: String { "voice-" + take.uuidString }
    }
    struct Playback: Equatable {
        let text: String
        var id = UUID()
    }
    enum Work: Equatable {
        case listen(UUID), request(Turn), speak(Playback), muted
    }
    let id = UUID()
    let chat: UUID
    let generation: UUID
    let profile: String?
    let provider: StudioOptions.Provider
    private(set) var work: Work = .listen(UUID())
    private(set) var muted = false
    private(set) var failure: String?
    private(set) var heard = ""
    private(set) var answer = ""
    private(set) var recent: [String] = []
    var captions = false

    var active: Work? { failure == nil ? work : nil }
    var phase: Phase {
        if failure != nil { return .error }
        switch work {
        case .listen: return .listening
        case .request: return .thinking
        case .speak: return .answering
        case .muted: return .muted
        }
    }
    mutating func toggleMute() {
        muted.toggle()
        switch work {
        case .listen, .muted: rearm()
        case .request, .speak: break // input stays closed through the end of playback
        }
    }
    private mutating func rearm() { work = muted ? .muted : .listen(UUID()) }
    mutating func accept(_ text: String, final: Bool, take: UUID) {
        guard active == .listen(take), !muted else { return }
        guard final, let phrase = text.nonempty else {
            fail(.listen(take), reason: "未听清完整句子，请重试。")
            return
        }
        heard = phrase
        answer = ""
        work = .request(Turn(session: id, take: take, text: phrase, context: recent))
    }
    @discardableResult mutating func respond(to turn: Turn, text: String, remember: Bool) -> Bool {
        guard active == .request(turn), turn.session == id, let reply = text.nonempty else { return false }
        if remember {
            let exchange = String(turn.text.prefix(500)) + "\n" + String(reply.prefix(800))
            recent = Array((recent + [exchange]).suffix(4))
        }
        answer = reply
        work = .speak(Playback(text: reply))
        return true
    }
    mutating func played(_ playback: Playback) {
        guard active == .speak(playback) else { return }
        rearm()
    }
    mutating func fail(_ expected: Work, reason: String) {
        guard active == expected else { return }
        failure = reason
    }
    mutating func retry() {
        guard failure != nil else { return }
        failure = nil
        switch work {
        case .listen, .muted: rearm()
        case .request(var turn):
            turn.attempt = UUID()
            work = .request(turn)
        case .speak(let playback): work = .speak(Playback(text: playback.text))
        }
    }
}

extension AppStore {
    var validSpeechSession: Bool {
        guard let speech = spokenConversation else { return false }
        return assistantOpen && voicePhase == .typing && speech.chat == assistantID &&
            speech.generation == studioGeneration && speech.profile == workspace.local.pairedID &&
            speech.provider == studioOptions.provider && !chatRequiresUnlock
    }
    func enterSpeech() {
        guard !assistantBusy, assistantOpen, voicePhase == .typing, !chatRequiresUnlock,
              spokenConversation == nil else { return }
        spokenConversation = SpokenConversation(chat: assistantID, generation: studioGeneration,
                                                profile: workspace.local.pairedID, provider: studioOptions.provider)
    }
    func endSpeech(_ id: UUID) {
        guard spokenConversation?.id == id else { return }
        if spokenRequest != nil { stopStudio() }
        spokenConversation = nil
    }
    func interruptSpeechSession(_ id: UUID, reason: String) {
        guard spokenConversation?.id == id, let active = spokenConversation?.active,
              active != .muted else { return }
        if spokenRequest != nil { stopStudio() }
        spokenConversation?.fail(active, reason: reason)
    }
    func stageVoiceCards(_ cards: [AssistantCard], remote: Bool, audience: UUID?) {
        guard !cards.isEmpty else { return }
        if studio.cards.isEmpty {
            studio.cards = cards
            studio.audience = remote ? audience : nil
            remoteCardIDs = remote ? Set(cards.map(\.id)) : []
            studioExpanded = cards.count > 3 || Set(cards.map(\.kind)).count > 1
        } else {
            // Preserve the visible text draft. Voice proposals can be restored
            // for fresh review after the current draft is dealt with.
            var queued = studio
            queued.cards = cards
            queued.audience = remote ? audience : nil
            queued.parkCurrent()
            studio.parked = queued.parked
            studio.earlier = queued.earlier
            studio.parkedScopes = queued.parkedScopes
        }
    }
}
