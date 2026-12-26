import Foundation
@testable import OrdivoCore

/// Update notice, on-device dictation and saved-key rules. Nothing here uses the network or the microphone.
@main
enum UpdateCheckerWorkflow {
    static func main() {
        typealias U = UpdateChecker

        // 1. Version order
        precondition(U.isNewer("v1.0.1", than: "1.0.0"))
        precondition(U.isNewer("1.10.0", than: "1.9.9"))
        precondition(!U.isNewer("1.0.1", than: "1.0.1"))
        precondition(!U.isNewer("1.0", than: "1.0.0"))
        precondition(!U.isNewer("0.9.9", than: "1.0.0"))
        precondition(!U.isNewer("latest", than: "1.0.0") && !U.isNewer("", than: "1.0.0"))

        // 2. GitHub's answer
        func answer(_ fields: [String: Any]) -> U.Outcome {
            U.outcome(from: try! JSONSerialization.data(withJSONObject: fields), current: "1.0.1")
        }
        let page = "https://github.com/csmunozgonzalez/ordivo/releases/tag/v1.1.0"
        precondition(answer(["tag_name": "v1.1.0", "html_url": page]) == .available(.init(version: "1.1.0", page: URL(string: page)!)))
        precondition(answer(["tag_name": "v1.0.1", "html_url": page]) == .upToDate)
        precondition(answer(["tag_name": "v2.0.0", "prerelease": true]) == .upToDate)
        precondition(answer(["tag_name": "v2.0.0", "draft": true]) == .upToDate)
        precondition(answer(["message": "Not Found"]) == .failed)
        precondition(U.outcome(from: Data("<html>".utf8), current: "1.0.1") == .failed)

        // 3. The download button only opens this project's releases
        for bad in ["https://example.com/csmunozgonzalez/ordivo/releases/x", "http://github.com/csmunozgonzalez/ordivo/releases/x",
                    "https://github.com/other/ordivo/releases/x", "file:///Applications", "https://github.com.example.com/csmunozgonzalez/ordivo/releases/x"] {
            precondition(U.safePage(bad) == U.releasesPage, bad)
        }
        precondition(U.safePage(nil) == U.releasesPage)

        // 4. Once a day, and never when it is turned off
        let suite = "UpdateCheckerWorkflow.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        precondition(U.isDue(defaults, now: now))
        defaults.set(now.timeIntervalSince1970, forKey: U.lastCheckKey)
        precondition(!U.isDue(defaults, now: now.addingTimeInterval(3600)))
        precondition(U.isDue(defaults, now: now.addingTimeInterval(25 * 3600)))
        defaults.set(false, forKey: U.automaticKey)
        precondition(!U.isDue(defaults, now: now.addingTimeInterval(25 * 3600)))

        // 5. Dictation: every request stays on this Mac, and a language without local support is skipped
        precondition(VoiceNoteRecorder.makeRequest(hints: ["Ordivo"]).requiresOnDeviceRecognition)
        precondition(VoiceNoteRecorder.firstLocal(["es-CO", "es-MX"], supportsLocal: { $0 == "es-MX" }) == "es-MX")
        precondition(VoiceNoteRecorder.firstLocal(["es-CO", "es-MX"], supportsLocal: { _ in false }) == nil)

        // 6. Saved keys are read, and Ollama Cloud contacted, only for the AI that needs them
        var s = AppSettings.makeDefault()
        s.ollamaAPIKey = "test-key"
        precondition(s.aiProvider == .ollama && s.secretInUse == nil && s.ollamaKeyInUse.isEmpty && s.ollamaCloudURLInUse == nil)
        s.ollamaBaseURL = "https://ollama.example.com"
        precondition(s.secretInUse == .ollamaAPIKey && s.ollamaKeyInUse == "test-key" && s.ollamaCloudURLInUse == nil)
        s.aiProvider = .ollamaCloud
        s.ollamaCloudUseLocalProxy = true
        precondition(s.secretInUse == nil && s.ollamaKeyInUse.isEmpty && s.ollamaCloudURLInUse != nil)
        s.ollamaCloudUseLocalProxy = false
        precondition(s.secretInUse == .ollamaAPIKey && s.ollamaKeyInUse == "test-key")
        s.aiProvider = .gemini
        precondition(s.secretInUse == .geminiAPIKey && s.ollamaKeyInUse.isEmpty && s.ollamaCloudURLInUse == nil)
        s.aiProvider = .none
        precondition(s.secretInUse == nil && s.ollamaCloudURLInUse == nil)

        print("UpdateCheckerWorkflow: OK")
    }
}
