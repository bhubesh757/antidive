import AVFoundation
import Foundation
import Speech

/// Native macOS voice command input + spoken feedback (no API keys required).
/// Supports on-device speech recognition when available and immediate spoken "stop" barge-in.
final class VoiceCommandService: NSObject {
    private let audioEngine = AVAudioEngine()
    private let synthesizer = AVSpeechSynthesizer()
    private var speechRecognizer = SFSpeechRecognizer(locale: Locale.current) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var isListening = false

    private static let stopWords: Set<String> = ["stop", "cancel", "abort", "halt", "quit task"]

    func hasMicrophonePermission() -> Bool {
        AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    }

    func hasSpeechPermission() -> Bool {
        SFSpeechRecognizer.authorizationStatus() == .authorized
    }

    func requestPermissions(completion: @escaping (Bool) -> Void) {
        AVCaptureDevice.requestAccess(for: .audio) { micGranted in
            guard micGranted else {
                DispatchQueue.main.async { completion(false) }
                return
            }
            SFSpeechRecognizer.requestAuthorization { status in
                DispatchQueue.main.async {
                    completion(status == .authorized)
                }
            }
        }
    }

    func startListening(
        onTranscript: @escaping (String, Bool) -> Void,
        onStopCommand: @escaping () -> Void,
        onError: @escaping (String) -> Void
    ) {
        stopListening()
        guard let recognizer = speechRecognizer, recognizer.isAvailable else {
            onError("Speech recognizer unavailable")
            return
        }

        requestPermissions { [weak self] granted in
            guard let self else { return }
            guard granted else {
                onError("Grant Microphone & Speech Recognition permissions")
                return
            }
            self.beginRecognition(
                recognizer: recognizer,
                onTranscript: onTranscript,
                onStopCommand: onStopCommand,
                onError: onError
            )
        }
    }

    func stopListening() {
        if audioEngine.isRunning {
            audioEngine.stop()
            audioEngine.inputNode.removeTap(onBus: 0)
        }
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()
        recognitionRequest = nil
        recognitionTask = nil
        isListening = false
    }

    func speak(_ text: String) {
        guard !text.isEmpty else { return }
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        let utterance = AVSpeechUtterance(string: text)
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate
        synthesizer.speak(utterance)
    }

    func stopSpeaking() {
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
    }

    private func beginRecognition(
        recognizer: SFSpeechRecognizer,
        onTranscript: @escaping (String, Bool) -> Void,
        onStopCommand: @escaping () -> Void,
        onError: @escaping (String) -> Void
    ) {
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        if #available(macOS 13.0, *), recognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = true
        }
        recognitionRequest = request

        let inputNode = audioEngine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        guard format.channelCount > 0 else {
            stopListening()
            onError("No microphone input device available")
            return
        }
        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak request] buffer, _ in
            request?.append(buffer)
        }

        audioEngine.prepare()
        do {
            try audioEngine.start()
            isListening = true
        } catch {
            stopListening()
            onError("Could not start microphone")
            return
        }

        recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            if let result {
                let text = result.bestTranscription.formattedString.trimmingCharacters(in: .whitespacesAndNewlines)
                let lowered = text.lowercased()
                let isStop = Self.stopWords.contains(where: { lowered == $0 || lowered.hasSuffix(" \($0)") })
                DispatchQueue.main.async {
                    if isStop {
                        self?.stopSpeaking()
                        onStopCommand()
                    } else {
                        onTranscript(text, result.isFinal)
                    }
                }
            }
            if error != nil || (result?.isFinal ?? false) {
                DispatchQueue.main.async {
                    self?.stopListening()
                }
            }
        }
    }
}
