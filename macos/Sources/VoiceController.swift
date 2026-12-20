import AVFoundation
import Foundation
import Speech

/// On-device realtime voice for AntiDive: push-to-talk goal dictation, a continuous "stop"/"abort"
/// kill word while a session runs, and optional spoken step narration.
///
/// Privacy rules: recognition is forced on-device (never falls back to server recognition);
/// transcripts and audio are never logged or persisted; only the brain's redacted `narration`
/// string is ever spoken (the caller enforces that).
@MainActor
final class VoiceController: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    @Published private(set) var isListening = false
    @Published private(set) var isDictating = false
    @Published private(set) var transcript = ""
    @Published private(set) var lastError: String?
    @Published private(set) var hasMicPermission = false
    @Published private(set) var hasSpeechPermission = false

    /// Called on the main actor with the final dictated goal text.
    var onGoalDictated: ((String) -> Void)?
    /// Speech output is off unless the user enabled "Speak steps".
    var speechEnabled = false

    private enum Mode { case idle, dictation, killWord }

    /// Prefer the Mac's own language (e.g. en-IN), then en-US; pick one with an on-device model.
    private let recognizer: SFSpeechRecognizer? = {
        let recognizers = [Locale.current, Locale(identifier: "en-US")].compactMap { SFSpeechRecognizer(locale: $0) }
        return recognizers.first(where: { $0.supportsOnDeviceRecognition }) ?? recognizers.first
    }()
    /// True when macOS has no on-device speech model (Dictation is off); the UI offers a fix.
    @Published private(set) var needsDictationSetup = false
    private let synthesizer = AVSpeechSynthesizer()
    private var engine: AVAudioEngine?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var tapInstalled = false

    private var mode: Mode = .idle
    private var generation = 0
    private var wantContinuous = false
    private var suspendedForSpeech = false
    private var stopFired = false
    private var onStopCommand: (() -> Void)?
    private var taskStartedAt = Date()
    private var rapidFailures = 0

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    // MARK: - Permissions (never prompts unless the user starts voice input)

    func refreshPermissionStatus() {
        let mic = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        let speech = SFSpeechRecognizer.authorizationStatus() == .authorized
        if hasMicPermission != mic { hasMicPermission = mic }
        if hasSpeechPermission != speech { hasSpeechPermission = speech }
    }

    nonisolated private static func requestMic() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .audio)
    }

    nonisolated private static func requestSpeech() async -> Bool {
        if SFSpeechRecognizer.authorizationStatus() == .authorized { return true }
        return await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            SFSpeechRecognizer.requestAuthorization { status in
                cont.resume(returning: status == .authorized)
            }
        }
    }

    /// Returns true when on-device recognition is available and both permissions are granted.
    private func ensureReady() async -> Bool {
        guard let recognizer, recognizer.supportsOnDeviceRecognition else {
            needsDictationSetup = true
            lastError = "Voice needs macOS Dictation: turn it on in System Settings > Keyboard > Dictation (it downloads the on-device speech model), then press the mic again."
            return false
        }
        needsDictationSetup = false
        let mic = await Self.requestMic()
        hasMicPermission = mic
        guard mic else {
            lastError = "Microphone access denied. Enable it in System Settings > Privacy & Security > Microphone."
            return false
        }
        let speech = await Self.requestSpeech()
        hasSpeechPermission = speech
        guard speech else {
            lastError = "Speech Recognition access denied. Enable it in System Settings > Privacy & Security."
            return false
        }
        return true
    }

    // MARK: - Dictation (push-to-talk goal)

    func startDictation() {
        guard mode == .idle else { return }
        lastError = nil
        transcript = ""
        mode = .dictation
        isDictating = true
        Task { [weak self] in
            guard let self else { return }
            guard await self.ensureReady() else {
                if self.mode == .dictation { self.stopListening() }
                return
            }
            guard self.mode == .dictation else { return }
            self.beginRecognition()
        }
    }

    func stopDictation() {
        guard mode == .dictation else { return }
        let text = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        stopListening()
        if !text.isEmpty {
            onGoalDictated?(text)
        }
    }

    // MARK: - Voice kill word

    /// Listens continuously (restarting Apple's ~1 minute recognition tasks) and calls `onStop`
    /// at most once when the last words of a result contain "stop" or "abort".
    func startKillWordListening(onStop: @escaping () -> Void) {
        stopListening()
        lastError = nil
        onStopCommand = onStop
        stopFired = false
        rapidFailures = 0
        wantContinuous = true
        mode = .killWord
        Task { [weak self] in
            guard let self else { return }
            guard await self.ensureReady() else {
                if self.mode == .killWord { self.stopListening() }
                return
            }
            guard self.mode == .killWord, self.wantContinuous else { return }
            self.beginRecognition()
        }
    }

    // MARK: - Speech output

    /// Speaks `text` only when "Speak steps" is enabled. Interrupts any current utterance first.
    func speak(_ text: String) {
        guard speechEnabled else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        // Do not let the recognizer hear our own voice (self-trigger).
        if mode == .killWord && wantContinuous {
            suspendedForSpeech = true
            teardownRecognition()
            isListening = false
        }
        synthesizer.speak(AVSpeechUtterance(string: trimmed))
    }

    func stopSpeaking() {
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in self?.speechEnded() }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in self?.speechEnded() }
    }

    private func speechEnded() {
        guard !synthesizer.isSpeaking else { return }
        guard suspendedForSpeech else { return }
        suspendedForSpeech = false
        if mode == .killWord && wantContinuous {
            beginRecognition()
        }
    }

    // MARK: - Teardown

    /// Stops recognition and the microphone, keeping any speech output playing.
    func stopListening() {
        mode = .idle
        wantContinuous = false
        suspendedForSpeech = false
        onStopCommand = nil
        teardownRecognition()
        isListening = false
        isDictating = false
        transcript = ""
    }

    /// Full teardown: input tap, engine, recognition task/request, and speech output.
    func stopAll() {
        stopListening()
        stopSpeaking()
    }

    private func teardownRecognition() {
        generation &+= 1
        if let engine {
            if engine.isRunning { engine.stop() }
            if tapInstalled { engine.inputNode.removeTap(onBus: 0) }
        }
        tapInstalled = false
        engine = nil
        request?.endAudio()
        task?.cancel()
        request = nil
        task = nil
    }

    // MARK: - Recognition pipeline

    nonisolated private static func makeTapBlock(_ request: SFSpeechAudioBufferRecognitionRequest) -> AVAudioNodeTapBlock {
        { buffer, _ in
            request.append(buffer)
        }
    }

    nonisolated private static func makeResultHandler(
        owner: VoiceController,
        generation: Int
    ) -> (SFSpeechRecognitionResult?, Error?) -> Void {
        { [weak owner] result, error in
            let text = result?.bestTranscription.formattedString
            let isFinal = result?.isFinal ?? false
            let failed = error != nil
            Task { @MainActor in
                owner?.handleResult(text: text, isFinal: isFinal, failed: failed, generation: generation)
            }
        }
    }

    private func beginRecognition() {
        teardownRecognition()
        guard let recognizer, recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else {
            lastError = "On-device speech recognition is unavailable."
            stopListening()
            return
        }
        if mode == .killWord && synthesizer.isSpeaking {
            suspendedForSpeech = true
            return
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true

        let engine = AVAudioEngine()
        let format = engine.inputNode.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0 else {
            lastError = "No microphone input device available."
            stopListening()
            return
        }
        engine.inputNode.installTap(onBus: 0, bufferSize: 1024, format: format, block: Self.makeTapBlock(request))
        tapInstalled = true
        self.engine = engine
        self.request = request

        engine.prepare()
        do {
            try engine.start()
        } catch {
            lastError = "Could not start the microphone."
            stopListening()
            return
        }

        taskStartedAt = Date()
        task = recognizer.recognitionTask(
            with: request,
            resultHandler: Self.makeResultHandler(owner: self, generation: generation)
        )
        isListening = true
    }

    private func handleResult(text: String?, isFinal: Bool, failed: Bool, generation gen: Int) {
        guard gen == generation else { return }

        if let text, !text.isEmpty {
            switch mode {
            case .dictation:
                transcript = text
            case .killWord:
                if !stopFired, Self.containsStopWord(text) {
                    stopFired = true
                    let callback = onStopCommand
                    stopListening()
                    callback?()
                    return
                }
            case .idle:
                break
            }
        }

        guard isFinal || failed else { return }
        switch mode {
        case .dictation:
            stopDictation()
        case .killWord:
            restartContinuousListening()
        case .idle:
            break
        }
    }

    /// Apple recognition tasks end after about a minute (or on silence); start a fresh one.
    private func restartContinuousListening() {
        guard wantContinuous else { return }
        if Date().timeIntervalSince(taskStartedAt) < 1.0 {
            rapidFailures += 1
            if rapidFailures >= 5 {
                lastError = "Voice stop stopped: speech recognition keeps failing."
                stopListening()
                return
            }
        } else {
            rapidFailures = 0
        }
        teardownRecognition()
        isListening = false
        let expected = generation
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard let self, self.generation == expected, self.mode == .killWord, self.wantContinuous else { return }
            self.beginRecognition()
        }
    }

    nonisolated private static func containsStopWord(_ text: String) -> Bool {
        let words = text.lowercased()
            .split(whereSeparator: { !$0.isLetter })
            .suffix(3)
            .map(String.init)
        return words.contains("stop") || words.contains("abort")
    }
}
