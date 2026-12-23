import Foundation
import CryptoKit

struct CleanupCandidate: Identifiable, Hashable {
    let url: URL
    let signature: String
    let digest: String
    let kind: String
    let detail: String
    let size: Int64
    let witness: URL?
    let priority: Bool
    var id: String {
        SHA256.hash(data: Data((url.path + "|" + digest).utf8)).map { String(format:"%02x",$0) }.joined()
    }

    static func scan(_ rows: [BatchTriageItem]) -> [Self] {
        var result = [Self]()
        let files = rows.filter { !$0.isDirectory && !$0.isDevProjectBundle && !$0.url.pathComponents.contains(CleanupRecord.folder) }
        let counts = Dictionary(grouping: files, by: \.fileSize)
        var first = [String:URL]()
        let formats = Set("pdf doc docx xls xlsx ppt pptx txt rtf csv odt pages jpg jpeg png heic webp gif tiff mov mp4 m4v avi mkv ogg opus mp3 m4a wav aac flac".split(separator:" ").map(String.init))
        // The one that looks like the original stays, as in "Para borrar".
        for row in files.sorted(by: { a, b in
            let x = DiscardScanner.looksLikeCopy(a.url), y = DiscardScanner.looksLikeCopy(b.url)
            return x == y ? a.url.path < b.url.path : !x
        }) {
            let url = row.url
            guard formats.contains(url.pathExtension.lowercased()),
                  let key = DocumentAnalysis.fingerprint(url) else { continue }
            if let a = row.audioReview {
                guard [.hello,.thanks,.bye,.confirmation,.empty].contains(a.topic) else { continue }
                let reason = a.topic == .empty ? "Escuchar antes de decidir. Puede contener voz." :
                    (a.strong ? "Posible respuesta breve" : "Podría contener más información")
                result.append(Self(url:url,signature:key,digest:a.digest,kind:a.topic.rawValue,
                    detail:"\(a.duration) · \(reason)",size:row.fileSize,witness:nil,
                    priority:a.strong && a.seconds <= 5 && a.topic != .empty && !a.duplicate))
                continue
            }
            guard row.fileSize > 0, (counts[row.fileSize]?.count ?? 0) > 1,
                  !FeatureExtractor.isCloudDatalessPlaceholder(url: url),
                  let hash = FileOrganizerService.shared.sha256Hex(of:url),
                  DocumentAnalysis.fingerprint(url) == key else { continue }
            if let original = first[hash] {
                result.append(Self(url:url,signature:key,digest:hash,kind:"Copias exactas · " + url.pathExtension.lowercased(),
                    detail:"Se conserva " + original.path,size:row.fileSize,witness:original,priority:true))
            } else { first[hash] = url }
        }
        return result
    }
}

struct CleanupRecord: Codable, Identifiable {
    static let folder = ".Ordivo-Recovery"
    var id = UUID()
    let original: URL
    let digest: String
    let kind: String
    let decisionID: String
    var date = Date()
    var parked: URL {
        original.deletingLastPathComponent().appendingPathComponent(Self.folder)
            .appendingPathComponent(id.uuidString).appendingPathComponent(original.lastPathComponent)
    }
    var eligible: Date { date.addingTimeInterval(30 * 86400) }
}

struct CleanupMemory: Codable {
    enum Rule: String, Codable { case protect, suggest }
    struct Decision: Codable { let kind: String; let kept: Bool }
    var rules = [String:Rule]()
    var decisions = [String:Decision]()
    var bin = [CleanupRecord]()
    var protectedKinds: Set<String> { Set(rules.compactMap { $0.value == .protect ? $0.key : nil }) }
    func protected(_ item: CleanupCandidate) -> Bool {
        decisions[item.id]?.kept == true || rules[item.kind] == .protect
    }
    // One vote per file. Familiar categories change order only, never consent.
    func suggestions(_ items: [CleanupCandidate]) -> [CleanupCandidate] {
        var votes = [String:Int]()
        for d in decisions.values { votes[d.kind,default:0] += d.kept ? -1 : 1 }
        func rank(_ i: CleanupCandidate) -> Int {
            if rules[i.kind] == .suggest { return 3 }
            if votes[i.kind,default:0] >= 3 { return 2 }
            if votes[i.kind,default:0] <= -3 { return -1 }
            return i.priority ? 1 : 0
        }
        return items.filter { !protected($0) }.sorted {
            let a = rank($0), b = rank($1)
            return a == b ? $0.url.path < $1.url.path : a > b
        }
    }
}

struct CleanupStore {
    let file: URL
    init(root: URL = FileOrganizerService.shared.appSupportDir) {
        file = root.appendingPathComponent("cleanup-v1.json")
    }
    func load() throws -> CleanupMemory {
        guard FileManager.default.fileExists(atPath:file.path) else { return CleanupMemory() }
        return try JSONDecoder().decode(CleanupMemory.self,from:Data(contentsOf:file))
    }
    func save(_ memory: CleanupMemory) throws {
        try JSONEncoder().encode(memory).write(to:file,options:.atomic)
        try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:file.path)
    }
    private func verify(_ url: URL, _ hash: String) throws {
        guard let key = DocumentAnalysis.fingerprint(url),
              FileOrganizerService.shared.sha256Hex(of:url) == hash,
              DocumentAnalysis.fingerprint(url) == key else { throw CocoaError(.fileReadCorruptFile) }
    }
    private func move(_ from: URL, _ to: URL) throws {
        guard renamex_np(from.path,to.path,UInt32(RENAME_EXCL)) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue:errno) ?? .EIO)
        }
    }
    private func validateFolder(_ url: URL) throws {
        let flags = try url.resourceValues(forKeys:[.isDirectoryKey,.isSymbolicLinkKey])
        guard flags.isDirectory == true, flags.isSymbolicLink != true else { throw CocoaError(.fileWriteNoPermission) }
    }
    private func existing(_ record: CleanupRecord) throws {
        let dir = record.parked.deletingLastPathComponent()
        try validateFolder(dir.deletingLastPathComponent())
        try validateFolder(dir)
        try verify(record.parked,record.digest)
    }
    func park(_ item: CleanupCandidate) throws {
        var state = try load()
        guard !state.protected(item), !item.url.pathComponents.contains(CleanupRecord.folder),
              DocumentAnalysis.fingerprint(item.url) == item.signature else { throw CocoaError(.fileReadUnknown) }
        try verify(item.url,item.digest)
        if let other = item.witness {
            guard other.resolvingSymlinksInPath() != item.url.resolvingSymlinksInPath() else { throw CocoaError(.fileReadUnknown) }
            try verify(other,item.digest)
        }
        let record = CleanupRecord(original:item.url,digest:item.digest,kind:item.kind,decisionID:item.id)
        let dir = record.parked.deletingLastPathComponent()
        let parent = dir.deletingLastPathComponent()
        let fm = FileManager.default
        if !fm.fileExists(atPath:parent.path) {
            try fm.createDirectory(at:parent,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        }
        try validateFolder(parent)
        try fm.createDirectory(at:dir,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        // Journal first so an interrupted move can always be found.
        state.bin.append(record)
        try save(state)
        do {
            guard DocumentAnalysis.fingerprint(item.url) == item.signature else { throw CocoaError(.fileReadUnknown) }
            try move(item.url,record.parked)
        } catch {
            state.bin.removeLast()
            try save(state)
            throw error
        }
        state.decisions[item.id] = .init(kind:item.kind,kept:false)
        try save(state)
    }
    func recover(_ id: UUID, trash: Bool = false) throws {
        var state = try load()
        guard let idx = state.bin.firstIndex(where: { $0.id == id }) else { throw CocoaError(.fileNoSuchFile) }
        let record = state.bin[idx]
        try existing(record)
        if trash {
            guard Date() >= record.eligible else { throw CocoaError(.fileWriteNoPermission) }
            try FileManager.default.trashItem(at:record.parked,resultingItemURL:nil)
        } else {
            try move(record.parked,record.original)
            state.decisions[record.decisionID] = .init(kind:record.kind,kept:true)
        }
        state.bin.remove(at:idx)
        try save(state)
        _ = rmdir(record.parked.deletingLastPathComponent().path)
    }
}
