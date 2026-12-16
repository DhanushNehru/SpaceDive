import AVFoundation
import Speech

/// Turns speech into text with the recognizer built into macOS. Audio stays on this Mac and is never saved.
@MainActor
final class Voice {
    private var engine: AVAudioEngine?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var recognizer: SFSpeechRecognizer?
    private var task: SFSpeechRecognitionTask?

    /// Calls `heard` with everything said so far, each time it changes.
    func start(_ heard: @escaping @MainActor (String) -> Void) async throws {
        guard await AVCaptureDevice.requestAccess(for: .audio), await Self.speechAllowed() else {
            throw Brain.Failure(errorDescription: "To use your voice, turn on SpaceDive under Microphone and Speech Recognition in System Settings › Privacy & Security.")
        }
        guard let recognizer = Self.offlineRecognizer() else {
            throw Brain.Failure(errorDescription: "Offline English speech isn't installed. Turn on Dictation with English in System Settings › Keyboard to download it.")
        }
        stop()
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true      // never fall back to Apple's servers
        request.shouldReportPartialResults = true
        let engine = AVAudioEngine()
        try Self.record(engine, into: request)
        self.engine = engine
        self.request = request
        self.recognizer = recognizer
        task = Self.recognize(recognizer, request) { [weak self] text in
            Task { @MainActor in if self?.request === request { heard(text) } }   // ignore results that arrive after stop()
        }
    }

    func stop() {
        engine?.stop()
        engine?.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        task?.cancel()
        (engine, request, recognizer, task) = (nil, nil, nil, nil)
    }

    /// English only for now. Uses the user's own region if its offline files are installed, then US, then any other.
    static func offlineRecognizer() -> SFSpeechRecognizer? {
        let english = SFSpeechRecognizer.supportedLocales().map(\.identifier).filter { $0.hasPrefix("en-") }.sorted()
        let ids = ["en-\(Locale.current.region?.identifier ?? "US")", "en-US"] + english
        return ids.lazy.filter(english.contains)
            .compactMap { SFSpeechRecognizer(locale: Locale(identifier: $0)) }.first { $0.supportsOnDeviceRecognition }
    }

    // These callbacks arrive on background threads, so they are set up outside the main actor.

    private nonisolated static func speechAllowed() async -> Bool {
        await withCheckedContinuation { c in SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) } }
    }

    private nonisolated static func record(_ engine: AVAudioEngine, into request: SFSpeechAudioBufferRecognitionRequest) throws {
        let format = engine.inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw Brain.Failure(errorDescription: "No microphone found") }
        engine.inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in request.append(buffer) }
        engine.prepare()
        try engine.start()
    }

    private nonisolated static func recognize(_ r: SFSpeechRecognizer, _ request: SFSpeechRecognitionRequest,
                                              _ heard: @escaping @Sendable (String) -> Void) -> SFSpeechRecognitionTask {
        r.recognitionTask(with: request) { result, _ in
            if let text = result?.bestTranscription.formattedString, !text.isEmpty { heard(text) }
        }
    }
}
