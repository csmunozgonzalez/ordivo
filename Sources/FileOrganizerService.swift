import Foundation
import AppKit
import CryptoKit

final class FileOrganizerService {
    static let shared = FileOrganizerService()

    let appSupportDir: URL
    var backupLimits = CloudBackup.Limits()
    let brainFileURL: URL
    let stagingDir: URL
    /// Where API keys live instead of brain.json.
    let secrets: SecretStoring
    /// How the redundant copy of a deduplicated file leaves its folder.
    let discarding: Discarding

    private convenience init() {
        self.init(appSupportDir: AppPaths.applicationSupport.appendingPathComponent("Ordivo", isDirectory: true),
                  secrets: AppPaths.secrets)
    }

    /// Other instances are for tests: brain.json and Staging stay inside `appSupportDir`
    /// and keys stay in memory unless a store is given.
    init(appSupportDir: URL, secrets: SecretStoring = MemorySecretStore(), discarding: Discarding = .system) {
        let fm = FileManager.default
        self.secrets = secrets
        self.discarding = discarding
        self.appSupportDir = appSupportDir
        self.brainFileURL = appSupportDir.appendingPathComponent("brain.json")
        self.stagingDir = appSupportDir.appendingPathComponent("Staging", isDirectory: true)
        try? fm.createDirectory(at: appSupportDir, withIntermediateDirectories: true)
        try? fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)
    }

    // MARK: - Shared brain.json (app and MCP server run as separate processes)

    private let brainLock = NSRecursiveLock()
    private var brainLockDepth = 0

    /// Serializes every read-modify-write of brain.json between this process and any other Ordivo process.
    func withBrainLock<T>(_ body: () throws -> T) rethrows -> T {
        brainLock.lock()
        defer { brainLock.unlock() }
        var fd: Int32 = -1
        if brainLockDepth == 0 {
            fd = open(appSupportDir.appendingPathComponent("brain.lock").path, O_RDWR | O_CREAT, 0o600)
            if fd >= 0 { flock(fd, LOCK_EX) }
        }
        brainLockDepth += 1
        defer {
            brainLockDepth -= 1
            if fd >= 0 {
                flock(fd, LOCK_UN)
                close(fd)
            }
        }
        return try body()
    }

    /// Identifies the brain.json on disk. Saves are atomic, so each one is a new file.
    func brainStamp() -> BrainStamp? {
        var info = stat()
        guard stat(brainFileURL.path, &info) == 0 else { return nil }
        return BrainStamp(inode: UInt64(info.st_ino), size: Int64(info.st_size),
                          seconds: Int(info.st_mtimespec.tv_sec), nanoseconds: Int(info.st_mtimespec.tv_nsec))
    }

    /// brain.json exists and can be decoded.
    func brainIsReadable() -> Bool {
        withBrainLock {
            guard let data = try? Data(contentsOf: brainFileURL) else { return false }
            return (try? JSONDecoder().decode(BrainSnapshot.self, from: data)) != nil
        }
    }

    func loadSnapshotWithStamp() -> (snapshot: BrainSnapshot, stamp: BrainStamp?) {
        withBrainLock { (loadSnapshot(), brainStamp()) }
    }

    /// brain.json as saved by another process since `stamp`. Nil when unchanged or unreadable.
    func snapshotIfChanged(since stamp: BrainStamp?) -> (snapshot: BrainSnapshot, stamp: BrainStamp)? {
        withBrainLock {
            guard let current = brainStamp(), current != stamp,
                  let data = try? Data(contentsOf: brainFileURL),
                  let snapshot = try? JSONDecoder().decode(BrainSnapshot.self, from: data) else { return nil }
            return (snapshot, current)
        }
    }

    /// Reads the latest brain.json, applies `change` and saves it without releasing the lock.
    /// If brain.json exists but cannot be read, nothing is written, so it is never replaced by defaults.
    func updateSnapshot(_ change: (inout BrainSnapshot) throws -> Void) throws {
        try withBrainLock {
            var snapshot: BrainSnapshot
            if FileManager.default.fileExists(atPath: brainFileURL.path) {
                guard let data = try? Data(contentsOf: brainFileURL),
                      let decoded = try? JSONDecoder().decode(BrainSnapshot.self, from: data) else {
                    throw MoveError.brainUnavailable("No se pudo leer brain.json. No se guardó ningún cambio.")
                }
                snapshot = decoded
            } else {
                snapshot = loadSnapshot()
            }
            try change(&snapshot)
            guard saveSnapshot(snapshot) else {
                throw MoveError.brainUnavailable("No se pudo guardar brain.json. Comprueba el espacio libre en el disco.")
            }
        }
    }

    // MARK: - Persistence

    func loadSnapshot() -> BrainSnapshot {
        guard FileManager.default.fileExists(atPath: brainFileURL.path),
              let data = try? Data(contentsOf: brainFileURL),
              let decoded = try? JSONDecoder().decode(BrainSnapshot.self, from: data) else {
            return BrainSnapshot(
                categories: CategoryItem.defaults,
                samples: [],
                explicitRules: [],
                moveHistory: [],
                stagedItems: [],
                totalAutoMoves: 0,
                totalAICalls: 0,
                totalUndos: 0,
                settings: AppSettings.makeDefault()
            )
        }
        return decoded
    }

    @discardableResult
    func saveSnapshot(_ snapshot: BrainSnapshot) -> Bool {
        withBrainLock {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            guard let data = try? encoder.encode(withoutSecrets(snapshot)) else { return false }
            refreshBackupIfOld()
            return (try? data.write(to: brainFileURL, options: .atomic)) != nil
        }
    }

    /// Moves API keys to the secret store. A key stays in brain.json only if the store refused it,
    /// so it is never lost. An empty key is left alone: removing one is up to the app (AppState.persist).
    private func withoutSecrets(_ snapshot: BrainSnapshot) -> BrainSnapshot {
        var stored = snapshot
        for name in SecretName.allCases {
            let key = stored.settings[secret: name]
            if !key.isEmpty, secrets.set(key, for: name) {
                stored.settings[secret: name] = ""
            }
        }
        return stored
    }

    /// brain.backup.json keeps an earlier brain.json. It is refreshed at most once an hour,
    /// otherwise it would only be the version from one change ago. The old backup is replaced
    /// only after a complete copy, so a full disk never leaves Ordivo without one.
    private func refreshBackupIfOld() {
        let fm = FileManager.default
        let backupURL = appSupportDir.appendingPathComponent("brain.backup.json")
        let refreshed = (try? fm.attributesOfItem(atPath: backupURL.path)[.modificationDate]) as? Date
        guard fm.fileExists(atPath: brainFileURL.path),
              refreshed.map({ Date().timeIntervalSince($0) > 3600 || $0 > Date() }) ?? true else { return }
        let partial = appSupportDir.appendingPathComponent("brain.backup.json.part")
        try? fm.removeItem(at: partial)
        guard (try? fm.copyItem(at: brainFileURL, to: partial)) != nil else { return }
        guard rename(partial.path, backupURL.path) == 0 else {
            try? fm.removeItem(at: partial)
            return
        }
        try? fm.setAttributes([.modificationDate: Date()], ofItemAtPath: backupURL.path)
    }

    // MARK: - External Drive Awareness

    func isDestinationAvailable(rootPath: String) -> Bool {
        if rootPath.hasPrefix("/Volumes/") {
            let comps = rootPath.split(separator: "/")
            guard comps.count >= 2 else { return false }
            let volumeRoot = "/Volumes/\(comps[1])"
            return FileManager.default.fileExists(atPath: volumeRoot)
        }
        return true
    }

    func destinationVolumeName(rootPath: String) -> String {
        if rootPath.hasPrefix("/Volumes/") {
            let comps = rootPath.split(separator: "/")
            if comps.count >= 2 { return String(comps[1]) }
        }
        return "Macintosh HD"
    }

    func availableDiskSpaceString(for path: String) -> String? {
        let target: String
        if path.hasPrefix("/Volumes/") {
            let comps = path.split(separator: "/")
            target = comps.count >= 2 ? "/Volumes/\(comps[1])" : "/"
        } else {
            target = FileManager.default.fileExists(atPath: path) ? path : NSHomeDirectory()
        }
        guard let attrs = try? FileManager.default.attributesOfFileSystem(forPath: target),
              let free = attrs[.systemFreeSize] as? NSNumber else {
            return nil
        }
        return ByteCountFormatter.string(fromByteCount: free.int64Value, countStyle: .file)
    }

    // MARK: - Safe Cross-Volume Move (with External Drive Staging Fallback)

    enum MoveError: LocalizedError {
        case sourceMissing
        case moveFailed(String)
        case brainUnavailable(String)
        /// Undo cannot put the file back; the message says where the user can recover it.
        case cannotRestore(String)

        var errorDescription: String? {
            switch self {
            case .sourceMissing: return "El archivo ya no existe en Descargas."
            case .moveFailed(let msg): return "No se pudo mover el archivo: \(msg)"
            case .brainUnavailable(let msg), .cannotRestore(let msg): return msg
            }
        }
    }

    // MARK: - Redundant copies (SHA-256 deduplication)

    /// How a redundant copy leaves the user's folders. Tests replace it, so nothing reaches
    /// the real Trash and a cloud folder can be simulated.
    struct Discarding {
        /// Sends a file to the macOS Trash.
        var toTrash: (URL) throws -> Void
        /// The cloud service whose File Provider domain holds the file (Google Drive, Dropbox…), nil for a local file.
        var cloudService: (URL) -> String?
        /// Removes a file inside a File Provider domain; the provider keeps it in its own trash.
        var removeFromCloud: (URL) throws -> Void

        static let system = Discarding(
            toTrash: { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) },
            cloudService: { FileOrganizerService.cloudService(for: $0) },
            removeFromCloud: { try FileManager.default.removeItem(at: $0) })
    }

    /// Takes out of its folder a file whose identical copy is already at the destination. Never deletes it for good:
    /// a local file goes to the macOS Trash. Google Drive and other File Provider folders refuse the Trash
    /// ("no tienes permisos"); there the file is removed the way `safeMove` removes a moved original,
    /// and the provider keeps it in its own trash.
    /// Returns the cloud service whose trash now holds the file, or nil when it went to the macOS Trash.
    func discardRedundantCopy(_ url: URL) throws -> String? {
        do {
            try discarding.toTrash(url)
            return nil
        } catch let trashError {
            guard let service = discarding.cloudService(url) else { throw trashError }
            do {
                try discarding.removeFromCloud(url)
            } catch {
                throw MoveError.moveFailed("ya hay una copia idéntica en el destino, pero \(service) no dejó quitar el original: \(error.localizedDescription)")
            }
            return service
        }
    }

    /// The cloud service whose File Provider domain holds `url`, or nil for a local file.
    static func cloudService(for url: URL) -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        if let service = cloudService(forPath: url.standardizedFileURL.path, home: home) { return service }
        // Other File Provider domains: the system marks their files as ubiquitous.
        if (try? url.resourceValues(forKeys: [.isUbiquitousItemKey]))?.isUbiquitousItem == true {
            return "tu servicio en la nube"
        }
        return nil
    }

    /// Every folder in ~/Library/CloudStorage is a File Provider domain, named "<Service>-<account>".
    static func cloudService(forPath path: String, home: String) -> String? {
        if path.hasPrefix(home + "/Library/Mobile Documents/") { return "iCloud Drive" }
        let cloudStorage = home + "/Library/CloudStorage/"
        guard path.hasPrefix(cloudStorage),
              let domain = path.dropFirst(cloudStorage.count).split(separator: "/").first else { return nil }
        let service = String(domain.split(separator: "-", maxSplits: 1).first ?? domain)
        switch service.lowercased() {
        case "googledrive": return "Google Drive"
        case "onedrive": return "OneDrive"
        case "dropbox": return "Dropbox"
        case "box": return "Box"
        default: return service.isEmpty ? "tu servicio en la nube" : service
        }
    }

    func organizeItem(
        sourceURL: URL,
        category: String,
        subtopic: String? = nil,
        newFilename: String? = nil,
        destinationRootPath: String,
        wasAutoMoved: Bool,
        deduplicateBySHA256: Bool = true
    ) throws -> (MoveRecord, StagedItem?) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: sourceURL.path) else {
            throw MoveError.sourceMissing
        }

        let subComponents = sanitizedSubpathComponents(subtopic)
        let cleanSubDisplay = subComponents.isEmpty ? nil : subComponents.joined(separator: " / ")
        let isExternalReady = isDestinationAvailable(rootPath: destinationRootPath)
        var isDirObj: ObjCBool = false
        fm.fileExists(atPath: sourceURL.path, isDirectory: &isDirObj)
        let size = FeatureExtractor.itemSize(url: sourceURL, isDirectory: isDirObj.boolValue)

        let originalName = sourceURL.lastPathComponent
        let originalExt = isDirObj.boolValue ? "" : sourceURL.pathExtension
        // A requested name made only of dots, such as "..", keeps the original name.
        let requestedName = newFilename?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let cleanedNewName = Self.isDotsOnly(requestedName) ? "" : SmartRenamer.shared.sanitizeCustomFilename(requestedName, originalExtension: originalExt)
        let targetFilename = Self.isDotsOnly(cleanedNewName) ? originalName : cleanedNewName
        let didRename = targetFilename != originalName

        if isExternalReady {
            let targetDir = try destinationFolder(
                root: URL(fileURLWithPath: destinationRootPath, isDirectory: true),
                category: category, subtopic: subtopic)
            try fm.createDirectory(at: targetDir, withIntermediateDirectories: true)

            // SHA-256 Exact Deduplication: if an identical byte-for-byte file already exists in targetDir,
            // unify cleanly by keeping the existing canonical file and sending the redundant copy to macOS Trash
            // (or, for Google Drive and other cloud folders, to that service's own trash).
            if !isDirObj.boolValue && deduplicateBySHA256,
               let existingMatch = findByteIdenticalFile(matching: sourceURL, fileSize: size, in: targetDir) {
                let cloudTrash = try discardRedundantCopy(sourceURL)
                let record = MoveRecord(
                    filename: originalName,
                    renamedTo: "Unificado con \(existingMatch.lastPathComponent)",
                    sourcePath: sourceURL.path,
                    destinationPath: existingMatch.path,
                    category: category,
                    subtopic: cleanSubDisplay,
                    timestamp: Date(),
                    wasAutoMoved: wasAutoMoved,
                    wasStaged: false,
                    undone: false,
                    fileSize: size,
                    wasDeduplicated: true,
                    originalInCloudTrash: cloudTrash
                )
                return (record, nil)
            }

            let destURL = uniqueDestinationURL(in: targetDir, filename: targetFilename)
            try safeMove(from: sourceURL, to: destURL)
            applyFinderTags([category] + subComponents, to: destURL)
            let record = MoveRecord(
                filename: originalName,
                renamedTo: didRename ? destURL.lastPathComponent : nil,
                sourcePath: sourceURL.path,
                destinationPath: destURL.path,
                category: category,
                subtopic: cleanSubDisplay,
                timestamp: Date(),
                wasAutoMoved: wasAutoMoved,
                wasStaged: false,
                undone: false,
                fileSize: size
            )
            return (record, nil)
        } else {
            // External drive disconnected: move safely to local staging queue until drive mounts
            let stagedCategoryDir = try destinationFolder(root: stagingDir, category: category, subtopic: subtopic)
            try fm.createDirectory(at: stagedCategoryDir, withIntermediateDirectories: true)
            let stagedURL = uniqueDestinationURL(in: stagedCategoryDir, filename: targetFilename)
            try safeMove(from: sourceURL, to: stagedURL)
            applyFinderTags([category] + subComponents, to: stagedURL)
            let record = MoveRecord(
                filename: originalName,
                renamedTo: didRename ? stagedURL.lastPathComponent : nil,
                sourcePath: sourceURL.path,
                destinationPath: stagedURL.path,
                category: category,
                subtopic: cleanSubDisplay,
                timestamp: Date(),
                wasAutoMoved: wasAutoMoved,
                wasStaged: true,
                undone: false,
                fileSize: size
            )
            let staged = StagedItem(
                id: record.id,
                filename: originalName,
                renamedTo: didRename ? stagedURL.lastPathComponent : nil,
                stagedPath: stagedURL.path,
                originalDownloadsPath: sourceURL.path,
                targetCategory: category,
                targetSubtopic: cleanSubDisplay,
                desiredRootPath: destinationRootPath,
                timestamp: Date()
            )
            return (record, staged)
        }
    }

    func flushStagedItems(_ items: [StagedItem]) -> (flushedRecords: [MoveRecord], remaining: [StagedItem]) {
        let fm = FileManager.default
        var flushed: [MoveRecord] = []
        var remaining: [StagedItem] = []

        for item in items {
            let stagedURL = URL(fileURLWithPath: item.stagedPath)
            guard fm.fileExists(atPath: stagedURL.path) else {
                continue
            }
            guard isDestinationAvailable(rootPath: item.desiredRootPath) else {
                remaining.append(item)
                continue
            }
            do {
                let subComponents = sanitizedSubpathComponents(item.targetSubtopic)
                let catDir = try destinationFolder(
                    root: URL(fileURLWithPath: item.desiredRootPath, isDirectory: true),
                    category: item.targetCategory, subtopic: item.targetSubtopic)
                try fm.createDirectory(at: catDir, withIntermediateDirectories: true)
                let destURL = uniqueDestinationURL(in: catDir, filename: stagedURL.lastPathComponent)
                try safeMove(from: stagedURL, to: destURL)
                applyFinderTags([item.targetCategory] + subComponents, to: destURL)
                flushed.append(MoveRecord(
                    id: item.id,
                    filename: item.filename,
                    renamedTo: item.renamedTo,
                    sourcePath: item.originalDownloadsPath,
                    destinationPath: destURL.path,
                    category: item.targetCategory,
                    subtopic: item.targetSubtopic,
                    timestamp: Date(),
                    wasAutoMoved: true,
                    wasStaged: false,
                    undone: false
                ))
            } catch {
                remaining.append(item)
            }
        }
        return (flushed, remaining)
    }

    func materializeFolderTree(categories: [CategoryItem], destinationRootPath: String) throws -> Int {
        guard isDestinationAvailable(rootPath: destinationRootPath) else {
            throw MoveError.moveFailed("El disco destino no está conectado.")
        }
        let fm = FileManager.default
        let rootURL = URL(fileURLWithPath: destinationRootPath, isDirectory: true)
        var createdCount = 0
        for cat in categories {
            let catDir = rootURL.appendingPathComponent(sanitizeFolderName(cat.name), isDirectory: true)
            if !fm.fileExists(atPath: catDir.path) {
                try fm.createDirectory(at: catDir, withIntermediateDirectories: true)
                createdCount += 1
            }
            for sub in cat.subtopics {
                let comps = sanitizedSubpathComponents(sub)
                guard !comps.isEmpty else { continue }
                var subDir = catDir
                for c in comps { subDir.appendPathComponent(c, isDirectory: true) }
                if !fm.fileExists(atPath: subDir.path) {
                    try fm.createDirectory(at: subDir, withIntermediateDirectories: true)
                    createdCount += 1
                }
            }
        }
        return createdCount
    }

    private func sanitizedSubpathComponents(_ rawSubtopic: String?) -> [String] {
        guard let raw = rawSubtopic?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return []
        }
        return raw
            .split(separator: "/")
            .map { sanitizeFolderName(String($0)) }
            .filter { !$0.isEmpty && $0 != "Otros" && $0 != "General" }
    }

    private func applyFinderTags(_ tags: [String], to url: URL) {
        let cleanTags = Array(Set(tags.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }))
        guard !cleanTags.isEmpty else { return }
        if let plistData = try? PropertyListSerialization.data(fromPropertyList: cleanTags, format: .binary, options: 0) {
            plistData.withUnsafeBytes { rawBuf in
                if let ptr = rawBuf.baseAddress {
                    _ = setxattr(url.path, "com.apple.metadata:_kMDItemUserTags", ptr, plistData.count, 0, 0)
                }
            }
        }
    }

    func undoMove(_ record: MoveRecord) throws -> URL {
        if record.wasDeduplicated, let service = record.originalInCloudTrash {
            return try restoreCopyInCloud(record, service: service)
        }
        let fm = FileManager.default
        let currentURL = URL(fileURLWithPath: record.destinationPath)
        if record.discardReason != nil, TrashBin.identity(of: currentURL) == nil || TrashBin.identity(of: currentURL) != record.discardIdentity {
            throw MoveError.cannotRestore("«\(record.filename)» ya no está en la Papelera.")
        }
        guard fm.fileExists(atPath: currentURL.path) else {
            throw MoveError.moveFailed("El archivo ya no está en \(record.destinationPath).")
        }
        let originalURL = URL(fileURLWithPath: record.sourcePath)
        let targetDir = originalURL.deletingLastPathComponent()
        try fm.createDirectory(at: targetDir, withIntermediateDirectories: true)
        let restoredURL = uniqueDestinationURL(in: targetDir, filename: originalURL.lastPathComponent)
        if record.wasDeduplicated {
            // The destination predates the move and may be shared by several records.
            try fm.copyItem(at: currentURL, to: restoredURL)
            guard verifyIntegrity(source: currentURL, destination: restoredURL) else {
                try? fm.removeItem(at: restoredURL)
                throw MoveError.moveFailed("No se pudo verificar la copia restaurada.")
            }
        } else {
            try safeMove(from: currentURL, to: restoredURL)
        }
        return restoredURL
    }

    /// Undo of a deduplicated file whose original went to the trash of Google Drive or another cloud service.
    /// Ordivo cannot take it out of there: it puts an identical copy of the kept file back in the original folder,
    /// as a new file of that service. It never creates the folder: if it is gone, the account may be disconnected
    /// and a new folder would be local only.
    private func restoreCopyInCloud(_ record: MoveRecord, service: String) throws -> URL {
        let fm = FileManager.default
        let keptURL = URL(fileURLWithPath: record.destinationPath)
        let originalURL = URL(fileURLWithPath: record.sourcePath)
        let targetDir = originalURL.deletingLastPathComponent()
        let recover = "El original está en la papelera de \(service): recupéralo desde la web o la app de \(service)."
        func cannotRestore(_ reason: String) -> MoveError {
            .cannotRestore("Ordivo no puede restaurar «\(record.filename)»: \(reason). \(recover)")
        }

        guard fm.fileExists(atPath: keptURL.path) else {
            throw cannotRestore("la copia idéntica ya no está en \(record.destinationPath)")
        }
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: targetDir.path, isDirectory: &isDir), isDir.boolValue else {
            throw cannotRestore("la carpeta original ya no está disponible en \(service) (\(targetDir.path))")
        }
        let restoredURL = uniqueDestinationURL(in: targetDir, filename: originalURL.lastPathComponent)
        do {
            try fm.copyItem(at: keptURL, to: restoredURL)
        } catch {
            throw cannotRestore("\(service) no aceptó la copia (\(error.localizedDescription)); la copia idéntica sigue en \(record.destinationPath)")
        }
        guard verifyIntegrity(source: keptURL, destination: restoredURL) else {
            try? fm.removeItem(at: restoredURL)
            throw cannotRestore("no se pudo verificar la copia en \(service)")
        }
        return restoredURL
    }

    /// Zero-loss cross-volume move:
    /// - Same volume: atomic rename (`moveItem`)
    /// - Cross-volume (e.g. Macintosh HD -> external disk): explicit copy -> full SHA-256 checksum (or directory tree byte/count) verification -> remove source ONLY after 100% match.
    private func safeMove(from source: URL, to destination: URL) throws {
        let fm = FileManager.default
        let sameVolume = Self.areOnSameVolume(source, destination.deletingLastPathComponent())

        if sameVolume {
            do {
                try fm.moveItem(at: source, to: destination)
                return
            } catch {
                // Fall through to verified copy+delete below
            }
        }

        // Cross-volume verified copy -> SHA-256 / tree verification -> delete source
        do {
            try fm.copyItem(at: source, to: destination)
            guard verifyIntegrity(source: source, destination: destination) else {
                try? fm.removeItem(at: destination)
                throw MoveError.moveFailed("Verificación de integridad SHA-256 falló; se conservó el archivo original en Descargas.")
            }
            try fm.removeItem(at: source)
        } catch let copyErr {
            throw MoveError.moveFailed(copyErr.localizedDescription)
        }
    }

    private static func areOnSameVolume(_ a: URL, _ b: URL) -> Bool {
        let va = try? a.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier
        let vb = try? b.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier
        if let idA = va as? NSObject, let idB = vb as? NSObject {
            return idA.isEqual(idB)
        }
        return false
    }

    private func verifyIntegrity(source: URL, destination: URL) -> Bool {
        let fm = FileManager.default
        var srcIsDir: ObjCBool = false
        var dstIsDir: ObjCBool = false
        guard fm.fileExists(atPath: source.path, isDirectory: &srcIsDir),
              fm.fileExists(atPath: destination.path, isDirectory: &dstIsDir),
              srcIsDir.boolValue == dstIsDir.boolValue else {
            return false
        }

        if !srcIsDir.boolValue {
            // File: verify exact size AND streaming SHA-256 hash match
            let srcSize = (try? fm.attributesOfItem(atPath: source.path)[.size] as? NSNumber)?.int64Value
            let dstSize = (try? fm.attributesOfItem(atPath: destination.path)[.size] as? NSNumber)?.int64Value
            guard srcSize != nil && srcSize == dstSize else { return false }
            guard let h1 = sha256Hex(of: source), let h2 = sha256Hex(of: destination) else { return false }
            return h1 == h2
        } else {
            // Directory: verify exact file count and total bytes across full tree
            let s = directoryStats(source)
            let d = directoryStats(destination)
            return s.fileCount == d.fileCount && s.totalBytes == d.totalBytes
        }
    }

    func sha256Hex(of url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        while autoreleasepool(invoking: {
            let chunk = handle.readData(ofLength: 1024 * 1024) // 1 MB streaming buffer
            if chunk.isEmpty { return false }
            hasher.update(data: chunk)
            return true
        }) {}
        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// Fast two-stage byte-identical check inside a directory:
    /// 1) Exact file size pre-filter (O(1) stat per candidate)
    /// 2) Full streaming SHA-256 fingerprint match (only computed when size matches)
    private func findByteIdenticalFile(matching sourceURL: URL, fileSize: Int64, in directory: URL) -> URL? {
        guard fileSize > 0 else { return nil }
        let fm = FileManager.default
        guard let candidates = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return nil }

        var sizeMatches: [URL] = []
        for url in candidates {
            if url.standardizedFileURL == sourceURL.standardizedFileURL { continue }
            guard let vals = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  vals.isRegularFile == true,
                  Int64(vals.fileSize ?? -1) == fileSize else { continue }
            sizeMatches.append(url)
        }
        guard !sizeMatches.isEmpty, let srcHash = sha256Hex(of: sourceURL) else { return nil }
        for cand in sizeMatches {
            if sha256Hex(of: cand) == srcHash {
                return cand
            }
        }
        return nil
    }

    private func directoryStats(_ root: URL) -> (fileCount: Int, totalBytes: Int64) {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: []
        ) else { return (0, 0) }
        var count = 0
        var bytes: Int64 = 0
        for case let itemURL as URL in enumerator {
            if let vals = try? itemURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
               vals.isRegularFile == true {
                count += 1
                bytes += Int64(vals.fileSize ?? 0)
            }
        }
        return (count, bytes)
    }

    private func uniqueDestinationURL(in directory: URL, filename: String) -> URL {
        let fm = FileManager.default
        var candidate = directory.appendingPathComponent(filename)
        guard fm.fileExists(atPath: candidate.path) else { return candidate }

        let base = (filename as NSString).deletingPathExtension
        let ext = (filename as NSString).pathExtension
        var counter = 2
        while fm.fileExists(atPath: candidate.path) {
            let numbered = ext.isEmpty ? "\(base) (\(counter))" : "\(base) (\(counter)).\(ext)"
            candidate = directory.appendingPathComponent(numbered)
            counter += 1
        }
        return candidate
    }

    private func sanitizeFolderName(_ name: String) -> String {
        let invalid = CharacterSet(charactersIn: "/:\\?%*|\"<>")
        let cleaned = name.components(separatedBy: invalid).joined(separator: "-").trimmingCharacters(in: .whitespacesAndNewlines)
        return Self.isDotsOnly(cleaned) ? "Otros" : cleaned
    }

    /// Empty, "." and ".." are not names: as path components they point to the same or the parent folder.
    static func isDotsOnly(_ name: String) -> Bool {
        name.allSatisfy { $0 == "." }
    }

    /// root/category/subtopic, cleaned the same way as every move. Never returns a folder outside root.
    func destinationFolder(root: URL, category: String, subtopic: String?) throws -> URL {
        var dir = root.appendingPathComponent(sanitizeFolderName(category), isDirectory: true)
        for comp in sanitizedSubpathComponents(subtopic) {
            dir.appendPathComponent(comp, isDirectory: true)
        }
        guard Self.isInside(dir, root: root) else {
            throw MoveError.moveFailed("La carpeta de destino queda fuera de \(root.path).")
        }
        return dir
    }

    /// Compares paths component by component after resolving "." and "..".
    /// Purely lexical: standardizedFileURL drops "/private" only from paths that already exist.
    static func isInside(_ url: URL, root: URL) -> Bool {
        func components(_ path: String) -> [Substring] {
            var parts: [Substring] = []
            for part in path.split(separator: "/") where part != "." {
                if part == ".." { _ = parts.popLast() } else { parts.append(part) }
            }
            return parts
        }
        let base = components(root.path), inner = components(url.path)
        return inner.count > base.count && inner.starts(with: base)
    }

    // MARK: - Cloud Backup (Google Drive, iCloud Drive, Google Cloud Storage)

    /// One place after another: they share the room of this Mac. See CloudBackup.
    func runMultiCloudBackup(
        settings: AppSettings,
        automatic: Bool = false,
        first: Set<String> = [],
        isCancelled: @escaping @Sendable () -> Bool = { false },
        onProgress: @escaping @Sendable (String, CloudBackup.Progress) -> Void = { _, _ in },
        onLog: @escaping @Sendable (String) -> Void = { _ in }
    ) async -> CloudBackupResult {
        var result = CloudBackupResult()
        let sourceRoot = settings.destinationRootPath
        guard FileManager.default.fileExists(atPath: sourceRoot) else {
            result.problem = "No encuentro la carpeta organizada (\(sourceRoot)). Conecta el disco y vuelve a intentarlo."
            return result
        }
        guard settings.activeCloudDestinationCount > 0 else {
            result.problem = "Activa al menos un destino de respaldo (Google Drive, iCloud Drive o Google Cloud Storage)."
            return result
        }
        // The app and an assistant (MCP) are different processes: only one backup at a time.
        let memory = appSupportDir.appendingPathComponent("Respaldo", isDirectory: true)
        try? FileManager.default.createDirectory(at: memory, withIntermediateDirectories: true)
        let lock = open(memory.appendingPathComponent("en-curso.lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        defer { if lock >= 0 { close(lock) } }
        guard lock >= 0, flock(lock, LOCK_EX | LOCK_NB) == 0 else {
            result.problem = "Ya hay un respaldo en curso."
            return result
        }

        var excludes = settings.excludeDevBuildArtifactsOnCloud
            ? ["node_modules", ".next", "dist", "build", ".venv", "__pycache__", "DerivedData", ".DS_Store", ".Trash", "pnpm-store", ".pnpm-store"]
            : [".DS_Store"]
        // Heavy Git repos chosen by the user: their folder stays, with a small REPO_EN_GIT.md inside.
        let excludedGitRepos = settings.cloudExcludedGitRepoRelativePaths
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "/ ")) }
            .filter { !$0.isEmpty }
        for rel in excludedGitRepos { excludes += ["/\(rel)/**", "/\(rel)"] }

        var targets: [CloudBackup.Target] = []
        let drive = settings.googleDriveFolderPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if settings.googleDriveSyncEnabled, !drive.isEmpty {
            targets.append(.init(id: "gdrive", name: "Google Drive", root: URL(fileURLWithPath: drive, isDirectory: true), excludes: excludes))
        }
        let icloud = settings.iCloudFolderPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if settings.iCloudSyncEnabled, !icloud.isEmpty {
            let heavy = ["Recursos y Archivo", "Media & Archive", "pnpm-store-backup", "*.mp4", "*.mov", "*.mkv", "*.avi", "*.m4v", "*.3gp", "*.wmv", "*.vob", "*.mts", "*.mpg",
                         "*.dmg", "*.pkg", "*.iso", "*.zip", "*.tar.gz", ".venv-*"]
            targets.append(.init(id: "icloud", name: "iCloud Drive", root: URL(fileURLWithPath: icloud, isDirectory: true),
                                 excludes: excludes + (settings.iCloudExcludeHeavyMedia ? heavy : [])))
        }

        let limits = backupLimits
        let workshop = AppPaths.caches.appendingPathComponent("Ordivo", isDirectory: true)
        for target in targets {
            guard !isCancelled() else { break }
            onLog("\(target.name): empieza")
            let report = await withCheckedContinuation { (done: CheckedContinuation<CloudBackup.Report, Never>) in
                DispatchQueue.global(qos: .utility).async {
                    let backup = CloudBackup(target: target, source: URL(fileURLWithPath: sourceRoot, isDirectory: true), memory: memory, workshop: workshop, limits: limits,
                                             isCancelled: isCancelled, onProgress: { onProgress(target.id, $0) })
                    done.resume(returning: backup.run(first: first, automatic: automatic))
                }
            }
            if settings.cloudWriteGitManifestStubs, !excludedGitRepos.isEmpty, report.stop == nil {
                writeGitManifestStubs(label: target.name, sourceRoot: sourceRoot, cloudDest: target.root.path, excludedRelativePaths: excludedGitRepos, onLog: onLog)
            }
            for path in report.failed.prefix(40) { onLog("\(target.name): no se pudo copiar \(path)") }
            onLog("\(target.name): \(report.text(target.name))")
            result.channels.append(.init(id: target.id, name: target.name, ok: report.isComplete, text: report.text(target.name), report: report))
        }
        if settings.gcsSyncEnabled, !isCancelled() {
            let (ok, text) = await runGCSChannel(sourceRoot: sourceRoot, settings: settings, excludes: excludes, onLog: onLog)
            result.channels.append(.init(id: "gcs", name: "Google Cloud Storage", ok: ok, text: text, report: nil))
        }
        return result
    }

    /// Creates a lightweight ~1 KB `REPO_EN_GIT.md` manifest inside each excluded Git repo's folder path
    /// in the cloud backup so the exact folder hierarchy and clone instructions stay intact without uploading gigabytes.
    private func writeGitManifestStubs(
        label: String,
        sourceRoot: String,
        cloudDest: String,
        excludedRelativePaths: [String],
        onLog: @escaping @Sendable (String) -> Void
    ) {
        let fm = FileManager.default
        let formatter = ISO8601DateFormatter()
        let now = formatter.string(from: Date())
        var written = 0

        for rel in excludedRelativePaths {
            let localRepoPath = URL(fileURLWithPath: sourceRoot).appendingPathComponent(rel).path
            guard fm.fileExists(atPath: localRepoPath) else { continue }

            let stubFolder = URL(fileURLWithPath: cloudDest).appendingPathComponent(rel, isDirectory: true)
            try? fm.createDirectory(at: stubFolder, withIntermediateDirectories: true)

            let remote = quickGitOutput(["-C", localRepoPath, "remote", "get-url", "origin"]) ?? "(Sin remoto configurado — copia completa en Disco Externo)"
            let branch = quickGitOutput(["-C", localRepoPath, "rev-parse", "--abbrev-ref", "HEAD"]) ?? "main"
            let lastCommit = quickGitOutput(["-C", localRepoPath, "log", "-1", "--format=%h | %ci | %s"]) ?? "Sin commits"
            let statusOut = quickGitOutput(["-C", localRepoPath, "status", "--porcelain"]) ?? ""
            let dirtyCount = statusOut.split(separator: "\n").count
            let cloneCmd = remote.hasPrefix("(")
                ? "# Este repositorio es solo local; su copia completa vive en: \(localRepoPath)"
                : "git clone -b \(branch) \(remote)"

            let md = """
            # Repositorio Git (Espejo Ligero de Ordivo)

            Esta carpeta conserva la estructura exacta de tu repositorio en la nube sin duplicar archivos pesados ni objetos `.git`.

            - **Proyecto:** `\(URL(fileURLWithPath: rel).lastPathComponent)`
            - **Ruta maestra en disco externo:** `\(localRepoPath)`
            - **Remoto Git:** `\(remote)`
            - **Rama activa:** `\(branch)`
            - **Último commit:** `\(lastCommit)`
            - **Cambios locales sin commit al respaldar:** `\(dirtyCount)`
            - **Actualizado por Ordivo:** `\(now)`

            ## Restaurar en 1 comando
            ```bash
            \(cloneCmd)
            ```
            """
            let stubFile = stubFolder.appendingPathComponent("REPO_EN_GIT.md")
            if (try? md.write(to: stubFile, atomically: true, encoding: .utf8)) != nil {
                written += 1
            }
        }
        if written > 0 {
            onLog("[\(label)] ✓ \(written) fichas ligeras REPO_EN_GIT.md escritas para conservar la estructura de tus repos Git.")
        }
    }

    private func quickGitOutput(_ args: [String]) -> String? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        proc.arguments = args
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = Pipe()
        do {
            try proc.run()
            proc.waitUntilExit()
            guard proc.terminationStatus == 0 else { return nil }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            let str = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return (str?.isEmpty == false) ? str : nil
        } catch {
            return nil
        }
    }

    private func runGCSChannel(
        sourceRoot: String,
        settings: AppSettings,
        excludes: [String],
        onLog: @escaping @Sendable (String) -> Void
    ) async -> (Bool, String) {
        if settings.gcsUseGcloudCLI {
            guard let bin = findExecutable(["/opt/homebrew/bin/gcloud", "/usr/local/bin/gcloud", "\(NSHomeDirectory())/google-cloud-sdk/bin/gcloud"]) else {
                onLog("[GCS] ✗ gcloud CLI no está instalado. Desmarca 'Usar gcloud CLI' para usar rclone (ya instalado).")
                return (false, "gcloud no instalado")
            }
            let bucket = settings.gcsBucketURI.trimmingCharacters(in: .whitespacesAndNewlines)
            guard bucket.hasPrefix("gs://") else {
                onLog("[GCS] ✗ La ruta del bucket debe empezar por gs://")
                return (false, "Bucket inválido")
            }
            var args = ["storage", "rsync", "-r"]
            if settings.excludeDevBuildArtifactsOnCloud {
                args.append("-x")
                args.append(".*(node_modules|\\.next|DerivedData|__pycache__|\\.venv|\\.DS_Store).*")
            }
            args.append(sourceRoot)
            args.append(bucket)
            onLog("[GCS] ▶ gcloud storage rsync → \(bucket)")
            return await runProcess(executable: bin, arguments: args) { line in
                onLog("[GCS] \(line)")
            }
        } else {
            guard let bin = findExecutable(["/opt/homebrew/bin/rclone", "/usr/local/bin/rclone", "/usr/bin/rclone"]) else {
                onLog("[GCS] ✗ rclone no encontrado.")
                return (false, "rclone no encontrado")
            }
            let remote = settings.gcsRcloneRemote.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !remote.isEmpty else {
                onLog("[GCS] ✗ Configura el destino rclone (ej: gcs:mi-bucket/Organizado).")
                return (false, "Remoto vacío")
            }
            var args = ["copy", sourceRoot, remote, "--fast-list", "--transfers", "6", "--stats-one-line", "-v"]
            for ex in excludes {
                args.append(contentsOf: ["--exclude", "\(ex)/**"])
                args.append(contentsOf: ["--exclude", ex])
            }
            onLog("[GCS] ▶ rclone copy → \(remote)")
            return await runProcess(executable: bin, arguments: args) { line in
                onLog("[GCS] \(line)")
            }
        }
    }

    func listRcloneRemotes() -> [String] {
        guard let bin = findExecutable(["/opt/homebrew/bin/rclone", "/usr/local/bin/rclone"]) else { return [] }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: bin)
        proc.arguments = ["listremotes"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = Pipe()
        do {
            try proc.run()
            proc.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            let out = String(data: data, encoding: .utf8) ?? ""
            return out.split(separator: "\n").map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        } catch {
            return []
        }
    }

    private func findExecutable(_ paths: [String]) -> String? {
        for p in paths where FileManager.default.isExecutableFile(atPath: p) {
            return p
        }
        return nil
    }

    private func runProcess(executable: String, arguments: [String], onLog: @escaping @Sendable (String) -> Void) async -> (Bool, String) {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: executable)
                proc.arguments = arguments
                let pipe = Pipe()
                proc.standardOutput = pipe
                proc.standardError = pipe

                var collectedLines: [String] = []
                pipe.fileHandleForReading.readabilityHandler = { handle in
                    let data = handle.availableData
                    guard !data.isEmpty, let chunk = String(data: data, encoding: .utf8) else { return }
                    for line in chunk.split(separator: "\n", omittingEmptySubsequences: true) {
                        let str = String(line)
                        collectedLines.append(str)
                        onLog(str)
                    }
                }

                do {
                    try proc.run()
                    proc.waitUntilExit()
                    pipe.fileHandleForReading.readabilityHandler = nil
                    let ok = proc.terminationStatus == 0
                    let tail = collectedLines.suffix(2).joined(separator: " | ")
                    let summary = ok
                        ? "Respaldo completado correctamente."
                        : "Error en respaldo (código \(proc.terminationStatus)): \(tail)"
                    continuation.resume(returning: (ok, summary))
                } catch {
                    pipe.fileHandleForReading.readabilityHandler = nil
                    continuation.resume(returning: (false, "No se pudo ejecutar \(executable): \(error.localizedDescription)"))
                }
            }
        }
    }

    // MARK: - LaunchAgent (Iniciar al encender el Mac)

    private var launchAgentURL: URL {
        AppPaths.launchAgents.appendingPathComponent("com.cristianmunoz.ordivo.plist")
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        let fm = FileManager.default
        if !enabled {
            try? fm.removeItem(at: launchAgentURL)
            return
        }
        let execPath = Bundle.main.executablePath ?? URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL.path
        let plist: [String: Any] = [
            "Label": "com.cristianmunoz.ordivo",
            "ProgramArguments": [execPath],
            "RunAtLoad": true,
            "KeepAlive": false
        ]
        try? fm.createDirectory(at: launchAgentURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0) {
            try? data.write(to: launchAgentURL, options: .atomic)
        }
    }
}

// Local recovery of explicitly approved moves. Never infer consent from history alone.
/// Private indexes from offline reviews (document, audio and batch). Ordivo reads them from
/// Application Support/Ordivo/Local, so they keep working wherever Ordivo.app is.
/// A newer copy in the old place, .ordivo-local next to the app, is copied there first.
enum LocalIndex {
    static func url(_ name: String, store: FileOrganizerService = .shared,
                    legacyFolder: URL = AppPaths.legacyLocalIndexes) -> URL {
        let folder = store.appSupportDir.appendingPathComponent("Local", isDirectory: true)
        let current = folder.appendingPathComponent(name)
        let legacy = legacyFolder.appendingPathComponent(name)
        guard let legacyDate = modified(legacy), modified(current).map({ $0 < legacyDate }) ?? true else { return current }
        let fm = FileManager.default
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        // Complete copy first, then an atomic replace: a reader never sees half a file.
        let partial = folder.appendingPathComponent(".\(name).\(UUID().uuidString).part")
        defer { try? fm.removeItem(at: partial) }
        guard (try? fm.copyItem(at: legacy, to: partial)) != nil else { return current }
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: partial.path)
        _ = rename(partial.path, current.path)
        return current
    }

    /// Modification date of a regular file that is not a link.
    private static func modified(_ url: URL) -> Date? {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey]),
              values.isRegularFile == true, values.isSymbolicLink != true else { return nil }
        return values.contentModificationDate
    }
}

enum ConfirmedMoveRecovery {
    struct Receipt: Codable { let key: String; let digest: String }

    static func verified(_ url: URL, history: [MoveRecord], consumed: Set<UUID>,
                         cache: URL = DocumentAnalysis.cache) -> [HybridClassifier.Confirmation] {
        guard let attrs = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              attrs.isRegularFile == true, attrs.isSymbolicLink != true, (attrs.fileSize ?? 0) < 512_000,
              let data = try? Data(contentsOf: url),
              let receipts = try? JSONDecoder().decode([String: Receipt].self, from: data) else { return [] }
        return history.reversed().compactMap { record in
            guard !consumed.contains(record.id), !record.undone, !record.wasAutoMoved,
                  !record.wasStaged, !record.wasDeduplicated,
                  let receipt = receipts[record.id.uuidString],
                  receipt.key.count == 64, receipt.key.allSatisfy({ $0.isHexDigit }),
                  let raw = try? Data(contentsOf: cache.appendingPathComponent(receipt.key)),
                  let f = try? JSONDecoder().decode(FileFeatures.self, from: raw),
                  f.isDocument, f.hasEvidence, f.filename == record.filename, f.fileSize == record.fileSize,
                  !f.parentPath.isEmpty, record.sourcePath.hasSuffix("/" + f.parentPath + "/" + f.filename),
                  FileOrganizerService.shared.sha256Hex(of: URL(fileURLWithPath: record.destinationPath)) == receipt.digest
            else { return nil }
            return .init(record: record, features: f,
                         topic: record.subtopic?.replacingOccurrences(of: " / ", with: "/"), fromAI: false)
        }
    }
}

extension LocalBatchPlan {
    func matches(_ url: URL) -> Bool {
        guard digest.count == 64, let key = DocumentAnalysis.fingerprint(url),
              Self.entries[key]?.digest == digest else { return false }
        return FileOrganizerService.shared.sha256Hex(of: url) == digest && DocumentAnalysis.fingerprint(url) == key
    }
}
