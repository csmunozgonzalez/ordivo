import Foundation

// Uses only temporary folders and its own brain.json. Never opens the real one.
@main
struct BrainSyncWorkflow {
    static func main() throws {
        // Child process used to check that the lock works between processes.
        if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--hold" {
            FileOrganizerService(appSupportDir: URL(fileURLWithPath: CommandLine.arguments[2])).withBrainLock {
                print("ok")
                fflush(stdout)
                Thread.sleep(forTimeInterval: 1.5)
            }
            return
        }

        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        func write(_ url: URL) throws {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("Ordivo \(url.lastPathComponent)".utf8).write(to: url)
        }

        // 1. Category, subtopic and name never lead outside the destination.
        let organizer = FileOrganizerService(appSupportDir: root.appendingPathComponent("support"))
        let dest = root.appendingPathComponent("dest")
        try fm.createDirectory(at: dest, withIntermediateDirectories: true)
        let folder = try organizer.destinationFolder(root: dest, category: "..", subtopic: "../../fuera/./x")
        precondition(FileOrganizerService.isInside(folder, root: dest))
        // /private/tmp exists: the check must not depend on whether a path exists.
        let tmp = URL(fileURLWithPath: "/private/tmp", isDirectory: true)
        precondition(FileOrganizerService.isInside(tmp.appendingPathComponent("Ordivo-\(UUID().uuidString)/Cat"), root: tmp))
        precondition(!FileOrganizerService.isInside(tmp.appendingPathComponent("Cat/../../etc"), root: tmp))
        precondition(!FileOrganizerService.isInside(tmp, root: tmp) && !FileOrganizerService.isInside(URL(fileURLWithPath: "/private/tmpx/a"), root: tmp))
        let invoice = root.appendingPathComponent("factura.pdf")
        try write(invoice)
        let (moved, notStaged) = try organizer.organizeItem(sourceURL: invoice, category: "..", subtopic: "../..",
            newFilename: "..", destinationRootPath: dest.path, wasAutoMoved: false)
        let movedURL = URL(fileURLWithPath: moved.destinationPath)
        precondition(notStaged == nil && FileOrganizerService.isInside(movedURL, root: dest))
        precondition(movedURL.lastPathComponent == "factura.pdf" && fm.fileExists(atPath: movedURL.path))
        let photo = root.appendingPathComponent("foto.jpg")
        try write(photo)
        let (_, staged) = try organizer.organizeItem(sourceURL: photo, category: "../..", subtopic: "..",
            destinationRootPath: "/Volumes/Ordivo-\(UUID().uuidString)/Organizado", wasAutoMoved: false)
        precondition(staged != nil && FileOrganizerService.isInside(URL(fileURLWithPath: staged!.stagedPath), root: organizer.stagingDir))
        print("OK · destino, subcarpeta y nombre sin salir de la carpeta")

        // 2. The MCP server only organizes from known folders, never hidden ones or links to them.
        let home = root.appendingPathComponent("home")
        let key = home.appendingPathComponent(".ssh/id_ed25519")
        let report = home.appendingPathComponent("Downloads/informe.pdf")
        let hidden = home.appendingPathComponent("Downloads/.oculta/nota.pdf")
        let keychain = home.appendingPathComponent("Library/Keychains/login.keychain-db")
        let inbox = home.appendingPathComponent("Proyectos/Entrada/plano.pdf")
        for url in [key, report, hidden, keychain, inbox] { try write(url) }
        let link = home.appendingPathComponent("Downloads/llave")
        try fm.createSymbolicLink(at: link, withDestinationURL: key)
        var settings = AppSettings.makeDefault()
        settings.watchFolderPath = home.path // Too broad: ignored.
        func allowed(_ url: URL) -> Bool { OrdivoMCPServer.isAllowedSource(url, settings: settings, home: home) }
        precondition(allowed(report))
        precondition(!allowed(key) && !allowed(hidden) && !allowed(link) && !allowed(keychain) && !allowed(inbox))
        precondition(!allowed(URL(fileURLWithPath: "/etc/hosts")))
        settings.watchFolderPath = inbox.deletingLastPathComponent().path
        precondition(allowed(inbox) && !allowed(key))
        print("OK · carpetas permitidas, ocultas, enlaces y llavero")

        // 3. What the MCP server saves reaches the open app instead of being overwritten.
        let shared = root.appendingPathComponent("brain")
        let app = FileOrganizerService(appSupportDir: shared)
        let mcp = FileOrganizerService(appSupportDir: shared)
        func record(_ name: String, _ offset: TimeInterval) -> MoveRecord {
            MoveRecord(filename: name, sourcePath: "/origen/\(name)", destinationPath: "/destino/\(name)", category: "Cat",
                       timestamp: Date().addingTimeInterval(offset), wasAutoMoved: false, wasStaged: false)
        }
        let old = record("antiguo.pdf", -60)
        let cat = CategoryItem(name: "Cat", icon: "folder", colorHex: "0A84FF", keywords: [], extensions: [], subtopics: ["Uno"])
        var memory = BrainSnapshot(categories: [cat], samples: [], explicitRules: [], moveHistory: [old], stagedItems: [],
                                   totalAutoMoves: 0, totalAICalls: 0, totalUndos: 0, settings: settings)
        precondition(app.saveSnapshot(memory))
        var stamp = app.brainStamp()
        var base = BrainSyncBase(memory)
        precondition(app.snapshotIfChanged(since: stamp) == nil)

        // The app keeps working: a newer move it has not saved yet.
        let local = record("local.pdf", 10)
        memory.moveHistory.insert(local, at: 0)
        // Meanwhile the MCP server moves a file, stages another, undoes the old move and adds a subtopic.
        let remote = record("remoto.pdf", 0)
        let remoteStaged = StagedItem(id: UUID(), filename: "cola.mov", renamedTo: nil, stagedPath: "/staging/cola.mov",
            originalDownloadsPath: "/origen/cola.mov", targetCategory: "Cat", targetSubtopic: nil,
            desiredRootPath: "/Volumes/Disco", timestamp: Date())
        try mcp.updateSnapshot { latest in
            latest.moveHistory.insert(remote, at: 0)
            latest.moveHistory[latest.moveHistory.firstIndex { $0.id == old.id }!].undone = true
            latest.totalUndos += 1
            latest.categories[0].subtopics.append("Nueva")
            latest.stagedItems.append(remoteStaged)
        }
        guard let (disk, diskStamp) = app.snapshotIfChanged(since: stamp) else { fatalError("No se detectó el cambio del MCP") }
        let changes = ExternalBrainChanges(disk: disk, base: base)
        precondition(changes.moves.map(\.id) == [remote.id] && changes.undoneMoves == [old.id] && changes.undos == 1)
        precondition(changes.staged.map(\.id) == [remoteStaged.id] && changes.subtopics.map(\.subtopic) == ["Nueva"])
        changes.apply(history: &memory.moveHistory, staged: &memory.stagedItems)
        changes.apply(history: &memory.moveHistory, staged: &memory.stagedItems)
        precondition(memory.moveHistory.map(\.id) == [local.id, remote.id, old.id], "Orden o duplicados en el historial")
        precondition(memory.moveHistory[2].undone && memory.stagedItems.map(\.id) == [remoteStaged.id])
        stamp = diskStamp
        base = BrainSyncBase(disk)
        precondition(app.saveSnapshot(memory))
        stamp = app.brainStamp()
        base = BrainSyncBase(memory)
        precondition(app.snapshotIfChanged(since: stamp) == nil && ExternalBrainChanges(disk: memory, base: base).isEmpty)
        print("OK · movimientos, deshacer, cola y subcarpetas del MCP con la app abierta")

        // An unreadable brain.json is never replaced.
        let corrupt = Data("{".utf8)
        try corrupt.write(to: mcp.brainFileURL)
        do {
            try mcp.updateSnapshot { $0.totalUndos += 1 }
            fatalError("Se escribió sobre un brain.json ilegible")
        } catch {}
        let afterRefusal = try Data(contentsOf: mcp.brainFileURL)
        precondition(afterRefusal == corrupt && app.snapshotIfChanged(since: nil) == nil)

        // 4. The lock also holds between processes.
        let holder = Process()
        holder.executableURL = URL(fileURLWithPath: Bundle.main.executablePath!)
        holder.arguments = ["--hold", shared.path]
        let pipe = Pipe()
        holder.standardOutput = pipe
        try holder.run()
        precondition(String(decoding: pipe.fileHandleForReading.availableData, as: UTF8.self).hasPrefix("ok"))
        let start = Date()
        app.withBrainLock {}
        holder.waitUntilExit()
        precondition(Date().timeIntervalSince(start) > 1, "El bloqueo no esperó al otro proceso")
        print("OK · brain.json ilegible protegido y bloqueo entre procesos")

        // 5. API keys leave brain.json, and the backup is an older version, not the previous change.
        let keys = MemorySecretStore()
        let vault = FileOrganizerService(appSupportDir: root.appendingPathComponent("claves"), secrets: keys)
        let backup = vault.appSupportDir.appendingPathComponent("brain.backup.json")
        var withKey = memory
        withKey.settings.ollamaAPIKey = "clave-de-prueba-ollama"
        withKey.totalUndos = 1
        precondition(vault.saveSnapshot(withKey))
        let saved = try String(contentsOf: vault.brainFileURL, encoding: .utf8)
        precondition(!saved.contains("clave-de-prueba") && keys.value(.ollamaAPIKey) == "clave-de-prueba-ollama")
        precondition(vault.loadSnapshot().settings.ollamaAPIKey.isEmpty && !fm.fileExists(atPath: backup.path))
        withKey.totalUndos = 2
        precondition(vault.saveSnapshot(withKey) && vault.loadSnapshot().totalUndos == 2)
        withKey.totalUndos = 3
        precondition(vault.saveSnapshot(withKey) && vault.loadSnapshot().totalUndos == 3)
        let older = try JSONDecoder().decode(BrainSnapshot.self, from: Data(contentsOf: backup))
        precondition(older.totalUndos == 1, "El respaldo debe conservar la versión anterior a la última hora")
        precondition(!fm.fileExists(atPath: backup.path + ".part"))
        // If the store refuses a key, it stays in brain.json so it is never lost.
        keys.refuses = true
        withKey.settings.geminiAPIKey = "clave-de-prueba-gemini"
        precondition(vault.saveSnapshot(withKey) && vault.loadSnapshot().settings.geminiAPIKey == "clave-de-prueba-gemini")
        print("OK · claves fuera de brain.json, sin pérdida si el Llavero las rechaza, respaldo de hasta una hora")

        // 6. Offline indexes are read from Application Support; newer copies next to the app are brought in.
        let indexStore = FileOrganizerService(appSupportDir: root.appendingPathComponent("app-support"))
        let oldPlace = root.appendingPathComponent("junto-a-la-app/.ordivo-local")
        try fm.createDirectory(at: oldPlace, withIntermediateDirectories: true)
        func index() -> URL { LocalIndex.url("deep-v1.json", store: indexStore, legacyFolder: oldPlace) }
        func text(_ url: URL) -> String? { try? String(contentsOf: url, encoding: .utf8) }
        let target = index()
        precondition(target.path.hasPrefix(indexStore.appSupportDir.path) && !fm.fileExists(atPath: target.path))
        let legacy = oldPlace.appendingPathComponent("deep-v1.json")
        try "antiguo".write(to: legacy, atomically: true, encoding: .utf8)
        precondition(index() == target && text(target) == "antiguo")
        let perms = try fm.attributesOfItem(atPath: target.path)[.posixPermissions] as? Int
        precondition(perms == 0o600, "El índice copiado debe ser privado")
        // A newer index in Application Support (written by analyze.sh) is kept.
        try "nuevo".write(to: target, atomically: true, encoding: .utf8)
        precondition(text(index()) == "nuevo")
        // A newer copy next to the app replaces it.
        try "revisado".write(to: legacy, atomically: true, encoding: .utf8)
        try fm.setAttributes([.modificationDate: Date().addingTimeInterval(60)], ofItemAtPath: legacy.path)
        precondition(text(index()) == "revisado")
        // A link in the old place is ignored.
        try fm.removeItem(at: legacy)
        try fm.createSymbolicLink(at: legacy, withDestinationURL: key)
        try fm.setAttributes([.modificationDate: Date().addingTimeInterval(120)], ofItemAtPath: key.path)
        precondition(text(index()) == "revisado")
        let leftovers = try fm.contentsOfDirectory(atPath: target.deletingLastPathComponent().path).filter { $0.hasSuffix(".part") }
        precondition(leftovers.isEmpty)
        print("OK · índices locales en Application Support, copia privada y más reciente")
    }
}
