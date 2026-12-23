import Foundation
import CoreServices

/// Search over the files that are already organized.
///
/// The list is built by walking the organized folder and reading only names, dates, sizes
/// and Finder tags. No file is ever opened, so cloud placeholders are not downloaded.
/// Text inside documents comes from the Spotlight index that macOS already keeps.

// MARK: - Text

enum SearchText {
    /// Lowercase, without accents or ñ, with `_` as a space. NFC and NFD names give the same result.
    static func fold(_ text: String) -> [UInt8] {
        var ascii = [UInt8]()
        ascii.reserveCapacity(text.utf8.count)
        var isASCII = true
        for byte in text.utf8 {
            guard byte < 0x80 else { isASCII = false; break }
            ascii.append(lowered(byte))
        }
        if isASCII { return ascii }
        return text
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .utf8.map(lowered)
    }

    private static func lowered(_ byte: UInt8) -> UInt8 {
        if byte == UInt8(ascii: "_") { return UInt8(ascii: " ") }
        return (65...90).contains(byte) ? byte + 32 : byte
    }

    /// Letters and digits. Any non-ASCII byte counts as a letter (other alphabets).
    static func isWordByte(_ byte: UInt8) -> Bool {
        (48...57).contains(byte) || (97...122).contains(byte) || byte >= 0x80
    }

    /// Words that say nothing about the file; ignored unless the query has nothing else.
    private static let connectors: Set<String> = [
        "a", "al", "con", "de", "del", "el", "en", "la", "las", "lo", "los", "o", "para", "por", "un", "una", "y"
    ]

    /// Words of a query as typed, without connectors or repeats.
    static func words(_ query: String) -> [String] {
        let all = query.replacingOccurrences(of: "_", with: " ").split(whereSeparator: \.isWhitespace).map(String.init)
        let useful = all.filter { !connectors.contains($0.lowercased()) }
        var seen = Set<[UInt8]>()
        return (useful.isEmpty ? all : useful).filter { seen.insert(fold($0)).inserted }
    }

    enum Match: Int { case none, inside, wordStart, wholeWord }

    /// Best way in which `needle` appears in `text`.
    static func match(_ needle: [UInt8], in text: [UInt8]) -> Match {
        guard !needle.isEmpty, needle.count <= text.count else { return .none }
        return text.withUnsafeBytes { hay in
            needle.withUnsafeBytes { pin in
                var best = Match.none
                var from = 0
                while from + pin.count <= hay.count,
                      let hit = memmem(hay.baseAddress! + from, hay.count - from, pin.baseAddress!, pin.count) {
                    let start = UnsafeRawPointer(hit) - hay.baseAddress!
                    let end = start + pin.count
                    let opens = start == 0 || !isWordByte(hay[start - 1]) || !isWordByte(pin[0])
                    let closes = end == hay.count || !isWordByte(hay[end]) || !isWordByte(pin[pin.count - 1])
                    if opens && closes { return .wholeWord }
                    let found: Match = opens ? .wordStart : .inside
                    if found.rawValue > best.rawValue { best = found }
                    from = start + 1
                }
                return best
            }
        }
    }
}

// MARK: - Dates

/// The date of what the file contains. Moving or downloading a file changes its system date, so the
/// date in the name (`2019-05-02_…`, `IMG_20190502_…`) and then the folder (`2009/2009-01-Enero`) go first.
struct SearchDate: Hashable, Comparable {
    var year: Int
    var month = 0   // 0: unknown
    var day = 0

    static func < (a: SearchDate, b: SearchDate) -> Bool {
        (a.year, a.month, a.day) < (b.year, b.month, b.day)
    }

    static let monthNames = ["enero", "febrero", "marzo", "abril", "mayo", "junio", "julio",
                             "agosto", "septiembre", "octubre", "noviembre", "diciembre"]
    static let englishMonthNames = ["January", "February", "March", "April", "May", "June", "July",
                                    "August", "September", "October", "November", "December"]

    var monthName: String? { (1...12).contains(month) ? Self.monthNames[month - 1] : nil }

    var display: String {
        guard (1...12).contains(month) else { return String(year) }
        if L10n.isSpanish {
            let name = Self.monthNames[month - 1]
            return day == 0 ? "\(name) de \(year)" : "\(day) \(name.prefix(3)) \(year)"
        }
        let name = Self.englishMonthNames[month - 1]
        return day == 0 ? "\(name) \(year)" : "\(name.prefix(3)) \(day), \(year)"
    }

    static func of(name: String, folders: [String], modified: Date?) -> SearchDate? {
        if let date = inName(name), date.year <= lastYear { return date }
        if let date = folders.reversed().lazy.compactMap(inFolder).first(where: { $0.year <= lastYear }) { return date }
        guard let modified else { return nil }
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: modified)
        return SearchDate(year: parts.year ?? 0, month: parts.month ?? 0, day: parts.day ?? 0)
    }

    /// A full date anywhere in the name: 2019-05-02, 2019_05_02, 2019.05.02 or 20190502.
    static func inName(_ name: String) -> SearchDate? {
        let bytes = Array(name.utf8)
        var i = 0
        while i + 8 <= bytes.count {
            guard isDigit(bytes[i]) else { i += 1; continue }
            if let date = fullDate(bytes, at: i) { return date }
            while i < bytes.count, isDigit(bytes[i]) { i += 1 }
        }
        return nil
    }

    private static func fullDate(_ b: [UInt8], at start: Int) -> SearchDate? {
        guard let year = number(b, start, 4), isYear(year) else { return nil }
        var next = start + 4
        let separator = next < b.count && !isDigit(b[next]) ? b[next] : nil
        if let separator {
            guard separators.contains(separator) else { return nil }
            next += 1
        }
        guard let month = number(b, next, 2), (1...12).contains(month) else { return nil }
        next += 2
        if let separator {
            guard next < b.count, b[next] == separator else { return nil }
            next += 1
        }
        guard let day = number(b, next, 2), (1...31).contains(day) else { return nil }
        next += 2
        guard next == b.count || !isDigit(b[next]) else { return nil }
        return SearchDate(year: year, month: month, day: day)
    }

    /// A folder that starts with a year: 2009, 2009-01-Enero, 2009-05-02 paseo.
    static func inFolder(_ name: String) -> SearchDate? {
        let b = Array(name.utf8)
        if let date = fullDate(b, at: 0) { return date }
        guard let year = number(b, 0, 4), isYear(year) else { return nil }
        guard b.count > 4 else { return SearchDate(year: year) }
        guard !SearchText.isWordByte(b[4] | 0x20) else { return nil }   // | 0x20: lowercase
        if separators.contains(b[4]), let month = number(b, 5, 2), (1...12).contains(month), b.count == 7 || !isDigit(b[7]) {
            return SearchDate(year: year, month: month)
        }
        return SearchDate(year: year)
    }

    private static let separators: [UInt8] = [UInt8(ascii: "-"), UInt8(ascii: "."), UInt8(ascii: "_")]
    /// Next year's plans are fine; 2038-01-18 is a broken clock, not a date.
    private static let lastYear = Calendar(identifier: .gregorian).component(.year, from: Date()) + 1
    private static func isDigit(_ byte: UInt8) -> Bool { (48...57).contains(byte) }
    private static func isYear(_ value: Int) -> Bool { (1950...2049).contains(value) }
    private static func number(_ b: [UInt8], _ start: Int, _ length: Int) -> Int? {
        guard start + length <= b.count else { return nil }
        var value = 0
        for i in start..<(start + length) {
            guard isDigit(b[i]) else { return nil }
            value = value * 10 + Int(b[i] - 48)
        }
        return value
    }
}

// MARK: - Files

enum SearchKind: String, CaseIterable, Identifiable {
    case document = "Documentos"
    case spreadsheet = "Hojas de cálculo"
    case presentation = "Presentaciones"
    case image = "Fotos e imágenes"
    case video = "Videos"
    case audio = "Audios"
    case archive = "Comprimidos"
    case project = "Proyectos de código"
    case other = "Otros"

    var id: String { rawValue }

    var localizedName: String {
        switch self {
        case .document: return L10n.t("Documents", "Documentos")
        case .spreadsheet: return L10n.t("Spreadsheets", "Hojas de cálculo")
        case .presentation: return L10n.t("Presentations", "Presentaciones")
        case .image: return L10n.t("Photos & Images", "Fotos e imágenes")
        case .video: return L10n.t("Videos", "Videos")
        case .audio: return L10n.t("Audio", "Audios")
        case .archive: return L10n.t("Archives", "Comprimidos")
        case .project: return L10n.t("Code Projects", "Proyectos de código")
        case .other: return L10n.t("Other", "Otros")
        }
    }

    private static let byExtension: [String: SearchKind] = {
        let groups: [(SearchKind, String)] = [
            (.document, "pdf doc docx odt rtf rtfd txt md pages epub mobi html htm tex"),
            (.spreadsheet, "xls xlsx xlsm ods csv tsv numbers"),
            (.presentation, "ppt pptx pps ppsx odp key"),
            (.image, "jpg jpeg png heic heif gif tif tiff bmp webp raw cr2 nef arw dng svg eps ai psd ico"),
            (.video, "mp4 mov m4v avi mkv 3gp 3g2 mpg mpeg wmv flv webm mts vob"),
            (.audio, "mp3 m4a ogg opus wav aac flac aiff aif wma amr"),
            (.archive, "zip rar 7z tar gz tgz bz2 xz dmg iso"),
            (.project, "xcodeproj xcworkspace")
        ]
        return Dictionary(uniqueKeysWithValues: groups.flatMap { kind, list in
            list.split(separator: " ").map { (String($0), kind) }
        })
    }()

    init(fileExtension: String) {
        self = Self.byExtension[fileExtension.lowercased()] ?? .other
    }
}

struct SearchFile: Identifiable {
    let path: String
    let name: String
    /// Folders between the organized root and the file: category first, then the subtopic.
    let folders: [String]
    let kind: SearchKind
    let date: SearchDate?
    let size: Int64?

    fileprivate let nameKey: [UInt8]
    fileprivate let folderKey: [UInt8]
    fileprivate let tagKeys: Set<[UInt8]>
    fileprivate let metaKey: [UInt8]

    var id: String { path }
    var url: URL { URL(fileURLWithPath: path) }

    init(path: String, name: String, folders: [String], isProject: Bool = false, tags: [String] = [],
         modified: Date? = nil, size: Int64? = nil) {
        let ext = (name as NSString).pathExtension.lowercased()
        self.path = path
        self.name = name
        self.folders = folders
        self.size = size
        kind = isProject ? .project : SearchKind(fileExtension: ext)
        date = SearchDate.of(name: name, folders: folders, modified: modified)
        nameKey = SearchText.fold(name)
        folderKey = SearchText.fold(folders.joined(separator: " / "))
        tagKeys = Set((tags + folders).map(SearchText.fold))
        var meta = tags + [kind.rawValue, ext]
        if let date {
            meta.append(String(date.year))
            if let month = date.monthName { meta.append(month) }
        }
        metaKey = SearchText.fold(meta.joined(separator: " / "))
    }

    /// Photos and videos carry the names of the people in them as Finder tags.
    func shows(person key: [UInt8]) -> Bool { tagKeys.contains(key) }
}

struct SearchFilter: Equatable {
    var kind: SearchKind?
    var year: Int?
    var person: String?

    var isEmpty: Bool { self == SearchFilter() }
}

struct SearchHit: Identifiable {
    let file: SearchFile
    /// Some word was found only in the text of the document.
    let onlyInText: Bool
    var id: String { file.path }
}

// MARK: - Index

/// Immutable list of files, safe to search from any thread.
struct FileSearchIndex {
    let files: [SearchFile]
    let years: [Int]
    let kinds: [SearchKind]
    let built = Date()

    init(files: [SearchFile]) {
        self.files = files
        years = Set(files.compactMap { $0.date?.year }).sorted(by: >)
        let present = Set(files.map(\.kind))
        kinds = SearchKind.allCases.filter(present.contains)
    }

    /// Of these names, the ones that appear in some file.
    func people(among names: [String]) -> [String] {
        names.filter { name in
            let key = SearchText.fold(name)
            return !key.isEmpty && files.contains { $0.shows(person: key) }
        }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// Files that contain every word, best first and then most recent first.
    /// `textHits`: for each word of the query, the files whose text contains it.
    func search(_ query: String, filter: SearchFilter = SearchFilter(),
                textHits: [String: Set<String>] = [:]) -> [SearchHit] {
        let words = SearchText.words(query)
        let needles = words.map { (key: SearchText.fold($0), inText: textHits[$0]) }
        let phrase = SearchText.fold(query.trimmingCharacters(in: .whitespacesAndNewlines))
        let person = filter.person.map(SearchText.fold)
        var found: [(hit: SearchHit, score: Int)] = []

        for (position, file) in files.enumerated() {
            if position % 2048 == 0, Task.isCancelled { return [] }
            if let kind = filter.kind, file.kind != kind { continue }
            if let year = filter.year, file.date?.year != year { continue }
            if let person, !file.shows(person: person) { continue }

            var score = 0
            var onlyInText = false
            var matches = true
            for needle in needles {
                let points = Self.points(needle.key, file)
                if points > 0 {
                    score += points
                } else if let paths = needle.inText, paths.contains(file.path) {
                    score += 1
                    onlyInText = true
                } else {
                    matches = false
                    break
                }
            }
            guard matches else { continue }
            if !needles.isEmpty {
                switch SearchText.match(phrase, in: file.nameKey) {
                case .wholeWord: score += 12
                case .wordStart: score += 8
                case .inside, .none: break
                }
            }
            found.append((SearchHit(file: file, onlyInText: onlyInText), score))
        }

        found.sort { a, b in
            if a.score != b.score { return a.score > b.score }
            let first = a.hit.file.date ?? SearchDate(year: 0), second = b.hit.file.date ?? SearchDate(year: 0)
            if first != second { return first > second }
            return a.hit.file.path < b.hit.file.path
        }
        return found.map(\.hit)
    }

    private static func points(_ needle: [UInt8], _ file: SearchFile) -> Int {
        let best: Int
        switch SearchText.match(needle, in: file.nameKey) {
        case .wholeWord: return 10
        case .wordStart: return 8
        case .inside: best = 3
        case .none: best = 0
        }
        // Type, date and tags only by the start of a word: "ana" should not bring every "semana".
        switch SearchText.match(needle, in: file.metaKey) {
        case .wholeWord: return 6
        case .wordStart: return 5
        case .inside, .none: break
        }
        switch SearchText.match(needle, in: file.folderKey) {
        case .wholeWord: return max(best, 5)
        case .wordStart: return max(best, 4)
        case .inside: return max(best, 1)
        case .none: return best
        }
    }
}

// MARK: - Reading the disk

enum FileSearchScanner {
    enum Problem: Error, Equatable { case diskMissing, folderMissing }

    /// Generated folders that never hold the user's own files.
    private static let skipped: Set<String> = [
        "node_modules", "DerivedData", "__pycache__", "venv", "pnpm-store", "pnpm-store-backup"
    ]
    /// A folder with one of these is a code project: one result, not thousands of source files.
    private static let projectMarkers: Set<String> = [
        ".git", "package.json", "Package.swift", "Cargo.toml", "go.mod", "pyproject.toml",
        "Gemfile", "pubspec.yaml", "Podfile", "project.comfystudio"
    ]
    private static let keys: Set<URLResourceKey> = [
        .isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .isPackageKey,
        .contentModificationDateKey, .fileSizeKey, .tagNamesKey
    ]

    /// `structure`: folders of Ordivo's own tree ("Category/Subtopic"). They are never taken for a
    /// project, so a stray package.json cannot hide everything below them.
    static func scan(rootPath: String, structure: [String] = [],
                     progress: @Sendable (Int) -> Void = { _ in }) throws -> FileSearchIndex {
        let organizer = FileOrganizerService.shared
        let fm = FileManager.default
        func check() throws {
            guard organizer.isDestinationAvailable(rootPath: rootPath) else { throw Problem.diskMissing }
            var isDir: ObjCBool = false
            guard !rootPath.isEmpty, fm.fileExists(atPath: rootPath, isDirectory: &isDir), isDir.boolValue else {
                throw Problem.folderMissing
            }
        }
        try check()

        var ownFolders = Set<[UInt8]>()
        for path in structure {
            var key = ""
            for part in path.split(separator: "/") {
                key += (key.isEmpty ? "" : "/") + part.trimmingCharacters(in: .whitespaces)
                ownFolders.insert(SearchText.fold(key))
            }
        }

        var files: [SearchFile] = []
        var pending: [(url: URL, folders: [String])] = [(URL(fileURLWithPath: rootPath, isDirectory: true), [])]
        while let (dir, folders) = pending.popLast() {
            try Task.checkCancellation()
            try autoreleasepool {
                guard let children = try? fm.contentsOfDirectory(
                    at: dir, includingPropertiesForKeys: Array(keys), options: []) else { return }
                let isProject = folders.count > 1
                    && children.contains { projectMarkers.contains($0.lastPathComponent) || $0.pathExtension == "xcodeproj" }
                    && !ownFolders.contains(SearchText.fold(folders.joined(separator: "/")))
                if isProject {
                    let values = try? dir.resourceValues(forKeys: keys)
                    files.append(SearchFile(path: dir.path, name: dir.lastPathComponent, folders: Array(folders.dropLast()),
                                            isProject: true, tags: values?.tagNames ?? [], modified: values?.contentModificationDate))
                    return
                }
                for child in children {
                    let name = child.lastPathComponent
                    if name.hasPrefix(".") || name.hasPrefix("~$") || name == "Icon\r" { continue }
                    guard let values = try? child.resourceValues(forKeys: keys), values.isSymbolicLink != true else { continue }
                    if values.isDirectory == true, values.isPackage != true {
                        if !skipped.contains(name) { pending.append((child, folders + [name])) }
                        continue
                    }
                    guard values.isRegularFile == true || values.isPackage == true else { continue }
                    files.append(SearchFile(path: child.path, name: name, folders: folders, tags: values.tagNames ?? [],
                                            modified: values.contentModificationDate, size: values.fileSize.map(Int64.init)))
                    if files.count % 500 == 0 {
                        try Task.checkCancellation()
                        progress(files.count)
                    }
                }
            }
        }
        // A disk unplugged halfway reads as a short list: say so instead of showing it as complete.
        try check()
        return FileSearchIndex(files: files)
    }
}

// MARK: - Text inside documents

enum DocumentTextSearch {
    /// Enough for any useful query; keeps a very common word from filling memory.
    private static let limit = 20_000

    /// Spotlight condition for documents with a word that starts with `word`.
    static func condition(for word: String) -> String {
        var escaped = ""
        for character in word {
            if "\\\"*".contains(character) { escaped.append("\\") }
            escaped.append(character)
        }
        return "kMDItemTextContent == \"\(escaped)*\"cdw"
    }

    /// Paths of the files under `rootPath` whose text has each word. Blocks: call it off the main thread.
    static func hits(words: [String], rootPath: String) -> [String: Set<String>] {
        var result: [String: Set<String>] = [:]
        for word in words {
            if Task.isCancelled { return [:] }
            result[word] = Set(run(condition(for: word), rootPath: rootPath, limit: limit))
        }
        return result
    }

    /// False when macOS does not keep a Spotlight index of that disk.
    static func isAvailable(rootPath: String) -> Bool {
        !run("kMDItemTextContent == \"*\"", rootPath: rootPath, limit: 1).isEmpty
    }

    private static func run(_ condition: String, rootPath: String, limit: Int) -> [String] {
        guard let query = MDQueryCreate(kCFAllocatorDefault, condition as CFString, nil, nil) else { return [] }
        MDQuerySetSearchScope(query, [rootPath] as CFArray, 0)
        MDQuerySetMaxCount(query, limit)
        guard MDQueryExecute(query, CFOptionFlags(kMDQuerySynchronous.rawValue)) else { return [] }
        return (0..<MDQueryGetResultCount(query)).compactMap { index in
            guard let pointer = MDQueryGetResultAtIndex(query, index) else { return nil }
            let item = Unmanaged<MDItem>.fromOpaque(pointer).takeUnretainedValue()
            return MDItemCopyAttribute(item, kMDItemPath) as? String
        }
    }
}
