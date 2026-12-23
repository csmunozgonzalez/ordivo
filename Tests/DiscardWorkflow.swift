import Foundation

// What can go: suggestions only when they are certain, temporaries that reach their date, the Trash and the way back.
// In this build TrashBin uses a folder of the test, never the real Trash.
@main
struct DiscardWorkflow {
    static let fm = FileManager.default
    static let day = 86_400.0

    @MainActor
    static func main() async throws {
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        var number = 0
        func folder(_ name: String) throws -> URL {
            number += 1
            let url = root.appendingPathComponent("\(number)-\(name)")
            try fm.createDirectory(at: url, withIntermediateDirectories: true)
            return url
        }
        @discardableResult func write(_ url: URL, _ text: String, age days: Double = 0) throws -> URL {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
            if days > 0 { try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-days * day)], ofItemAtPath: url.path) }
            return url
        }
        func app(_ folder: URL, _ name: String, version: String) throws {
            let contents = folder.appendingPathComponent("\(name).app/Contents")
            try fm.createDirectory(at: contents, withIntermediateDirectories: true)
            try PropertyListSerialization.data(fromPropertyList: ["CFBundleName": "Interno", "CFBundleShortVersionString": version], format: .xml, options: 0)
                .write(to: contents.appendingPathComponent("Info.plist"))
        }
        func run(_ tool: String, _ args: [String], in folder: URL) throws {
            let p = Process(); p.executableURL = URL(fileURLWithPath: tool); p.arguments = args; p.currentDirectoryURL = folder
            p.standardOutput = FileHandle.nullDevice
            try p.run(); p.waitUntilExit(); precondition(p.terminationStatus == 0, tool)
        }
        func scan(_ folder: URL, _ memory: DiscardMemory = .init(), apps: [InstalledApp] = [], after days: Double = 0) -> [DiscardSuggestion] {
            DiscardScanner.scan(folder: folder, memory: memory, apps: apps, now: Date().addingTimeInterval(days * day))
        }
        func names(_ list: [DiscardSuggestion]) -> [String] { list.map(\.url.lastPathComponent).sorted() }

        // 1. Installers: the name has to be the same app, and the app has to be newer than the installer.
        precondition(InstallerName("Claude-Duet-1.261214").key == InstallerName("Claude Duet").key)
        precondition(InstallerName("Figma-arm64 (1)").key == "figma" && InstallerName("Docker_v4.30.0_mac").key == "docker")
        precondition(InstallerName("12.4").key == nil && InstallerName("Docker_v4.30.0").version == "4.30.0")
        precondition(InstallerName.isAtLeast("1.10", "1.9") && !InstallerName.isAtLeast("1.9", "1.10"))
        let installers = try folder("instaladores"), apps = try folder("apps")
        try app(apps, "Vieja", version: "1.0")
        try app(apps, "Al Día", version: "3.2")
        try await Task.sleep(for: .milliseconds(1100))
        for name in ["Claude-Duet-1.261214.dmg", "Vieja-2.0.dmg", "Al-Dia-3.2.dmg", "Otra Cosa.dmg", "Claude.dmg"] { try write(installers.appendingPathComponent(name), name) }
        try await Task.sleep(for: .milliseconds(1100))
        try app(apps, "Claude Duet", version: "0.9")
        let installed = InstalledApp.all(in: [apps])
        precondition(installed.count == 3)
        // "Vieja 2.0" is an update that was not installed yet; "Claude" is another app.
        precondition(names(scan(installers, apps: installed)) == ["Al-Dia-3.2.dmg", "Claude-Duet-1.261214.dmg"], "\(names(scan(installers, apps: installed)))")
        precondition(scan(installers, apps: installed).allSatisfy { $0.isSure && $0.kind == .installer })
        print("OK · instaladores")

        // 2. ZIP files: only when everything inside is already there, with the same size.
        let zips = try folder("zips")
        for name in ["informe/a.txt", "informe/sub/b.txt", "suelto.txt", "parcial/a.txt", "parcial/b.txt"] { try write(zips.appendingPathComponent(name), "contenido de \(name)") }
        try run("/usr/bin/zip", ["-rq", "informe.zip", "informe"], in: zips)
        try run("/usr/bin/zip", ["-q", "uno.zip", "suelto.txt"], in: zips)
        try run("/usr/bin/zip", ["-rq", "parcial.zip", "parcial"], in: zips)
        try run("/usr/bin/zip", ["-rq", "cambiado.zip", "informe"], in: zips)
        try fm.removeItem(at: zips.appendingPathComponent("parcial/b.txt"))
        try write(zips.appendingPathComponent("roto.zip"), "PK no soy un zip")
        precondition(names(scan(zips)) == ["cambiado.zip", "informe.zip", "uno.zip"], "\(names(scan(zips)))")
        let edited = scan(zips).first { $0.url.lastPathComponent == "informe.zip" }!
        try fm.removeItem(at: zips.appendingPathComponent("cambiado.zip"))   // the same bytes as informe.zip: it would be a copy
        try write(zips.appendingPathComponent("informe/a.txt"), "ahora es más largo, lo edité")
        precondition(names(scan(zips)) == ["uno.zip"], "un archivo editado ya no está en el ZIP")
        precondition(!DiscardScanner.stillHolds(edited, memory: .init(), apps: { [] }))
        print("OK · ZIP")

        // 3. Copies, lock files and captures. Documents, photos, videos and code are never suggested for being old.
        let mixed = try folder("mezcla")
        try write(mixed.appendingPathComponent("Contrato (1).pdf"), "mismo contrato")
        try write(mixed.appendingPathComponent("Contrato.pdf"), "mismo contrato")
        try write(mixed.appendingPathComponent("Parecido.pdf"), "otro contrato!")
        try write(mixed.appendingPathComponent("~$ntrato.docx"), "bloqueo", age: 3)
        try write(mixed.appendingPathComponent("~$bierto.docx"), "bloqueo")
        try write(mixed.appendingPathComponent("Screenshot 2026-12-15 at 1.26.37 PM.png"), "imagen")
        for name in ["tesis.docx", "foto.jpg", "video.mov", "clave.pem", "datos.json", "reunion.ics"] { try write(mixed.appendingPathComponent(name), name, age: 900) }
        try fm.createDirectory(at: mixed.appendingPathComponent("Proyecto"), withIntermediateDirectories: true)
        try write(mixed.appendingPathComponent("Proyecto/Contrato.pdf"), "mismo contrato")
        precondition(names(scan(mixed)) == ["Contrato (1).pdf", "~$ntrato.docx"], "\(names(scan(mixed)))")
        precondition(scan(mixed).first { $0.kind == .copy }?.witness?.lastPathComponent == "Contrato.pdf")
        let later = scan(mixed, after: 900)
        precondition(names(later) == ["Contrato (1).pdf", "Screenshot 2026-12-15 at 1.26.37 PM.png", "~$bierto.docx", "~$ntrato.docx"], "\(names(later))")
        precondition(later.filter { !$0.isSure }.map(\.kind) == [.screenshot] && later.last?.kind == .screenshot)
        precondition(scan(mixed, after: 2).allSatisfy(\.isSure), "una captura de dos días no se pregunta")
        print("OK · copias, restos y capturas")

        // 4. Habits: three discards of a type make it a question, never a sure one; "keep always" silences it.
        var memory = DiscardMemory()
        for _ in 0..<2 { memory.vote("ext:ics", 1) }
        precondition(!names(scan(mixed, memory, after: 2)).contains("reunion.ics"))
        memory.vote("ext:ics", 1)
        memory.vote("ext:docx", 5); memory.vote("ext:jpg", 5)
        let habit = scan(mixed, memory, after: 2).filter { $0.kind == .habit }
        precondition(names(habit) == ["reunion.ics"] && !habit[0].isSure, "\(names(habit))")
        memory.alwaysKeep = ["ext:ics", "copy"]
        precondition(names(scan(mixed, memory, after: 2)) == ["~$bierto.docx", "~$ntrato.docx"])
        memory.suggests = false
        precondition(scan(mixed, memory, after: 900).isEmpty)
        precondition(DiscardScanner.habitTopic(URL(fileURLWithPath: "/a/b.pdf")) == nil && DiscardScanner.habitTopic(URL(fileURLWithPath: "/a/b")) == nil)
        print("OK · costumbres y reglas")

        // 5. In the app: what can go is not counted as missing a place.
        let downloads = try folder("Descargas"), target = try folder("Organizado")
        for name in ["Factura.pdf", "Factura copia.pdf"] { try write(downloads.appendingPathComponent(name), "factura de prueba") }
        try await Task.sleep(for: .milliseconds(20))
        for name in ["tiquete.pdf", "boleta.pdf", "notas.bin"] { try write(downloads.appendingPathComponent(name), name) }
        var snapshot = FileOrganizerService.shared.loadSnapshot()
        snapshot.settings.watchFolderPath = downloads.path
        snapshot.settings.destinationRootPath = target.path
        snapshot.settings.aiProvider = .none
        let state = AppState(testSnapshot: snapshot, documentCache: nil)
        func settle() async throws {
            for _ in 0..<600 where state.isScanningBatch || state.readingDocuments { try await Task.sleep(for: .milliseconds(20)) }
        }
        func rescan() async throws { state.scanExistingDownloads(); try await settle() }
        func file(_ name: String) -> URL { downloads.appendingPathComponent(name) }
        func here(_ name: String) -> Bool { fm.fileExists(atPath: file(name).path) }
        func waiting() -> [String] { state.batchItems.map(\.filename).sorted() }
        try await rescan()
        precondition(waiting() == ["Factura.pdf", "boleta.pdf", "notas.bin", "tiquete.pdf"], "\(waiting())")
        precondition(names(state.sureDiscards) == ["Factura copia.pdf"])

        // Discard, history and undo. A destination the user chose for another file survives all of it.
        let chosenBefore = state.batchItems.first { $0.filename == "notas.bin" }!
        state.updateBatchCategory(itemId: chosenBefore.id, newCategory: state.categories[1].name)
        func choice() -> Bool { state.batchItems.first { $0.filename == "notas.bin" }.map { $0.userOverridden && $0.selectedCategory == state.categories[1].name } == true }
        let notice = await state.discard(state.sureDiscards)!
        precondition(notice.records.count == 1 && notice.skipped == 0 && !here("Factura copia.pdf") && here("Factura.pdf"))
        let record = state.moveHistory[0]
        precondition(record.discardReason?.contains("Factura.pdf") == true && fm.fileExists(atPath: record.destinationPath) && record.category == "Papelera")
        let coded = try JSONDecoder().decode(MoveRecord.self, from: JSONEncoder().encode(record))
        precondition(coded.discardReason == record.discardReason && coded.discardIdentity == record.discardIdentity)
        precondition(state.totalSamples == 0, "borrar no enseña carpetas")
        await state.undoDiscard(notice.records)
        try await settle()
        precondition(here("Factura copia.pdf") && state.moveHistory[0].undone)
        precondition(state.sureDiscards.isEmpty && waiting().contains("Factura copia.pdf"), "lo devuelto no se vuelve a sugerir")
        precondition(choice(), "deshacer no olvida los destinos elegidos")
        await state.refreshDiscards()
        precondition(state.sureDiscards.isEmpty && waiting().count == 5)
        print("OK · borrar y deshacer")

        // The evidence is checked again: if the copy that stays is gone, nothing is sent.
        try write(file("Plano.pdf"), "plano"); try await Task.sleep(for: .milliseconds(20)); try write(file("Plano (1).pdf"), "plano")
        try await rescan()
        let stale = state.sureDiscards
        precondition(names(stale) == ["Plano (1).pdf"])
        try fm.removeItem(at: file("Plano.pdf"))
        let refused = await state.discard(stale)!
        precondition(refused.records.isEmpty && refused.skipped == 1 && here("Plano (1).pdf"), "se queda la única copia")
        try fm.removeItem(at: file("Plano (1).pdf"))

        // 6. Temporaries: nothing before the date; then to the Trash, with its notice.
        try await rescan()
        var toasts = 0
        state.onShowDiscardToast = { toasts += $0.count }
        state.markTemporary([file("tiquete.pdf"), file("boleta.pdf"), file("notas.bin")], days: 7)
        precondition(state.discardMemory.marks.count == 3 && !waiting().contains("tiquete.pdf"))
        let saved = try DiscardStore().load()
        precondition(saved.marks.count == 3, "sobrevive a cerrar la app")
        let early = await state.expireTemporaries(now: Date().addingTimeInterval(6 * day))
        precondition(early.isEmpty && here("tiquete.pdf"))
        try await rescan()
        precondition(!waiting().contains("tiquete.pdf") && state.sureDiscards.isEmpty, "un temporal no cuenta como pendiente")
        try write(file("boleta.pdf"), "la edité, ya no es temporal")     // changed after marking
        try fm.moveItem(at: file("notas.bin"), to: target.appendingPathComponent("notas.bin"))   // moved by the user
        let expired = await state.expireTemporaries(now: Date().addingTimeInterval(7 * day + 60))
        precondition(expired.map(\.filename) == ["tiquete.pdf"] && !here("tiquete.pdf") && expired[0].wasAutoMoved && toasts == 1)
        precondition(here("boleta.pdf") && fm.fileExists(atPath: target.appendingPathComponent("notas.bin").path))
        precondition(state.discardMemory.marks.map(\.url.lastPathComponent) == ["boleta.pdf"])
        precondition(state.discardNotice?.automatic == true)
        await state.refreshDiscards(now: Date().addingTimeInterval(8 * day))
        precondition(state.discardSuggestions.map(\.kind) == [.changedTemporary], "\(state.discardSuggestions.map(\.kind))")
        state.keepFiles([file("boleta.pdf")])
        precondition(state.discardMemory.marks.isEmpty && state.discardSuggestions.isEmpty && here("boleta.pdf"))
        await state.undoDiscard(expired.map(\.id))
        try await settle()
        precondition(here("tiquete.pdf") && waiting().contains("tiquete.pdf"))
        print("OK · temporales")

        // Deleted by hand: it leaves the list at once; on a disk that is not connected it stays.
        state.markTemporary([file("Factura copia.pdf")], days: 30)
        try fm.removeItem(at: file("Factura copia.pdf"))
        let unplugged = try write(try folder("disco").appendingPathComponent("a.txt"), "en otro disco")
        state.markTemporary([unplugged], days: 30)
        try fm.removeItem(at: unplugged.deletingLastPathComponent())
        state.forgetMissingTemporaries()
        precondition(state.discardMemory.marks.map(\.path) == [unplugged.path], "\(state.discardMemory.marks.map(\.path))")
        state.editDiscardMemory { $0.marks = [] }

        // 7. The Trash was emptied, or now holds another file with that name: undo says so and touches nothing.
        await state.discardByHand([file("tiquete.pdf")])
        let byHand = state.moveHistory[0]
        precondition(!here("tiquete.pdf") && byHand.discardReason == "Lo borraste tú")
        try fm.removeItem(atPath: byHand.destinationPath)
        try write(URL(fileURLWithPath: byHand.destinationPath), "otro archivo con el mismo nombre")
        await state.undoDiscard([byHand.id])
        precondition(!here("tiquete.pdf") && state.statusBanner?.contains("ya no estaban") == true && !state.moveHistory[0].undone, state.statusBanner ?? "-")
        print("OK · Papelera vaciada")

        // 8. Cloud folders are left alone, and a list that cannot be read never deletes nor is overwritten.
        let cloud = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/CloudStorage/GoogleDrive-prueba@ejemplo.com/Mi unidad")
        precondition(scan(cloud).isEmpty)
        let voice = try folder("x").appendingPathComponent("Audios_Voz")
        for name in ["a.ogg", "b.ogg"] { try write(voice.appendingPathComponent(name), "misma nota") }
        precondition(scan(voice).isEmpty, "las notas de voz conservan sus copias")
        state.markTemporary([cloud.appendingPathComponent("a.pdf")], days: 1)
        precondition(state.discardMemory.marks.isEmpty && state.statusBanner?.contains("Google Drive") == true)
        let broken = Data("{ roto".utf8)
        try broken.write(to: DiscardStore().file)
        let second = AppState(testSnapshot: snapshot, documentCache: nil)
        second.markTemporary([file("Factura.pdf")], days: 1)
        let nothing = await second.expireTemporaries(now: Date().addingTimeInterval(30 * day)), untouched = try Data(contentsOf: DiscardStore().file)
        precondition(nothing.isEmpty && here("Factura.pdf") && untouched == broken)
        print("OK · nube y lista dañada")
    }
}
