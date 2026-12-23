import CryptoKit
import Darwin
import Foundation

// Backup of the organized folder in Google Drive, iCloud or any other folder.
//
// A cloud folder lives on the Mac's own disk: every file copied there takes room until it is uploaded. So the
// backup goes little by little: before each file it checks that the Mac keeps a reserve, gives back the room of
// what is already in the cloud, and waits or stops instead of filling the disk. It never deletes anything from
// the backup and never touches the originals.

/// The place a backup is copied to, as the engine sees it. The tests use one with very little room.
struct BackupPlace {
    enum Upload: Equatable { case uploaded, waiting, failed(full: Bool), gone }

    /// Whether what is copied here is uploaded later, and takes room on the Mac until then.
    var isCloud: (URL) -> Bool
    var freeSpace: (URL) -> Int64
    var upload: (URL) -> Upload
    /// Gives back the local room of a file that is already in the cloud. The file stays in the folder.
    var release: (URL) -> Bool
    /// Does not count the time the Mac is asleep.
    var now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    var sleep: (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) }

    static let live = BackupPlace(
        isCloud: { FileOrganizerService.cloudService(for: $0) != nil },
        freeSpace: { url in
            var info = statfs()
            guard statfs(url.path, &info) == 0 else { return 0 }
            return Int64(info.f_bavail) * Int64(info.f_bsize)
        },
        upload: { url in
            guard let values = try? URL(fileURLWithPath: url.path).resourceValues(forKeys: [.ubiquitousItemIsUploadedKey, .ubiquitousItemUploadingErrorKey]) else { return .gone }
            if values.ubiquitousItemIsUploaded == true { return .uploaded }
            if let error = values.ubiquitousItemUploadingError {
                let full = (error.domain == NSCocoaErrorDomain && error.code == NSUbiquitousFileNotUploadedDueToQuotaError)
                    || (error.domain == "NSFileProviderErrorDomain" && error.code == -1003)
                return .failed(full: full)
            }
            return .waiting
        },
        release: { url in
            let status = try? URL(fileURLWithPath: url.path).resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]).ubiquitousItemDownloadingStatus
            return status == .notDownloaded || (try? FileManager.default.evictUbiquitousItem(at: url)) != nil
        })
}

/// What is left out, with the same meaning these patterns had for rsync: a name at any depth, a pattern
/// with «*», or a path from the root when it starts with «/».
struct BackupExclusions {
    private var names = Set<String>(), globs = [String](), paths = Set<String>()

    init(_ patterns: [String]) {
        for pattern in patterns where !pattern.isEmpty {
            if pattern.hasPrefix("/") { paths.insert(pattern.trimmingCharacters(in: CharacterSet(charactersIn: "/"))) }
            else if pattern.contains("*") { globs.append(pattern) }
            else { names.insert(pattern) }
        }
    }

    func leavesOut(name: String, path: String) -> Bool {
        names.contains(name) || paths.contains(path) || globs.contains { fnmatch($0, name, FNM_CASEFOLD) == 0 }
    }
}

/// What was already copied, so the next backup does not have to ask Google Drive about every file: listing a
/// large backup there takes many minutes. One line per fact, added as it happens, so a crash loses nothing.
final class BackupLedger {
    struct Entry: Equatable { var size: Int64, modified: Int64 }

    private(set) var entries: [String: Entry] = [:]
    /// Copied by Ordivo and still taking room on the Mac.
    private(set) var held: [String: Int64] = [:]
    private let url: URL
    private var handle: FileHandle?
    private var pending = ""
    /// After this long everything is compared again, in case something was deleted from the backup by hand.
    static let trust: TimeInterval = 30 * 86_400

    init(folder: URL, target: URL, now: Date = Date()) {
        let key = SHA256.hash(data: Data(target.standardizedFileURL.path.utf8)).prefix(6).map { String(format: "%02x", $0) }.joined()
        url = folder.appendingPathComponent("copiado-\(key).tsv")
        var started: Date?, lines = 0
        if let text = try? String(contentsOf: url, encoding: .utf8) {
            for line in text.split(separator: "\n") {
                let part = line.split(separator: "\t", maxSplits: 3, omittingEmptySubsequences: false)
                guard part.count == 4 else { continue }
                lines += 1
                let path = String(part[3])
                switch part[0] {
                case "#": started = Double(part[1]).map(Date.init(timeIntervalSince1970:))
                case "+": if let size = Int64(part[1]), let time = Int64(part[2]) { entries[path] = Entry(size: size, modified: time) }
                case "h": held[path] = Int64(part[1]) ?? 0
                case "r": held[path] = nil
                default: break
                }
            }
        }
        let expired = started.map { now.timeIntervalSince($0) > Self.trust || $0 > now } ?? true
        if expired { entries = [:] }
        if expired || lines > 2 * (entries.count + held.count) + 100 { rewrite(started: expired ? now : started!, target: target) }
        handle = try? FileHandle(forWritingTo: url)
        _ = try? handle?.seekToEnd()
    }

    deinit { flush(); try? handle?.close() }

    func forget() { entries = [:]; held = [:] }

    private func rewrite(started: Date, target: URL) {
        var text = "#\t\(started.timeIntervalSince1970)\t\t\(target.path)\n"
        for (path, entry) in entries { text += "+\t\(entry.size)\t\(entry.modified)\t\(path)\n" }
        for (path, size) in held { text += "h\t\(size)\t\t\(path)\n" }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data(text.utf8).write(to: url, options: .atomic)
    }

    private func add(_ line: String, path: String) {
        guard !path.contains("\n") else { return }
        pending += line + path + "\n"
        if pending.utf8.count > 32_768 { flush() }
    }

    func flush() {
        guard !pending.isEmpty else { return }
        try? handle?.write(contentsOf: Data(pending.utf8))
        pending = ""
    }

    func record(_ path: String, _ entry: Entry) { entries[path] = entry; add("+\t\(entry.size)\t\(entry.modified)\t", path: path) }
    func hold(_ path: String, size: Int64) { held[path] = size; add("h\t\(size)\t\t", path: path); flush() }
    func letGo(_ path: String) { held[path] = nil; add("r\t\t\t", path: path) }
}

/// One backup, to one folder.
final class CloudBackup {
    struct Target { let id: String, name: String, root: URL, excludes: [String] }

    struct Limits {
        /// The Mac always keeps this much free.
        var reserve: Int64 = 5_000_000_000
        /// An automatic backup does not start something bigger than this by itself: it asks.
        var asksAbove: Int64 = 2_000_000_000
        /// With nothing uploaded in this time, the backup stops and says so. A big file gets longer: the time
        /// it takes at `slowest` bytes per second.
        var patience: TimeInterval = 20 * 60
        var slowest: Double = 250_000
        var pause: TimeInterval = 5
        /// Giving back the room of a tiny file takes longer than it is worth.
        var worthReleasing: Int64 = 256_000
    }

    enum Stop: Equatable { case cancelled, needsApproval, sourceGone, macFull, cloudFull, notUploading }

    struct Progress: Equatable {
        enum Step: Equatable { case comparing, copying, makingRoom, uploading }
        var step = Step.comparing
        var files = 0, totalFiles = 0
        var bytes: Int64 = 0, totalBytes: Int64 = 0
    }

    struct Report: Equatable {
        var copied = 0, copiedBytes: Int64 = 0
        /// Known to be missing in the backup when it ended.
        var missing = 0, missingBytes: Int64 = 0
        /// Files that do not fit on this Mac on their way to the cloud.
        var tooBig = 0, largest: Int64 = 0
        var failed: [String] = []
        /// The backup has another version, more recent: it is not replaced.
        var newerInBackup = 0
        var stop: Stop?
        var isComplete: Bool { stop == nil && missing == 0 && failed.isEmpty }
    }

    private struct Item {
        let path: String
        let entry: BackupLedger.Entry
        let mode: mode_t
        let isLink: Bool
    }
    private enum CopyProblem: Error { case changed, different, cancelled, system(Int32) }

    private let target: Target, source: URL, place: BackupPlace, limits: Limits
    private let ledger: BackupLedger, staging: URL
    private let isCancelled: () -> Bool
    private let onProgress: (Progress) -> Void
    private let isCloud: Bool
    private var progress = Progress()
    private var unchecked = (files: 0, bytes: Int64(0))
    private var lastReport: TimeInterval = -1
    private var report = Report()

    /// `memory` holds the ledger; `workshop` is where a file is written before it enters the backup whole.
    init(target: Target, source: URL, memory: URL, workshop: URL, place: BackupPlace = .live, limits: Limits = Limits(),
         isCancelled: @escaping () -> Bool = { false }, onProgress: @escaping (Progress) -> Void = { _ in }) {
        self.target = target; self.source = source; self.place = place; self.limits = limits
        self.isCancelled = isCancelled; self.onProgress = onProgress
        isCloud = place.isCloud(target.root)
        let fm = FileManager.default
        let existed = fm.fileExists(atPath: target.root.path)
        try? fm.createDirectory(at: target.root, withIntermediateDirectories: true)
        ledger = BackupLedger(folder: memory, target: target.root)
        if !existed { ledger.forget() }
        // A file enters the backup in one step, so the cloud never sees half of it. That needs the same disk.
        try? fm.createDirectory(at: workshop, withIntermediateDirectories: true)
        staging = Self.disk(of: workshop) == Self.disk(of: target.root) ? workshop.appendingPathComponent("respaldo", isDirectory: true)
                                                                        : target.root.appendingPathComponent(".ordivo-temporal", isDirectory: true)
        try? fm.removeItem(at: staging)
        try? fm.createDirectory(at: staging, withIntermediateDirectories: true)
    }

    /// `first`: what was just organized, as paths inside the source. It is copied before anything else, even
    /// when the rest waits for the user.
    func run(first: Set<String> = [], automatic: Bool) -> Report {
        defer { ledger.flush(); try? FileManager.default.removeItem(at: staging) }
        tell(.comparing, always: true)
        let exclusions = BackupExclusions(target.excludes)
        // What an earlier backup left here says whether the cloud still takes files.
        if cloudRefuses() { report.stop = .cloudFull; return report }
        guard let items = list(exclusions) else { report.stop = .sourceGone; return report }

        let (urgent, rest) = split(items, first)
        if !urgent.isEmpty { copy(missing(among: urgent)) }
        guard report.stop == nil else { return report }

        let pending = missing(among: rest)
        guard report.stop == nil else { return report }
        let bytes = pending.reduce(0) { $0 + $1.entry.size }
        if automatic, bytes > limits.asksAbove {
            report.missing += pending.count; report.missingBytes += bytes; report.stop = .needsApproval
        } else {
            copy(pending)
        }
        if report.stop == nil || report.stop == .needsApproval { finishUploads() }
        return report
    }

    // MARK: Comparing

    private func list(_ exclusions: BackupExclusions) -> [Item]? {
        guard let root = strdup(source.path) else { return nil }
        defer { free(root) }
        var paths: [UnsafeMutablePointer<CChar>?] = [root, nil]
        guard FileManager.default.fileExists(atPath: source.path),
              let tree = fts_open(&paths, FTS_PHYSICAL | FTS_NOCHDIR, nil) else { return nil }
        defer { fts_close(tree) }
        var items = [Item]()
        while let node = fts_read(tree) {
            if items.count % 2_000 == 0, isCancelled() { report.stop = .cancelled; return items }
            guard node.pointee.fts_level > 0 else { continue }
            let kind = Int32(node.pointee.fts_info)
            guard kind != FTS_DP, kind != FTS_DEFAULT, kind != FTS_DC, kind != FTS_DOT else { continue }
            let full = String(cString: node.pointee.fts_path)
            let path = String(full.dropFirst(source.path.count).drop { $0 == "/" })
            let name = path.split(separator: "/").last.map(String.init) ?? path
            if exclusions.leavesOut(name: name, path: path) {
                if kind == FTS_D { fts_set(tree, node, FTS_SKIP) }
                continue
            }
            if kind == FTS_DNR || kind == FTS_ERR || kind == FTS_NS { report.failed.append(path); continue }
            guard kind != FTS_D, let info = node.pointee.fts_statp else { continue }
            let link = kind != FTS_F
            items.append(Item(path: path, entry: .init(size: link ? 0 : Int64(info.pointee.st_size), modified: Int64(info.pointee.st_mtimespec.tv_sec)),
                              mode: info.pointee.st_mode, isLink: link))
        }
        return FileManager.default.fileExists(atPath: source.path) ? items : nil
    }

    private func split(_ items: [Item], _ first: Set<String>) -> (urgent: [Item], rest: [Item]) {
        guard !first.isEmpty else { return ([], items) }
        var urgent = [Item](), rest = [Item]()
        for item in items {
            var path = Substring(item.path), chosen = false
            while true {
                if first.contains(String(path)) { chosen = true; break }
                guard let slash = path.lastIndex(of: "/") else { break }
                path = path[..<slash]
            }
            if chosen { urgent.append(item) } else { rest.append(item) }
        }
        return (urgent, rest)
    }

    private enum Finding { case missing, same, newer }

    /// Smallest first: as many files as possible are safe soon, and the huge ones do not hold up the rest.
    private func missing(among items: [Item]) -> [Item] {
        let unknown = items.filter { ledger.entries[$0.path] != $0.entry }
        guard !unknown.isEmpty else { return [] }
        // The first time, Google Drive takes a moment to list each folder: several are asked at once.
        let folders = Dictionary(grouping: unknown.indices) { (unknown[$0].path as NSString).deletingLastPathComponent }
        var findings = [Finding?](repeating: nil, count: unknown.count)
        let lock = NSLock(), root = target.root.path, isCancelled = isCancelled
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 16
        for (folder, indices) in folders {
            queue.addOperation {
                if isCancelled() { return }
                let exists = folder.isEmpty || access(root + "/" + folder, F_OK) == 0
                let found = indices.map { ($0, exists ? Self.look(for: unknown[$0], at: root + "/" + unknown[$0].path) : .missing) }
                lock.withLock { for (index, finding) in found { findings[index] = finding } }
            }
        }
        while queue.operationCount > 0 {
            tell(.comparing)
            Thread.sleep(forTimeInterval: 0.02)
        }
        queue.waitUntilAllOperationsAreFinished()

        var pending = [Item]()
        for (item, finding) in zip(unknown, findings) {
            switch finding {
            case .same: ledger.record(item.path, item.entry)
            case .newer: report.newerInBackup += 1
            case .missing: pending.append(item)
            case nil: report.stop = .cancelled
            }
        }
        return report.stop == nil ? pending.sorted { $0.entry.size < $1.entry.size } : []
    }

    private static func look(for item: Item, at path: String) -> Finding {
        var info = stat()
        guard lstat(path, &info) == 0 else { return .missing }
        let there = Int64(info.st_mtimespec.tv_sec), size = Int64(info.st_size)
        if item.isLink || (size == item.entry.size && there >= item.entry.modified - 2) { return .same }
        return info.st_mode & S_IFMT != S_IFREG || there > item.entry.modified + 2 ? .newer : .missing
    }

    private func url(_ item: Item) -> URL { URL(fileURLWithPath: target.root.path + "/" + item.path, isDirectory: false) }

    // MARK: Copying

    private func copy(_ items: [Item]) {
        progress.totalFiles += items.count
        progress.totalBytes += items.reduce(0) { $0 + $1.entry.size }
        for (index, item) in items.enumerated() {
            if isCancelled() { report.stop = .cancelled }
            if report.stop == nil, !makeRoom(for: item.entry.size) {
                if report.stop == nil {
                    report.tooBig += 1; report.largest = max(report.largest, item.entry.size)
                    report.missing += 1; report.missingBytes += item.entry.size
                    continue
                }
            }
            guard report.stop == nil else {
                report.missing += items.count - index
                report.missingBytes += items[index...].reduce(0) { $0 + $1.entry.size }
                return
            }
            tell(.copying)
            do {
                try copy(item)
                ledger.record(item.path, item.entry)
                if !item.isLink, isCloud { ledger.hold(item.path, size: item.entry.size) }
                report.copied += 1; report.copiedBytes += item.entry.size
            } catch CopyProblem.cancelled {
                report.stop = .cancelled
                report.missing += items.count - index
                report.missingBytes += items[index...].reduce(0) { $0 + $1.entry.size }
                return
            } catch {
                report.missing += 1; report.missingBytes += item.entry.size
                if !FileManager.default.fileExists(atPath: source.path) {
                    report.stop = .sourceGone
                    report.missing += items.count - index - 1
                    report.missingBytes += items[(index + 1)...].reduce(0) { $0 + $1.entry.size }
                    return
                }
                report.failed.append(item.path)
            }
            progress.files += 1; progress.bytes += item.entry.size
            unchecked.files += 1; unchecked.bytes += item.entry.size
            if unchecked.files >= 25 || unchecked.bytes > 50_000_000 {
                unchecked = (0, 0)
                if cloudRefuses() { report.stop = .cloudFull }
            }
        }
    }

    /// With no room in the cloud, every copy would stay on the Mac for good. A few files are enough to know.
    private func cloudRefuses() -> Bool {
        ledger.held.keys.prefix(12).contains { place.upload(target.root.appendingPathComponent($0)) == .failed(full: true) }
    }

    /// Written aside, read again and compared, and only then placed in the backup.
    private func copy(_ item: Item) throws {
        let origin = source.appendingPathComponent(item.path), destination = url(item)
        let fm = FileManager.default
        try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        if item.isLink {
            // Some clouds refuse links. They hold no data, so that is not a failure.
            try? fm.createSymbolicLink(atPath: destination.path, withDestinationPath: fm.destinationOfSymbolicLink(atPath: origin.path))
            return
        }
        let temporary = staging.appendingPathComponent(UUID().uuidString)
        defer { unlink(temporary.path) }
        let input = open(origin.path, O_RDONLY)
        guard input >= 0 else { throw CopyProblem.system(errno) }
        defer { close(input) }
        let output = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard output >= 0 else { throw CopyProblem.system(errno) }
        defer { close(output) }

        var hasher = SHA256()
        var buffer = [UInt8](repeating: 0, count: 4 << 20)
        while true {
            if isCancelled() { throw CopyProblem.cancelled }
            let count = read(input, &buffer, buffer.count)
            guard count >= 0 else { throw CopyProblem.system(errno) }
            if count == 0 { break }
            buffer.withUnsafeBytes { hasher.update(bufferPointer: UnsafeRawBufferPointer(rebasing: $0[..<count])) }
            var sent = 0
            while sent < count {
                let wrote = buffer.withUnsafeBytes { write(output, $0.baseAddress! + sent, count - sent) }
                guard wrote > 0 else { throw CopyProblem.system(errno) }
                sent += wrote
            }
            tell(.copying)
        }
        var info = stat()
        guard fstat(input, &info) == 0, Int64(info.st_size) == item.entry.size, Int64(info.st_mtimespec.tv_sec) == item.entry.modified else { throw CopyProblem.changed }
        // The names of the people in a photo are Finder tags.
        let tags = "com.apple.metadata:_kMDItemUserTags"
        let length = fgetxattr(input, tags, nil, 0, 0, 0)
        if length > 0 {
            var value = [UInt8](repeating: 0, count: length)
            if fgetxattr(input, tags, &value, length, 0, 0) == length { fsetxattr(output, tags, value, length, 0, 0) }
        }
        var times = [info.st_atimespec, info.st_mtimespec]
        guard fchmod(output, (item.mode & 0o777) | 0o200) == 0, futimens(output, &times) == 0, fsync(output) == 0 else { throw CopyProblem.system(errno) }
        let expected = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        guard FileOrganizerService.shared.sha256Hex(of: temporary) == expected else { throw CopyProblem.different }
        guard rename(temporary.path, destination.path) == 0 else { throw CopyProblem.system(errno) }
    }

    // MARK: Room on the Mac

    /// false: it does not fit. With `report.stop` set, the backup cannot go on.
    private func makeRoom(for bytes: Int64) -> Bool {
        var lastFree = Int64.min, since = place.now()
        while true {
            let free = place.freeSpace(target.root)
            if free - bytes >= limits.reserve { return true }
            let best = free + ledger.held.values.reduce(0, +)
            if best - bytes < limits.reserve {
                // Not even with everything uploaded: this file is too big, or the Mac was already full.
                if best < limits.reserve { report.stop = .macFull }
                return false
            }
            let before = ledger.held.count
            releaseUploaded(atLeast: limits.reserve + bytes - free + 1_000_000_000, smallToo: true)
            if report.stop != nil { return false }
            if isCancelled() { report.stop = .cancelled; return false }
            if ledger.held.count < before || free > lastFree { lastFree = max(free, lastFree); since = place.now() }
            else if place.now() - since > patience { report.stop = .notUploading; return false }
            if ledger.held.count == before { tell(.makingRoom, always: true); place.sleep(limits.pause) }
        }
    }

    private var patience: TimeInterval { max(limits.patience, Double(ledger.held.values.min() ?? 0) / limits.slowest) }

    private func releaseUploaded(atLeast wanted: Int64, smallToo: Bool) {
        var freed: Int64 = 0
        for (path, size) in ledger.held.sorted(by: { $0.value > $1.value }) {
            if isCancelled() || freed >= wanted { return }
            let file = target.root.appendingPathComponent(path)
            switch place.upload(file) {
            case .uploaded:
                if size >= limits.worthReleasing || smallToo {
                    guard place.release(file) else { continue }
                    freed += size
                }
                ledger.letGo(path)
            case .gone: ledger.letGo(path) // Deleted or moved by hand.
            case .failed(let full): if full { report.stop = .cloudFull; return }
            case .waiting: break
            }
        }
    }

    /// The backup is not finished until everything is in the cloud.
    private func finishUploads() {
        let pendingApproval = report.stop
        report.stop = nil
        var since = place.now()
        while !ledger.held.isEmpty {
            let before = ledger.held.count
            releaseUploaded(atLeast: .max, smallToo: false)
            if report.stop != nil { return }
            if isCancelled() { report.stop = .cancelled; return }
            if ledger.held.count < before { since = place.now() }
            else if place.now() - since > patience { report.stop = .notUploading; return }
            if ledger.held.isEmpty { break }
            tell(.uploading, always: true)
            place.sleep(limits.pause)
        }
        report.stop = pendingApproval
    }

    private func tell(_ step: Progress.Step, always: Bool = false) {
        let now = place.now()
        guard always || step != progress.step || now - lastReport > 0.5 else { return }
        lastReport = now
        progress.step = step
        onProgress(progress)
    }

    private static func disk(of url: URL) -> dev_t? {
        var info = stat()
        return stat(url.path, &info) == 0 ? info.st_dev : nil
    }
}

// MARK: - Text

extension CloudBackup.Progress {
    var text: String {
        switch step {
        case .comparing: "Buscando qué falta por copiar…"
        case .copying: "Copiando \(min(files + 1, totalFiles).formatted()) de \(totalFiles.formatted()) · \(bytes.asFileSize) de \(totalBytes.asFileSize)"
        case .makingRoom: "\(files.formatted()) de \(totalFiles.formatted()) copiados. Espero a que suban para no llenar el Mac"
        case .uploading: "Todo copiado. Falta que termine de subir"
        }
    }
    var fraction: Double? { step == .comparing || totalBytes == 0 ? nil : Double(bytes) / Double(totalBytes) }
}

extension CloudBackup.Report {
    func text(_ place: String) -> String {
        let left = missing == 1 ? "Falta 1 archivo (\(missingBytes.asFileSize))" : "Faltan \(missing.formatted()) archivos (\(missingBytes.asFileSize))"
        var parts = [String]()
        switch stop {
        case nil: parts.append(copied == 0 ? "Al día" : copied == 1 ? "1 archivo copiado (\(copiedBytes.asFileSize))" : "\(copied.formatted()) archivos copiados (\(copiedBytes.asFileSize))")
        case .cancelled: parts.append(missing > 0 ? "Detenido. \(left)" : "Detenido")
        case .needsApproval: parts.append(left)
        case .sourceGone: parts.append("El disco de tus archivos se desconectó")
        case .macFull: parts.append("Paré para no llenar el Mac. \(left)")
        case .cloudFull: parts.append("Está lleno y no recibe más archivos")
        case .notUploading: parts.append("La subida no avanza. Revisa internet y que \(place) esté funcionando")
        }
        if tooBig > 0 { parts.append("\(tooBig == 1 ? "1 archivo no cabe" : "\(tooBig.formatted()) archivos no caben") en el Mac de camino a la nube (hasta \(largest.asFileSize))") }
        if !failed.isEmpty { parts.append(failed.count == 1 ? "No se pudo copiar «\(URL(fileURLWithPath: failed[0]).lastPathComponent)»" : "\(failed.count.formatted()) no se pudieron copiar") }
        if newerInBackup > 0 { parts.append(newerInBackup == 1 ? "1 tiene una versión más nueva en \(place) y no se cambió" : "\(newerInBackup.formatted()) tienen una versión más nueva en \(place) y no se cambiaron") }
        return parts.joined(separator: ". ")
    }
}

// MARK: - App

/// Something about the backup that the user should know or decide.
struct CloudNotice: Equatable, Identifiable {
    let id = UUID()
    let text: String
    let canStart: Bool
}

/// Read by the backup from its own thread.
final class StopSwitch: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isOn: Bool {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }
}

struct CloudBackupResult {
    struct Channel { let id: String, name: String, ok: Bool, text: String, report: CloudBackup.Report? }
    var channels: [Channel] = []
    var problem: String?
    var success: Bool { problem == nil && channels.allSatisfy(\.ok) }
    var summary: String { problem ?? channels.map { "\($0.name): \($0.text)" }.joined(separator: ". ") }
}

extension AppState {
    /// After organizing: what just moved is copied right away. Anything big that was already missing is asked first.
    func backUpAfterOrganizing(_ records: [MoveRecord]) {
        guard settings.autoSyncCloudAfterOrganize, settings.activeCloudDestinationCount > 0 else { return }
        let root = settings.destinationRootPath + "/"
        cloudFresh.formUnion(records.filter { !$0.undone && !$0.wasStaged && $0.destinationPath.hasPrefix(root) }.map { String($0.destinationPath.dropFirst(root.count)) })
        Task { await runCloudBackupNow(automatic: true) }
    }

    func runCloudBackupNow(automatic: Bool = false) async {
        guard !isSyncingCloud else {
            // A long backup makes way for what was just organized, and then goes on where it was.
            if automatic { cloudHasNews.isOn = true }
            return
        }
        isSyncingCloud = true
        cloudStop.isOn = false
        cloudHasNews.isOn = false
        cloudNotice = nil
        cloudStatusMessage = ""
        cloudLogLines = []
        cloudChannelStatus = [:]
        cloudProgress = nil
        let fresh = cloudFresh, stop = cloudStop, news = cloudHasNews
        cloudFresh = []
        let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Respaldo de Ordivo")
        let result = await organizer.runMultiCloudBackup(
            settings: settings, automatic: automatic, first: fresh, isCancelled: { stop.isOn || news.isOn },
            onProgress: { channel, progress in
                Task { @MainActor in
                    guard self.isSyncingCloud else { return }
                    self.cloudProgress = progress
                    self.cloudChannelStatus[channel] = progress.text
                }
            },
            onLog: { line in
                Task { @MainActor in
                    self.cloudLogLines.append(line)
                    if self.cloudLogLines.count > 160 { self.cloudLogLines.removeFirst(self.cloudLogLines.count - 160) }
                }
            })
        ProcessInfo.processInfo.endActivity(activity)
        isSyncingCloud = false
        cloudProgress = nil
        for channel in result.channels { cloudChannelStatus[channel.id] = (channel.ok ? "✓ " : "") + channel.text }
        cloudStatusMessage = result.problem ?? ""
        // Nothing that was organized is forgotten because this one was stopped halfway.
        let interrupted = result.channels.contains { $0.report?.stop == .cancelled } || result.channels.count < settings.activeCloudDestinationCount
        if interrupted || result.problem != nil { cloudFresh.formUnion(fresh) }
        if news.isOn, !stop.isOn { return await runCloudBackupNow(automatic: automatic || !interrupted) }
        cloudNotice = notice(about: result, automatic: automatic)
    }

    func stopCloudBackup() {
        cloudStop.isOn = true
        cloudStatusMessage = "Deteniendo…"
    }

    private func notice(about result: CloudBackupResult, automatic: Bool) -> CloudNotice? {
        if let problem = result.problem { return automatic ? nil : CloudNotice(text: problem, canStart: false) }
        let waiting = result.channels.filter { $0.report?.stop == .needsApproval }
        if !waiting.isEmpty {
            // Asked once; again only when there is clearly more.
            let bytes = waiting.reduce(Int64(0)) { $0 + ($1.report?.missingBytes ?? 0) }
            guard bytes > cloudAskedBytes + 1_000_000_000 else { return nil }
            cloudAskedBytes = bytes
            return CloudNotice(text: "Hay archivos sin copia en la nube. " + waiting.map { "\($0.name): \($0.text)" }.joined(separator: ". "), canStart: true)
        }
        let bad = result.channels.filter { !$0.ok && $0.report?.stop != .cancelled }
        // By itself it says each problem once, not every time something is organized.
        let problem = bad.map { "\($0.id) \(String(describing: $0.report?.stop))" }.joined()
        defer { cloudLastProblem = problem }
        if automatic, !bad.isEmpty, problem == cloudLastProblem { return nil }
        if !bad.isEmpty { return CloudNotice(text: "Respaldo sin terminar. " + bad.map { "\($0.name): \($0.text)" }.joined(separator: ". "), canStart: false) }
        return automatic || result.channels.contains { $0.report?.stop == .cancelled } ? nil : CloudNotice(text: "Respaldo terminado. " + result.summary, canStart: false)
    }
}
