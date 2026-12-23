import Foundation

// What can go: files the user marked as temporary, and files Ordivo believes are no longer needed.
// Nothing here deletes for good. Everything goes to the macOS Trash, stays in the history and can come back.

// MARK: - Why

enum DiscardKind: String, Codable, CaseIterable {
    case installer          // the app is already installed
    case unzipped           // everything inside is already next to it
    case copy               // an identical file stays
    case leftover           // lock files that Word and Excel forgot
    case screenshot         // old screen captures: only a question
    case habit              // a type the user usually discards: only a question
    case changedTemporary   // marked as temporary, but edited later: only a question
    case byHand             // the user sent it to the Trash
    case expired            // a temporary whose date arrived

    /// Comes marked, and stays out of "what is missing a place". The others wait for an answer.
    var isSure: Bool { [.installer, .unzipped, .copy, .leftover].contains(self) }

    var title: String {
        switch self {
        case .installer: return L10n.t("Installers for apps you already have", "Instaladores de apps que ya tienes")
        case .unzipped: return L10n.t("ZIP archives already extracted", "ZIP que ya descomprimiste")
        case .copy: return L10n.t("Identical copies", "Copias idénticas")
        case .leftover: return L10n.t("Word & Excel lock files", "Restos de Word y Excel")
        case .screenshot: return L10n.t("Old screenshots", "Capturas de pantalla")
        case .habit: return L10n.t("File types you usually discard", "Tipos de archivo que sueles borrar")
        case .changedTemporary: return L10n.t("Temporary files that changed", "Eran temporales, pero cambiaron")
        case .byHand: return L10n.t("Discarded by you", "Borrados por ti")
        case .expired: return L10n.t("Temporaries", "Temporales")
        }
    }
}

struct DiscardSuggestion: Identifiable, Equatable {
    let url: URL
    let kind: DiscardKind
    let reason: String
    let size: Int64
    /// Identity of the file when it was suggested: if it changes, the suggestion no longer holds.
    let signature: String
    /// What the rules and habits are about: the kind, or the extension for `habit`.
    let topic: String
    /// The identical file that stays.
    var witness: URL? = nil

    var id: String { url.path }
    var isSure: Bool { kind.isSure }
}

/// "I only need this for a while."
struct TemporaryMark: Codable, Identifiable, Equatable {
    var id = UUID()
    let path: String
    let signature: String
    let size: Int64
    let markedAt: Date
    var due: Date

    var url: URL { URL(fileURLWithPath: path) }

    static let choices = [1, 7, 30]
    static func label(_ days: Int) -> String {
        days == 1 ? L10n.t("1 day", "1 día") : L10n.t("\(days) days", "\(days) días")
    }

    /// "Deletes tomorrow", "in 6 days" or "on Jan 18".
    func countdown(now: Date = Date()) -> String {
        let calendar = Calendar.current
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: due)).day ?? 0
        if days <= 0 { return L10n.t("Deletes today", "Se borra hoy") }
        if days == 1 { return L10n.t("Deletes tomorrow", "Se borra mañana") }
        if days <= 14 { return L10n.t("Deletes in \(days) days", "Se borra en \(days) días") }
        let formatted = due.formatted(.dateTime.day().month(.wide).locale(L10n.locale))
        return L10n.t("Deletes on \(formatted)", "Se borra el \(formatted)")
    }
}

// MARK: - What Ordivo remembers

struct DiscardMemory: Codable, Equatable {
    var suggests = true
    var marks: [TemporaryMark] = []
    /// Files the user decided to keep, by signature.
    var kept: Set<String> = []
    /// Topics that are never suggested again.
    var alwaysKeep: Set<String> = []
    /// One vote per file: discarding adds, keeping subtracts.
    var votes: [String: Int] = [:]

    static let habitVotes = 3

    mutating func vote(_ topic: String, _ change: Int) { votes[topic] = min(8, max(-8, votes[topic, default: 0] + change)) }
    func isHabit(_ topic: String) -> Bool { votes[topic, default: 0] >= Self.habitVotes }
}

struct DiscardStore {
    let file: URL

    init(root: URL = FileOrganizerService.shared.appSupportDir) { file = root.appendingPathComponent("discard-v1.json") }

    func load() throws -> DiscardMemory {
        guard FileManager.default.fileExists(atPath: file.path) else { return DiscardMemory() }
        return try JSONDecoder().decode(DiscardMemory.self, from: Data(contentsOf: file))
    }

    func save(_ memory: DiscardMemory) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(memory).write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
}

// MARK: - Trash

enum TrashBin {
    /// Sends a file to the Trash and says where it landed. Tests use a folder of their own.
    static var put: (URL) throws -> URL = { url in
        #if ORDIVO_TESTS
        let folder = AppPaths.testHome.appendingPathComponent("Papelera/\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = folder.appendingPathComponent(url.lastPathComponent)
        try FileManager.default.moveItem(at: url, to: target)
        return target
        #else
        var landed: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &landed)
        guard let landed else { throw CocoaError(.fileNoSuchFile) }
        return landed as URL
        #endif
    }

    /// Who a file is, wherever it is: the Trash may later hold another one with the same name.
    static func identity(of url: URL) -> String? {
        var s = stat()
        guard lstat(url.path, &s) == 0 else { return nil }
        return "\(s.st_ino)|\(s.st_size)|\(s.st_mtimespec.tv_sec)"
    }
}

// MARK: - Installed apps

struct InstalledApp {
    let names: Set<String>
    let version: String?
    let added: Date?

    static func all(in folders: [URL] = defaultFolders) -> [InstalledApp] {
        let fm = FileManager.default
        func list(_ folder: URL) -> [URL] {
            (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        }
        var bundles: [URL] = []
        for item in folders.flatMap(list) {
            if item.pathExtension == "app" { bundles.append(item) }
            else if (try? item.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                bundles += list(item).filter { $0.pathExtension == "app" }   // /Applications/Suite/App.app
            }
        }
        return bundles.map { url in
            let info = NSDictionary(contentsOf: url.appendingPathComponent("Contents/Info.plist")) as? [String: Any] ?? [:]
            let names = [url.deletingPathExtension().lastPathComponent, info["CFBundleName"] as? String, info["CFBundleDisplayName"] as? String]
            return InstalledApp(names: Set(names.compactMap { $0 }.compactMap { InstallerName($0).key }),
                                version: info["CFBundleShortVersionString"] as? String,
                                added: (try? url.resourceValues(forKeys: [.addedToDirectoryDateKey]))?.addedToDirectoryDate)
        }
    }

    static var defaultFolders: [URL] {
        [URL(fileURLWithPath: "/Applications"), FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")]
    }
}

/// "Claude-Duet-1.261214-arm64" → "claudeduet", version "1.261214".
struct InstallerName {
    let key: String?
    let version: String?

    private static let noise: Set<String> = ["mac", "macos", "osx", "darwin", "arm64", "aarch64", "arm", "x64", "x86", "amd64", "intel", "apple",
                                             "silicon", "universal", "installer", "install", "setup", "latest", "release", "stable", "signed", "dmg", "pkg", "copia", "copy"]

    init(_ name: String) {
        let folded = name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US"))
        let words = folded.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        let own = words.filter { word in
            let digits = word.hasPrefix("v") ? String(word.dropFirst()) : word
            return !Self.noise.contains(word) && digits.first?.isNumber != true
        }
        let joined = own.joined()
        key = joined.count >= 3 ? joined : nil
        version = folded.range(of: #"\d+(\.\d+)+"#, options: .regularExpression).map { String(folded[$0]) }
    }

    /// True when `a` is the same version as `b` or a later one.
    static func isAtLeast(_ a: String, _ b: String) -> Bool { a.compare(b, options: .numeric) != .orderedAscending }
}

// MARK: - ZIP contents

enum ZipListing {
    struct Entry { let path: String; let size: UInt64 }

    /// The files of a ZIP, from its central directory. Nil when it cannot be read with certainty.
    static func entries(of url: URL, limit: Int = 20_000) -> [Entry]? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let end = try? handle.seekToEnd(), end >= 22 else { return nil }
        let tail = min(end, 66_000)
        guard (try? handle.seek(toOffset: end - tail)) != nil, let block = try? handle.read(upToCount: Int(tail)) else { return nil }
        let bytes = [UInt8](block)
        func u16(_ b: [UInt8], _ i: Int) -> Int { Int(b[i]) | Int(b[i + 1]) << 8 }
        func u32(_ b: [UInt8], _ i: Int) -> UInt64 { UInt64(u16(b, i)) | UInt64(u16(b, i + 2)) << 16 }
        guard let eocd = stride(from: bytes.count - 22, through: 0, by: -1).first(where: {
            bytes[$0] == 0x50 && bytes[$0 + 1] == 0x4b && bytes[$0 + 2] == 5 && bytes[$0 + 3] == 6
        }) else { return nil }
        let count = u16(bytes, eocd + 10), size = u32(bytes, eocd + 12), start = u32(bytes, eocd + 16)
        // ZIP64 and archives in parts are left alone.
        guard count < limit, count != 0xffff, start != 0xffff_ffff, start + size <= end, size < 32_000_000,
              (try? handle.seek(toOffset: start)) != nil, let raw = try? handle.read(upToCount: Int(size)), raw.count == Int(size) else { return nil }
        let table = [UInt8](raw)
        var entries: [Entry] = [], at = 0
        for _ in 0..<count {
            guard at + 46 <= table.count, u32(table, at) == 0x0201_4b50 else { return nil }
            let length = u32(table, at + 24), name = u16(table, at + 28), extra = u16(table, at + 30), comment = u16(table, at + 32)
            guard at + 46 + name <= table.count, length != 0xffff_ffff,
                  let path = String(bytes: table[(at + 46)..<(at + 46 + name)], encoding: .utf8) else { return nil }
            entries.append(Entry(path: path, size: length))
            at += 46 + name + extra + comment
        }
        return entries
    }

    /// The folder or file where everything inside the ZIP already is, with the same sizes.
    static func extracted(_ url: URL) -> URL? {
        guard let files = entries(of: url)?.filter({ entry in
            !entry.path.hasSuffix("/") && !entry.path.hasPrefix("__MACOSX/") && !entry.path.hasSuffix(".DS_Store")
        }), !files.isEmpty, !files.contains(where: { $0.path.hasPrefix("/") || $0.path.split(separator: "/").contains("..") }) else { return nil }
        let parent = url.deletingLastPathComponent()
        let named = parent.appendingPathComponent(url.deletingPathExtension().lastPathComponent)
        for root in [parent, named] where files.allSatisfy({ entry in
            var s = stat()
            return lstat(root.appendingPathComponent(entry.path).path, &s) == 0 && (s.st_mode & S_IFMT) == S_IFREG && UInt64(s.st_size) == entry.size
        }) {
            if root == named { return named }
            return parent.appendingPathComponent(String(files[0].path.split(separator: "/")[0]))
        }
        return nil
    }
}

// MARK: - Scanner

enum DiscardScanner {
    static let screenshotDays = 3.0
    /// Folders with their own reviewed process, which keeps the repeated copies on purpose.
    static let workFolders: Set<String> = ["Audios_Voz", "Documentos_Sin_Clasificar"]

    /// Looks only at the files of that folder, never inside its subfolders, and never at cloud folders.
    static func scan(folder: URL, memory: DiscardMemory, apps: [InstalledApp], now: Date = Date()) -> [DiscardSuggestion] {
        guard memory.suggests, FileOrganizerService.cloudService(for: folder) == nil,
              workFolders.isDisjoint(with: folder.pathComponents) else { return [] }
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey, .addedToDirectoryDateKey, .creationDateKey]
        // Names, not URLs: with a linked folder the URLs would come resolved and would not match the ones of the list.
        let files = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { !$0.hasPrefix(".") }
            .compactMap { name -> File? in
                let url = folder.appendingPathComponent(name)
                guard let v = try? url.resourceValues(forKeys: keys), v.isRegularFile == true, v.isSymbolicLink != true,
                      !FeatureExtractor.isCloudDatalessPlaceholder(url: url), let signature = DocumentAnalysis.fingerprint(url) else { return nil }
                return File(url: url, size: Int64(v.fileSize ?? 0), modified: v.contentModificationDate ?? now,
                            added: v.addedToDirectoryDate ?? v.creationDate ?? now, signature: signature)
            }
            .sorted { $0.url.path < $1.url.path }
        let marks = Dictionary(memory.marks.map { ($0.path, $0) }, uniquingKeysWith: { $1 })

        var found: [DiscardSuggestion] = []
        func add(_ file: File, _ kind: DiscardKind, _ reason: String, topic: String? = nil, witness: URL? = nil) {
            found.append(DiscardSuggestion(url: file.url, kind: kind, reason: reason, size: file.size, signature: file.signature,
                                           topic: topic ?? kind.rawValue, witness: witness))
        }
        func allowed(_ topic: String) -> Bool { !memory.alwaysKeep.contains(topic) }

        var rest: [File] = []
        for file in files {
            if let mark = marks[file.url.path] {
                if mark.due <= now && mark.signature != file.signature {
                    add(file, .changedTemporary, "Lo marcaste como temporal y después cambió. ¿Aún lo necesitas?")
                }
                continue
            }
            guard !memory.kept.contains(file.signature) else { continue }
            let name = file.url.lastPathComponent, ext = file.url.pathExtension.lowercased()
            if name.hasPrefix("~$") {
                if allowed(DiscardKind.leftover.rawValue), officeTypes.contains(ext), file.size <= 1024, now.timeIntervalSince(file.modified) > 86_400 {
                    add(file, .leftover, "Word o Excel lo dejaron al cerrarse. No tiene contenido tuyo")
                }
                continue
            }
            if ["dmg", "pkg"].contains(ext), allowed(DiscardKind.installer.rawValue), let app = installed(file, apps) {
                add(file, .installer, app)
                continue
            }
            if ext == "zip", allowed(DiscardKind.unzipped.rawValue), let place = ZipListing.extracted(file.url) {
                add(file, .unzipped, "Todo su contenido ya está en «\(place.lastPathComponent)»", witness: place)
                continue
            }
            rest.append(file)
        }

        if allowed(DiscardKind.copy.rawValue) {
            for group in identical(rest) {
                let keep = group[0]
                for file in group.dropFirst() { add(file, .copy, "Es idéntico a «\(keep.url.lastPathComponent)», que se queda", witness: keep.url) }
            }
        }
        let copies = Set(found.map(\.url))
        for file in rest where !copies.contains(file.url) {
            let ext = file.url.pathExtension.lowercased(), age = now.timeIntervalSince(file.added) / 86_400
            if isScreenshot(file.url) {
                let wait = memory.isHabit(DiscardKind.screenshot.rawValue) ? 1 : screenshotDays
                if allowed(DiscardKind.screenshot.rawValue), age >= wait {
                    add(file, .screenshot, "Es de hace \(Int(age) == 1 ? "1 día" : "\(Int(age)) días"). ¿Aún la necesitas?")
                }
            } else if let topic = habitTopic(file.url), memory.isHabit(topic), allowed(topic), age >= 1 {
                add(file, .habit, "Sueles borrar los archivos .\(ext)", topic: topic)
            }
        }
        // Sure ones first; among the others, what the user usually discards.
        return found.sorted { a, b in
            if a.isSure != b.isSure { return a.isSure }
            let x = memory.votes[a.topic, default: 0], y = memory.votes[b.topic, default: 0]
            return x == y ? (a.kind.rawValue, a.url.path) < (b.kind.rawValue, b.url.path) : x > y
        }
    }

    struct File { let url: URL; let size: Int64; let modified: Date; let added: Date; let signature: String }

    private static let officeTypes: Set<String> = ["doc", "docx", "xls", "xlsx", "xlsm", "ppt", "pptx"]

    /// A reason only when it is certain: the app arrived after the installer, or it is that version or a later one.
    private static func installed(_ file: File, _ apps: [InstalledApp]) -> String? {
        let name = InstallerName(file.url.deletingPathExtension().lastPathComponent)
        guard let key = name.key else { return nil }
        for app in apps where app.names.contains(key) {
            if let added = app.added, added >= file.added { return "Ya instalaste la app. El instalador no hace falta" }
            if let wanted = name.version, let has = app.version, InstallerName.isAtLeast(has, wanted) { return "Ya tienes esa versión o una más nueva" }
        }
        return nil
    }

    /// Groups of identical files; the first of each one is the one that stays.
    private static func identical(_ files: [File]) -> [[File]] {
        let sameSize = Dictionary(grouping: files.filter { $0.size > 0 && $0.size < 4_000_000_000 }, by: \.size).values.filter { $0.count > 1 }
        return sameSize.flatMap { group in
            Dictionary(grouping: group.compactMap { file in FileOrganizerService.shared.sha256Hex(of: file.url).map { (hash: $0, file: file) } }, by: \.hash)
                .values.filter { $0.count > 1 }
                .map { $0.map(\.file).sorted { a, b in
                    let x = looksLikeCopy(a.url), y = looksLikeCopy(b.url)
                    return x == y ? (a.added, a.url.path) < (b.added, b.url.path) : !x
                } }
        }
    }

    static func looksLikeCopy(_ url: URL) -> Bool {
        let name = url.deletingPathExtension().lastPathComponent
        return name.range(of: #"(\s?\(\d+\)|\s(copia|copy)(\s\d+)?|\s\d)$"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    static func isScreenshot(_ url: URL) -> Bool {
        guard ["png", "jpg", "jpeg", "heic", "tiff"].contains(url.pathExtension.lowercased()) else { return false }
        let name = url.lastPathComponent.lowercased()
        if ["screenshot", "screen shot", "captura de pantalla", "cleanshot"].contains(where: name.hasPrefix) { return true }
        return getxattr(url.path, "com.apple.metadata:kMDItemIsScreenCapture", nil, 0, 0, 0) >= 0
    }

    /// Documents, photos, videos, audio and code are never a habit: losing one of those matters.
    static func habitTopic(_ url: URL) -> String? {
        let ext = url.pathExtension.lowercased()
        guard !ext.isEmpty, !precious.contains(ext), !FileFeatures.documentExtensions.contains(ext) else { return nil }
        return "ext:\(ext)"
    }
    private static let precious: Set<String> = Set("""
        pdf doc docx xls xlsx csv ppt pptx pages numbers key txt md rtf odt epub xml json p12 pem key pfx cer kdbx \
        jpg jpeg png heic heif gif webp tif tiff raw dng svg psd ai sketch fig mov mp4 m4v avi mkv webm \
        mp3 m4a wav aac flac ogg opus aiff swift py js ts html css sql sqlite db zip rar 7z tar gz
        """.split { $0 == " " || $0 == "\n" }.map(String.init))

    /// Checked again right before moving it: the copy that stays, the app and the unzipped folder must still be there.
    static func stillHolds(_ suggestion: DiscardSuggestion, memory: DiscardMemory, apps: () -> [InstalledApp], now: Date = Date()) -> Bool {
        guard DocumentAnalysis.fingerprint(suggestion.url) == suggestion.signature else { return false }
        switch suggestion.kind {
        case .copy:
            guard let witness = suggestion.witness, witness.path != suggestion.url.path,
                  let hash = FileOrganizerService.shared.sha256Hex(of: suggestion.url) else { return false }
            return FileOrganizerService.shared.sha256Hex(of: witness) == hash
        case .unzipped:
            return ZipListing.extracted(suggestion.url) != nil
        case .installer:
            guard let v = try? suggestion.url.resourceValues(forKeys: [.addedToDirectoryDateKey, .creationDateKey]) else { return false }
            let file = File(url: suggestion.url, size: suggestion.size, modified: now, added: v.addedToDirectoryDate ?? v.creationDate ?? now, signature: suggestion.signature)
            return installed(file, apps()) != nil
        default:
            return true
        }
    }
}

// MARK: - Outcome

/// What just went to the Trash, with its way back.
struct DiscardNotice: Equatable, Identifiable {
    let id = UUID()
    let records: [UUID]
    let bytes: Int64
    let skipped: Int
    /// Temporaries that reached their date: the user did not just ask for it, so the notice waits.
    let automatic: Bool

    var text: String {
        let n = records.count
        var text = automatic ? (n == 1 ? "1 temporal cumplió su plazo y está en la Papelera" : "\(n.formatted()) temporales cumplieron su plazo y están en la Papelera")
                             : (n == 1 ? "1 archivo está en la Papelera" : "\(n.formatted()) archivos están en la Papelera")
        if n == 0 { text = "No se envió nada a la Papelera" }
        if skipped > 0 { text += skipped == 1 ? ". 1 cambió o ya no está, así que no se tocó" : ". \(skipped) cambiaron o ya no están, así que no se tocaron" }
        return text
    }
}

// MARK: - App

extension AppState {
    var sureDiscards: [DiscardSuggestion] { discardSuggestions.filter(\.isSure) }
    /// Everything that was read in this folder, also what waits to be discarded.
    var everyFile: [BatchTriageItem] { batchItems + setAside.values }

    func loadDiscardMemory() {
        do { discardMemory = try discardStore.load() } catch {
            // Never write over something that could not be read.
            discardStoreIsReadable = false
            discardMemory.suggests = false
            statusBanner = "No se pudo leer la lista de temporales. Ordivo no borrará nada hasta poder leerla."
        }
    }

    func editDiscardMemory(_ change: (inout DiscardMemory) -> Void) {
        guard discardStoreIsReadable else { return }
        var copy = discardMemory
        change(&copy)
        guard copy != discardMemory else { return }
        do {
            try discardStore.save(copy)
            discardMemory = copy
        } catch { statusBanner = "No se pudo guardar el cambio: \(error.localizedDescription)" }
    }

    /// Splits a fresh list: what can go waits aside, so it does not count as "missing a place".
    func adopt(_ rows: [BatchTriageItem], suggestions: [DiscardSuggestion]) {
        forgetMissingTemporaries()
        let marked = Set(discardMemory.marks.map(\.path))
        let sure = Set(suggestions.filter(\.isSure).map(\.url.path))
        discardSuggestions = suggestions
        setAside = Dictionary(rows.filter { marked.contains($0.url.path) || sure.contains($0.url.path) }.map { ($0.url, $0) }, uniquingKeysWith: { $1 })
        batchItems = rows.filter { setAside[$0.url] == nil }
    }

    /// Looks again without reading the whole folder.
    func refreshDiscards(now: Date = Date()) async {
        guard !isScanningBatch, !isOrganizingBatch else { return }
        let folder = URL(fileURLWithPath: batchSourcePath, isDirectory: true), memory = discardMemory, path = batchSourcePath
        let found = await Task.detached(priority: .utility) {
            DiscardScanner.scan(folder: folder, memory: memory, apps: InstalledApp.all(), now: now)
        }.value
        guard path == batchSourcePath, !isScanningBatch, !isOrganizingBatch, memory == discardMemory else { return }
        discardSuggestions = found
        let sure = Set(found.filter(\.isSure).map(\.url))
        for item in batchItems where sure.contains(item.url) && !item.userOverridden { setAside[item.url] = item }
        batchItems.removeAll { setAside[$0.url] != nil }
    }

    // MARK: Temporary

    /// Only files: a folder may keep changing inside without Ordivo noticing.
    func markTemporary(_ urls: [URL], days: Int, now: Date = Date()) {
        guard !isOrganizingBatch else { return }
        if let service = urls.compactMap({ FileOrganizerService.cloudService(for: $0) }).first {
            statusBanner = "Los temporales solo funcionan con archivos de este Mac, no con los de \(service)."
            return
        }
        let due = now.addingTimeInterval(Double(days) * 86_400)
        let marks = urls.compactMap { url -> TemporaryMark? in
            guard let signature = DocumentAnalysis.fingerprint(url) else { return nil }
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            return TemporaryMark(path: url.path, signature: signature, size: Int64(size), markedAt: now, due: due)
        }
        guard !marks.isEmpty else { return }
        let paths = Set(marks.map(\.path))
        editDiscardMemory { memory in
            memory.marks.removeAll { paths.contains($0.path) }
            memory.marks += marks
        }
        for item in batchItems where paths.contains(item.url.path) { setAside[item.url] = item }
        batchItems.removeAll { paths.contains($0.url.path) }
        discardSuggestions.removeAll { paths.contains($0.url.path) }
        if pendingQueue.contains(where: { paths.contains($0.url.path) }) {
            pendingQueue.removeAll { paths.contains($0.url.path) }
            if let next = pendingQueue.first { onShowTriagePanel?(next) } else { onHideTriagePanel?() }
        }
        statusBanner = marks.count == 1
            ? "✓ «\(marks[0].url.lastPathComponent)» irá a la Papelera en \(TemporaryMark.label(days))."
            : "✓ \(marks.count) archivos irán a la Papelera en \(TemporaryMark.label(days))."
    }

    func postpone(_ mark: TemporaryMark, days: Int, now: Date = Date()) {
        editDiscardMemory { memory in
            if let index = memory.marks.firstIndex(where: { $0.id == mark.id }) { memory.marks[index].due = now.addingTimeInterval(Double(days) * 86_400) }
        }
    }

    // MARK: Keep

    func keepFiles(_ urls: [URL]) {
        let paths = Set(urls.map(\.path))
        let topics = discardSuggestions.filter { paths.contains($0.url.path) }.map(\.topic)
        editDiscardMemory { memory in
            memory.marks.removeAll { paths.contains($0.path) }
            for url in urls { if let signature = DocumentAnalysis.fingerprint(url) { memory.kept.insert(signature) } }
            topics.forEach { memory.vote($0, -1) }
        }
        bringBack(paths)
    }

    func alwaysKeep(_ topic: String) {
        let paths = Set(discardSuggestions.filter { $0.topic == topic }.map(\.url.path))
        editDiscardMemory { $0.alwaysKeep.insert(topic); $0.votes[topic] = nil }
        bringBack(paths)
    }

    private func bringBack(_ paths: Set<String>) {
        discardSuggestions.removeAll { paths.contains($0.url.path) }
        let returning = setAside.values.filter { paths.contains($0.url.path) }
        for item in returning { setAside[item.url] = nil }
        batchItems = (batchItems + returning).sorted { ($0.relativeFolder, $0.filename) < ($1.relativeFolder, $1.filename) }
    }

    // MARK: To the Trash

    /// Sends these files to the Trash, checking each one again first. `landed` is called for every file, for the drawing.
    @discardableResult
    func discard(_ files: [DiscardSuggestion], automatic: Bool = false, landed: ((URL) -> Void)? = nil) async -> DiscardNotice? {
        guard !isOrganizingBatch, !isDiscarding, !files.isEmpty else { return nil }
        isDiscarding = true
        defer { isDiscarding = false }
        let memory = discardMemory
        let apps = files.contains { $0.kind == .installer } ? await Task.detached { InstalledApp.all() }.value : []
        var records: [MoveRecord] = [], gone: Set<String> = []
        for file in files {
            let result = await Task.detached(priority: .userInitiated) { () -> MoveRecord? in
                guard FileOrganizerService.cloudService(for: file.url) == nil,
                      DiscardScanner.stillHolds(file, memory: memory, apps: { apps }), let target = try? TrashBin.put(file.url) else { return nil }
                var record = MoveRecord(filename: file.url.lastPathComponent, sourcePath: file.url.path, destinationPath: target.path,
                                        category: "Papelera", wasAutoMoved: automatic, wasStaged: false, fileSize: file.size)
                record.discardReason = file.kind == .expired ? "Temporal que cumplió su plazo" : file.reason
                record.discardIdentity = TrashBin.identity(of: target)
                return record
            }.value
            guard let record = result else { continue }
            records.append(record)
            gone.insert(file.url.path)
            discardedItems[record.id] = everyFile.first { $0.url == file.url }
            moveHistory.insert(record, at: 0)
            landed?(file.url)
        }
        if moveHistory.count > MoveRecord.historyLimit { moveHistory = Array(moveHistory.prefix(MoveRecord.historyLimit)) }
        editDiscardMemory { memory in
            memory.marks.removeAll { gone.contains($0.path) }
            for file in files where gone.contains(file.url.path) {
                if let topic = file.kind == .byHand || file.kind == .expired ? Self.learnableTopic(file.url) : file.topic { memory.vote(topic, 1) }
            }
        }
        discardSuggestions.removeAll { gone.contains($0.url.path) }
        batchItems.removeAll { gone.contains($0.url.path) }
        pendingQueue.removeAll { gone.contains($0.url.path) }
        setAside = setAside.filter { !gone.contains($0.key.path) }
        if !records.isEmpty { persist() }
        let notice = DiscardNotice(records: records.map(\.id), bytes: records.reduce(0) { $0 + $1.fileSize }, skipped: files.count - records.count, automatic: automatic)
        if !automatic || !records.isEmpty { discardNotice = notice }
        return notice
    }

    /// The user's own decision about any file of the list.
    func discardByHand(_ urls: [URL]) async {
        let files = urls.compactMap { url -> DiscardSuggestion? in
            guard let signature = DocumentAnalysis.fingerprint(url) else { return nil }
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            return DiscardSuggestion(url: url, kind: .byHand, reason: "Lo borraste tú", size: Int64(size), signature: signature, topic: DiscardKind.byHand.rawValue)
        }
        await discard(files)
        if pendingQueue.isEmpty { onHideTriagePanel?() }
    }

    private static func learnableTopic(_ url: URL) -> String? {
        DiscardScanner.isScreenshot(url) ? DiscardKind.screenshot.rawValue : DiscardScanner.habitTopic(url)
    }

    /// Files that were moved, renamed or deleted are no longer temporary. A disk that is not connected is not a deletion.
    func forgetMissingTemporaries() {
        let fm = FileManager.default
        let missing = Set(discardMemory.marks.filter { !fm.fileExists(atPath: $0.path) && fm.fileExists(atPath: $0.url.deletingLastPathComponent().path) }.map(\.id))
        if !missing.isEmpty { editDiscardMemory { $0.marks.removeAll { missing.contains($0.id) } } }
    }

    /// Temporaries whose date arrived. One that changed since it was marked is not touched: it becomes a question.
    @discardableResult
    func expireTemporaries(now: Date = Date()) async -> [MoveRecord] {
        guard discardStoreIsReadable, !isOrganizingBatch, !isDiscarding else { return [] }
        forgetMissingTemporaries()
        let due = discardMemory.marks.filter { $0.due <= now && DocumentAnalysis.fingerprint($0.url) == $0.signature }
        guard !due.isEmpty else { return [] }
        let files = due.map { DiscardSuggestion(url: $0.url, kind: .expired, reason: "Temporal", size: $0.size, signature: $0.signature, topic: DiscardKind.expired.rawValue) }
        guard let notice = await discard(files, automatic: true) else { return [] }
        let ids = Set(notice.records)
        let records = moveHistory.filter { ids.contains($0.id) }
        if !records.isEmpty { onShowDiscardToast?(records) }
        return records
    }

    func undoDiscard(_ ids: [UUID]) async {
        let count = await undoRecords(ids)
        let back = moveHistory.filter { ids.contains($0.id) && $0.undone }
        if discardNotice?.records == ids { discardNotice = nil }
        statusBanner = count == ids.count ? (count == 1 ? "↩ El archivo volvió a su carpeta." : "↩ Los \(count) archivos volvieron a su carpeta.")
            : "\(count) volvieron a su carpeta. \(ids.count - count) ya no estaban en la Papelera."
        // Back to the list with what was already known, without reading the folder again: that would forget
        // the destinations the user chose for the others.
        let known = Set(everyFile.map(\.url))
        let items = back.compactMap { discardedItems.removeValue(forKey: $0.id) }.filter { !known.contains($0.url) }
        batchItems = (batchItems + items).sorted { ($0.relativeFolder, $0.filename) < ($1.relativeFolder, $1.filename) }
        if back.contains(where: { record in
            let url = URL(fileURLWithPath: record.sourcePath)
            return url.deletingLastPathComponent().path == URL(fileURLWithPath: batchSourcePath).path
                && !url.lastPathComponent.hasPrefix("~$") && !everyFile.contains { $0.url.path == url.path }
        }) { scanExistingDownloads() }
    }

    /// The user took it back: do not suggest it again, and do not count it as a habit.
    func didRestoreDiscarded(_ record: MoveRecord, at url: URL) {
        guard record.discardReason != nil else { return }
        editDiscardMemory { memory in
            if let signature = DocumentAnalysis.fingerprint(url) { memory.kept.insert(signature) }
            if let topic = Self.learnableTopic(url) { memory.vote(topic, -1) }
        }
    }
}
