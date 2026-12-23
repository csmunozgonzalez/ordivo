import Foundation

// Deduplication of a file that comes from Google Drive: a File Provider folder refuses the macOS Trash
// ("no tienes permisos"), so the original goes to Drive's own trash. A local file never leaves except
// through the Trash. Uses a temporary folder; the Trash and Google Drive are simulated.
@main
struct CloudDeduplicationWorkflow {
    static func main() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        // Stand-in for ~/Library/CloudStorage/GoogleDrive-…: everything inside belongs to Google Drive.
        let drive = root.appendingPathComponent("GoogleDrive-prueba/My Drive")
        let driveFolder = drive.appendingPathComponent("Fotos 2026")
        let driveTrash = root.appendingPathComponent("papelera de Drive")
        let macTrash = root.appendingPathComponent("Papelera")
        let downloads = root.appendingPathComponent("Descargas")
        let organized = root.appendingPathComponent("Organizado")
        for dir in [driveFolder, driveTrash, macTrash, downloads] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        func inDrive(_ url: URL) -> Bool { url.standardizedFileURL.path.hasPrefix(drive.standardizedFileURL.path + "/") }

        var trashed: [String] = []
        var removedFromDrive: [String] = []
        var localTrashFails = false
        let discarding = FileOrganizerService.Discarding(
            toTrash: { url in
                if inDrive(url) || localTrashFails {
                    throw CocoaError(.fileWriteNoPermission, userInfo: [NSFilePathErrorKey: url.path])
                }
                try fm.moveItem(at: url, to: macTrash.appendingPathComponent(url.lastPathComponent))
                trashed.append(url.lastPathComponent)
            },
            cloudService: { inDrive($0) ? "Google Drive" : nil },
            removeFromCloud: { url in
                // The only removal that is not the Trash: it must never reach a local file.
                precondition(inDrive(url), "Borrado fuera de Google Drive: \(url.path)")
                try fm.moveItem(at: url, to: driveTrash.appendingPathComponent(url.lastPathComponent))
                removedFromDrive.append(url.lastPathComponent)
            })
        let organizer = FileOrganizerService(appSupportDir: root.appendingPathComponent("support"), discarding: discarding)

        // The organized folder already holds the photos.
        let photo = Data((0..<40_000).map { UInt8($0 % 251) })
        let other = Data(repeating: 9, count: 12_345)
        let target = try organizer.destinationFolder(root: organized, category: "Fotos", subtopic: nil)
        try fm.createDirectory(at: target, withIntermediateDirectories: true)
        let kept = target.appendingPathComponent("IMG_0001.jpg")
        let keptOther = target.appendingPathComponent("IMG_0002.jpg")
        try photo.write(to: kept)
        try other.write(to: keptOther)
        func organize(_ url: URL) throws -> MoveRecord {
            try organizer.organizeItem(sourceURL: url, category: "Fotos", destinationRootPath: organized.path,
                                       wasAutoMoved: false, deduplicateBySHA256: true).0
        }
        func targetNames() -> [String] { ((try? fm.contentsOfDirectory(atPath: target.path)) ?? []).sorted() }
        func bytes(_ url: URL) -> Data? { try? Data(contentsOf: url) }

        // 1. A photo from Drive identical to one already organized: unified, original in Drive's trash.
        let fromDrive = driveFolder.appendingPathComponent("foto de Drive.jpg")
        try photo.write(to: fromDrive)
        let record = try organize(fromDrive)
        precondition(record.wasDeduplicated && record.originalInCloudTrash == "Google Drive", "\(record)")
        precondition(URL(fileURLWithPath: record.destinationPath).lastPathComponent == "IMG_0001.jpg")
        precondition(!fm.fileExists(atPath: fromDrive.path), "El original sigue en Drive")
        precondition(removedFromDrive == ["foto de Drive.jpg"] && trashed.isEmpty)
        precondition(bytes(driveTrash.appendingPathComponent("foto de Drive.jpg")) == photo)
        precondition(targetNames() == ["IMG_0001.jpg", "IMG_0002.jpg"], "Se creó una copia (2)")
        print("OK · duplicado de Drive unificado, original en la papelera de Drive")

        // 2. A local duplicate still goes to the macOS Trash.
        let fromDownloads = downloads.appendingPathComponent("copia.jpg")
        try other.write(to: fromDownloads)
        let localRecord = try organize(fromDownloads)
        precondition(localRecord.wasDeduplicated && localRecord.originalInCloudTrash == nil)
        precondition(trashed == ["copia.jpg"] && removedFromDrive.count == 1)
        precondition(bytes(macTrash.appendingPathComponent("copia.jpg")) == other)
        print("OK · duplicado local a la Papelera de macOS")

        // 3. If the Trash refuses a local file, nothing is deleted: the move fails and the file stays.
        localTrashFails = true
        let stubborn = downloads.appendingPathComponent("otra copia.jpg")
        try photo.write(to: stubborn)
        var failed = false
        do { _ = try organize(stubborn) } catch { failed = true }
        localTrashFails = false
        precondition(failed, "Un archivo local sin Papelera no debe darse por unificado")
        precondition(bytes(stubborn) == photo, "Se perdió un archivo local")
        precondition(removedFromDrive.count == 1 && trashed == ["copia.jpg"])
        precondition(targetNames() == ["IMG_0001.jpg", "IMG_0002.jpg"])
        print("OK · un archivo local nunca se borra de forma definitiva")

        // 4. If Drive refuses the removal too, the original stays and the error says so.
        let refusing = FileOrganizerService(
            appSupportDir: root.appendingPathComponent("support-2"),
            discarding: .init(toTrash: discarding.toTrash, cloudService: discarding.cloudService,
                              removeFromCloud: { _ in throw CocoaError(.fileWriteNoPermission) }))
        let blocked = driveFolder.appendingPathComponent("bloqueada.jpg")
        try photo.write(to: blocked)
        var message = ""
        do {
            _ = try refusing.organizeItem(sourceURL: blocked, category: "Fotos", destinationRootPath: organized.path,
                                          wasAutoMoved: false, deduplicateBySHA256: true)
        } catch { message = error.localizedDescription }
        precondition(message.contains("Google Drive"), "Mensaje: \(message)")
        precondition(fm.fileExists(atPath: blocked.path))
        try fm.removeItem(at: blocked)
        print("OK · si Drive tampoco lo quita, el original se queda")

        // 5. Undo puts an identical copy back in the Drive folder and leaves the kept file.
        let restored = try organizer.undoMove(record)
        precondition(restored.lastPathComponent == "foto de Drive.jpg")
        precondition(restored.deletingLastPathComponent().standardizedFileURL == driveFolder.standardizedFileURL)
        precondition(bytes(restored) == photo && fm.fileExists(atPath: kept.path))
        try fm.removeItem(at: restored)
        print("OK · Deshacer deja una copia idéntica en la carpeta de Drive")

        // 6. Undo cannot restore when the Drive folder is gone (account disconnected): it says where the original is
        //    and does not create a local folder in its place.
        try fm.moveItem(at: driveFolder, to: root.appendingPathComponent("carpeta apartada"))
        message = ""
        do { _ = try organizer.undoMove(record) } catch { message = error.localizedDescription }
        precondition(message.contains("Ordivo no puede restaurar «foto de Drive.jpg»")
                      && message.contains("papelera de Google Drive"), "Mensaje: \(message)")
        precondition(!fm.fileExists(atPath: driveFolder.path), "Se creó una carpeta local en lugar de la de Drive")
        try fm.moveItem(at: root.appendingPathComponent("carpeta apartada"), to: driveFolder)

        // 7. Nor when Drive does not accept the copy.
        try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: driveFolder.path)
        message = ""
        do { _ = try organizer.undoMove(record) } catch { message = error.localizedDescription }
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: driveFolder.path)
        precondition(message.contains("papelera de Google Drive") && message.contains(kept.lastPathComponent),
                     "Mensaje: \(message)")

        // 8. Nor when the kept file is gone.
        try fm.moveItem(at: kept, to: root.appendingPathComponent("apartada.jpg"))
        message = ""
        do { _ = try organizer.undoMove(record) } catch { message = error.localizedDescription }
        precondition(message.contains("ya no está") && message.contains("papelera de Google Drive"), "Mensaje: \(message)")
        try fm.moveItem(at: root.appendingPathComponent("apartada.jpg"), to: kept)
        print("OK · Deshacer explica dónde recuperar el original cuando no puede restaurarlo")

        // 9. A local deduplicated record is undone as before.
        let localRestored = try organizer.undoMove(localRecord)
        precondition(localRestored.lastPathComponent == "copia.jpg" && bytes(localRestored) == other)
        precondition(fm.fileExists(atPath: keptOther.path))

        // 10. The record keeps where the original went; older records have no such field.
        let decoded = try JSONDecoder().decode(MoveRecord.self, from: JSONEncoder().encode(record))
        precondition(decoded.originalInCloudTrash == "Google Drive" && decoded.wasDeduplicated)
        var old = try JSONSerialization.jsonObject(with: JSONEncoder().encode(localRecord)) as! [String: Any]
        old.removeValue(forKey: "originalInCloudTrash")
        let oldRecord = try JSONDecoder().decode(MoveRecord.self, from: JSONSerialization.data(withJSONObject: old))
        precondition(oldRecord.originalInCloudTrash == nil && oldRecord.wasDeduplicated)

        // 11. Which folders are File Provider domains.
        let home = "/Users/prueba"
        let cases: [(String, String?)] = [
            ("/Library/CloudStorage/GoogleDrive-prueba@example.com/My Drive/Fotos/a.jpg", "Google Drive"),
            ("/Library/CloudStorage/OneDrive-Personal/a.jpg", "OneDrive"),
            ("/Library/CloudStorage/Dropbox/a.jpg", "Dropbox"),
            ("/Library/CloudStorage/Box-Box/a.jpg", "Box"),
            ("/Library/Mobile Documents/com~apple~CloudDocs/a.jpg", "iCloud Drive"),
            ("/Downloads/a.jpg", nil),
            ("/Library/CloudStorageCopia/a.jpg", nil),
        ]
        for (path, service) in cases {
            let found = FileOrganizerService.cloudService(forPath: home + path, home: home)
            precondition(found == service, "\(path): \(found ?? "local")")
        }
        precondition(FileOrganizerService.cloudService(for: downloads.appendingPathComponent("x.jpg")) == nil)
        print("OK · Google Drive, OneDrive, Dropbox, Box e iCloud Drive reconocidos; lo demás es local")
    }
}
