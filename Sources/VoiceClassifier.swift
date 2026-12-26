import Foundation
import AVFoundation
import Speech

@MainActor
final class VoiceNoteRecorder: ObservableObject {
    static let shared = VoiceNoteRecorder()

    @Published var isListening: Bool = false
    @Published var activeTargetId: UUID? = nil
    @Published var liveTranscript: String = ""
    @Published var errorMessage: String? = nil

    private var audioEngine: AVAudioEngine?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var silenceTimer: Timer?
    private var onComplete: ((String) -> Void)?
    private var dynamicVocabularyHints: [String] = []

    /// Proper nouns & technical terms for Apple Speech contextual biasing (from the profile)
    private let baseContextualTerms: [String] = Profile.speechTerms

    /// Phonetic replacements for common Spanish ASR mishearings of English/custom project names
    private let phoneticCorrections: [(pattern: String, replacement: String)] = Profile.speechCorrections

    func updateVocabularyHints(from categories: [CategoryItem]) {
        var terms = Set(baseContextualTerms)
        for cat in categories {
            terms.insert(cat.name)
            for sub in cat.subtopics {
                for seg in sub.split(separator: "/") {
                    let clean = String(seg).trimmingCharacters(in: .whitespacesAndNewlines)
                    if clean.count >= 3 { terms.insert(clean) }
                }
            }
        }
        dynamicVocabularyHints = Array(terms)
    }

    func normalizeProjectVocabulary(_ raw: String) -> String {
        var result = raw
        for (pattern, replacement) in phoneticCorrections {
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
                let range = NSRange(result.startIndex..., in: result)
                result = regex.stringByReplacingMatches(in: result, options: [], range: range, withTemplate: replacement)
            }
        }
        return result
    }

    /// The first of these languages that this Mac can transcribe by itself.
    nonisolated static func firstLocal(_ locales: [String], supportsLocal: (String) -> Bool) -> String? {
        locales.first(where: supportsLocal)
    }

    /// Audio never leaves the Mac: without on-device support the request fails instead of using Apple's servers.
    nonisolated static func makeRequest(hints: [String]) -> SFSpeechAudioBufferRecognitionRequest {
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.contextualStrings = hints
        request.requiresOnDeviceRecognition = true
        return request
    }

    private func activeRecognizer() -> SFSpeechRecognizer? {
        let locales = L10n.isSpanish ? ["es-CO", "es-MX", "es-US", "es-ES"] : ["en-US", "en-GB"]
        return Self.firstLocal(locales) {
            SFSpeechRecognizer(locale: Locale(identifier: $0))?.supportsOnDeviceRecognition == true
        }.flatMap { SFSpeechRecognizer(locale: Locale(identifier: $0)) }
    }

    func toggleRecording(for targetId: UUID, onFinished: @escaping (String) -> Void) {
        if isListening && activeTargetId == targetId {
            stopAndFinish()
            return
        }
        if isListening {
            cancelRecording()
        }
        startRecording(for: targetId, onFinished: onFinished)
    }

    func startRecording(for targetId: UUID, onFinished: @escaping (String) -> Void) {
        errorMessage = nil
        liveTranscript = ""
        activeTargetId = targetId
        onComplete = onFinished

        SFSpeechRecognizer.requestAuthorization { [weak self] authStatus in
            Task { @MainActor in
                guard let self else { return }
                guard authStatus == .authorized else {
                    self.errorMessage = L10n.t(
                        "Enable Speech Recognition for Ordivo in System Settings → Privacy & Security.",
                        "Activa el permiso de Reconocimiento de Voz para Ordivo en Configuración del Sistema → Privacidad."
                    )
                    self.activeTargetId = nil
                    return
                }
                self.beginAudioCapture()
            }
        }
    }

    private func beginAudioCapture() {
        guard let recognizer = activeRecognizer() else {
            errorMessage = L10n.t(
                "This Mac cannot transcribe this language offline yet, and Ordivo never sends your voice to a server. Add the language in System Settings → Keyboard → Dictation.",
                "Este Mac aún no puede transcribir este idioma sin conexión, y Ordivo nunca envía tu voz a un servidor. Agrega el idioma en Configuración del Sistema → Teclado → Dictado."
            )
            activeTargetId = nil
            return
        }
        guard recognizer.isAvailable else {
            errorMessage = L10n.t(
                "Speech recognition is not available right now.",
                "El reconocimiento de voz no está disponible en este momento."
            )
            activeTargetId = nil
            return
        }

        let engine = AVAudioEngine()
        let request = Self.makeRequest(hints: dynamicVocabularyHints.isEmpty ? baseContextualTerms : dynamicVocabularyHints)

        let inputNode = engine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            request.append(buffer)
        }

        engine.prepare()
        do {
            try engine.start()
        } catch {
            errorMessage = L10n.t(
                "Could not open microphone: \(error.localizedDescription)",
                "No se pudo abrir el micrófono: \(error.localizedDescription)"
            )
            activeTargetId = nil
            return
        }

        self.audioEngine = engine
        self.recognitionRequest = request
        self.isListening = true

        self.recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            Task { @MainActor in
                guard let self else { return }
                if let res = result {
                    let text = res.bestTranscription.formattedString
                    if !text.isEmpty {
                        self.liveTranscript = self.normalizeProjectVocabulary(text)
                        self.resetSilenceTimer()
                    }
                    if res.isFinal {
                        self.stopAndFinish()
                    }
                }
                if error != nil && self.isListening {
                    self.stopAndFinish()
                }
            }
        }

        // Initial 7s timeout if user doesn't speak
        resetSilenceTimer(delay: 7.0)
    }

    private func resetSilenceTimer(delay: TimeInterval = 2.0) {
        silenceTimer?.invalidate()
        silenceTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            Task { @MainActor in
                self?.stopAndFinish()
            }
        }
    }

    func stopAndFinish() {
        guard isListening else { return }
        silenceTimer?.invalidate()
        silenceTimer = nil

        audioEngine?.stop()
        audioEngine?.inputNode.removeTap(onBus: 0)
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()

        audioEngine = nil
        recognitionRequest = nil
        recognitionTask = nil

        let captured = normalizeProjectVocabulary(liveTranscript.trimmingCharacters(in: .whitespacesAndNewlines))
        let callback = onComplete
        isListening = false
        activeTargetId = nil
        onComplete = nil

        if !captured.isEmpty {
            callback?(captured)
        }
    }

    func cancelRecording() {
        silenceTimer?.invalidate()
        silenceTimer = nil
        audioEngine?.stop()
        audioEngine?.inputNode.removeTap(onBus: 0)
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()
        audioEngine = nil
        recognitionRequest = nil
        recognitionTask = nil
        isListening = false
        activeTargetId = nil
        liveTranscript = ""
        onComplete = nil
    }
}
