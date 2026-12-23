import Foundation

// First launch: a fresh install asks for the folders and watches nothing until then;
// an existing or unreadable brain.json never shows the window.
// Each case runs in its own process with its own ORDIVO_TEST_HOME.
@main
struct FirstLaunchWorkflow {
    @MainActor
    static func main() async throws {
        let args = CommandLine.arguments
        if args.count == 2, args[1] == "--report" {
            // Child process: report what AppState decides for this data folder.
            let app = AppState()
            print("needsSetup=\(app.needsSetup) watching=\(app.isWatching)")
            return
        }
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        // Settings saved before the key existed belong to an existing user.
        precondition(!AppSettings.makeDefault().hasCompletedSetup)
        var saved = try JSONSerialization.jsonObject(with: JSONEncoder().encode(AppSettings.makeDefault())) as! [String: Any]
        saved.removeValue(forKey: "hasCompletedSetup")
        let old = try JSONDecoder().decode(AppSettings.self, from: JSONSerialization.data(withJSONObject: saved))
        precondition(old.hasCompletedSetup)
        let fresh = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(AppSettings.makeDefault()))
        precondition(!fresh.hasCompletedSetup)

        // Folder rules.
        let downloads = root.appendingPathComponent("Descargas")
        let elsewhere = root.appendingPathComponent("Archivo")
        try fm.createDirectory(at: downloads, withIntermediateDirectories: true)
        precondition(FirstLaunch.problem(watch: downloads.path, destination: elsewhere.path) == nil)
        precondition(FirstLaunch.problem(watch: downloads.path, destination: downloads.appendingPathComponent("Organizado").path) == nil)
        precondition(FirstLaunch.problem(watch: downloads.path, destination: downloads.appendingPathComponent("Ordivo").path) == nil)
        precondition(FirstLaunch.problem(watch: downloads.path, destination: downloads.appendingPathComponent("Mis cosas").path) != nil)
        precondition(FirstLaunch.problem(watch: downloads.path, destination: downloads.path + "/") != nil)
        precondition(FirstLaunch.problem(watch: downloads.path, destination: root.path) != nil)
        precondition(FirstLaunch.problem(watch: downloads.path, destination: "  ") != nil)
        precondition(FirstLaunch.problem(watch: root.appendingPathComponent("no existe").path, destination: elsewhere.path) != nil)
        print("OK · reglas de carpetas")

        // Child processes, one data folder each.
        func report(_ home: URL) throws -> String {
            let child = Process()
            child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
            child.arguments = ["--report"]
            var env = ProcessInfo.processInfo.environment
            env["ORDIVO_TEST_HOME"] = home.path
            child.environment = env
            let out = Pipe()
            child.standardOutput = out
            child.standardError = FileHandle.nullDevice
            try child.run()
            child.waitUntilExit()
            let text = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            return text.split(separator: "\n").last.map(String.init) ?? ""
        }
        func home(_ name: String, brain: Data?) throws -> URL {
            let home = root.appendingPathComponent(name)
            let support = home.appendingPathComponent("Application Support/Ordivo")
            try fm.createDirectory(at: support, withIntermediateDirectories: true)
            if let brain { try brain.write(to: support.appendingPathComponent("brain.json")) }
            return home
        }
        var snapshot = FileOrganizerService(appSupportDir: root.appendingPathComponent("tmp-store")).loadSnapshot()
        var existing = try JSONSerialization.jsonObject(with: JSONEncoder().encode(snapshot)) as! [String: Any]
        var existingSettings = existing["settings"] as! [String: Any]
        existingSettings.removeValue(forKey: "hasCompletedSetup")
        existing["settings"] = existingSettings
        let existingData = try JSONSerialization.data(withJSONObject: existing)

        let first = try report(home("nueva", brain: nil))
        precondition(first == "needsSetup=true watching=false", first)
        let user = try report(home("existente", brain: existingData))
        precondition(user == "needsSetup=false watching=true", user)
        let broken = try report(home("dañada", brain: Data("{ roto".utf8)))
        precondition(broken == "needsSetup=false watching=true", broken)
        snapshot.settings.hasCompletedSetup = false
        let unfinished = try report(home("sin-terminar", brain: JSONEncoder().encode(snapshot)))
        precondition(unfinished == "needsSetup=true watching=false", unfinished)
        print("OK · instalación nueva, existente, dañada y a medias")

        // Completing the window saves the choice and starts watching.
        let app = AppState()
        precondition(app.needsSetup && !app.isWatching)
        app.completeSetup(watchFolder: downloads.path, destination: downloads.appendingPathComponent("Mis cosas").path, aboutYou: "")
        precondition(app.needsSetup && !app.isWatching, "Un destino no válido no se acepta")
        app.completeSetup(watchFolder: downloads.path, destination: elsewhere.path, aboutYou: "  Diseño gráfico para tiendas  ")
        precondition(!app.needsSetup && app.isWatching)
        precondition(fm.fileExists(atPath: elsewhere.path))
        let stored = FileOrganizerService.shared.loadSnapshot().settings
        precondition(stored.hasCompletedSetup && stored.watchFolderPath == downloads.path && stored.destinationRootPath == elsewhere.path)
        precondition(stored.userContext == "Diseño gráfico para tiendas")
        while app.isScanningBatch { try await Task.sleep(nanoseconds: 20_000_000) }
        print("OK · guardar la elección y empezar a vigilar")
    }
}
