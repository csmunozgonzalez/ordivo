import Darwin
import Foundation

// The backup never fills the Mac. The cloud is simulated: a folder on a «Mac» with 20 MB, where every file
// takes room until it is uploaded and released, as in Google Drive or iCloud.
@main
struct CloudBackupWorkflow {
    static let fm = FileManager.default
    static let MB = 1_000_000

    /// A cloud folder on a small disk. Time only moves when the backup waits.
    final class FakeCloud {
        let root: URL
        var capacity = 20 * MB
        var clock: TimeInterval = 0
        var uploadsPerPause = 2
        var isStuck = false, isFull = false
        var uploaded = Set<String>(), released = Set<String>()
        var lowest = Int.max
        init(_ root: URL) { self.root = root }

        func key(_ url: URL) -> String { url.resolvingSymlinksInPath().path }
        var files: [URL] {
            (fm.enumerator(at: root, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []).filter { !$0.hasDirectoryPath }
        }
        func free() -> Int64 {
            var used = 0
            for file in files where !released.contains(key(file)) { used += (try? fm.attributesOfItem(atPath: file.path)[.size] as? Int) ?? 0 }
            lowest = min(lowest, capacity - used)
            return Int64(capacity - used)
        }
        var place: BackupPlace {
            BackupPlace(
                isCloud: { _ in true }, freeSpace: { _ in self.free() },
                upload: { url in
                    if !fm.fileExists(atPath: url.path) { return .gone }
                    if self.isFull { return .failed(full: true) }
                    return self.uploaded.contains(self.key(url)) ? .uploaded : .waiting
                },
                release: { url in
                    precondition(self.uploaded.contains(self.key(url)), "Se liberó algo que no estaba en la nube: \(url.lastPathComponent)")
                    return self.released.insert(self.key(url)).inserted
                },
                now: { self.clock },
                sleep: { seconds in
                    self.clock += seconds
                    guard !self.isStuck else { return }
                    for file in self.files.map(self.key).filter({ !self.uploaded.contains($0) }).sorted().prefix(self.uploadsPerPause) { self.uploaded.insert(file) }
                })
        }
    }

    static func tree(_ url: URL) -> [String: Data] {
        var all = [String: Data]()
        let base = url.resolvingSymlinksInPath().path + "/"
        for file in (fm.enumerator(at: url, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []) where !file.hasDirectoryPath {
            all[String(file.resolvingSymlinksInPath().path.dropFirst(base.count))] = try? Data(contentsOf: file)
        }
        return all
    }

    static func main() async throws {
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        var limits = CloudBackup.Limits()
        limits.reserve = Int64(5 * MB); limits.asksAbove = Int64(10 * MB); limits.worthReleasing = 100_000

        func write(_ base: URL, _ path: String, _ size: Int, seed: UInt8 = 1, date: TimeInterval = 1_700_000_000) throws {
            let url = base.appendingPathComponent(path)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data((0..<size).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ Int(seed)) }).write(to: url)
            try fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: date)], ofItemAtPath: url.path)
        }
        /// One scenario: its own disk, cloud and memory.
        struct Scene {
            let source: URL, cloud: FakeCloud, memory: URL, limits: CloudBackup.Limits
            func run(excludes: [String] = [], first: Set<String> = [], automatic: Bool = false, cancelled: @escaping () -> Bool = { false },
                     progress: @escaping (CloudBackup.Progress) -> Void = { _ in }) -> CloudBackup.Report {
                CloudBackup(target: .init(id: "x", name: "Nube", root: cloud.root, excludes: excludes), source: source, memory: memory,
                            workshop: memory.appendingPathComponent("taller"), place: cloud.place, limits: limits, isCancelled: cancelled, onProgress: progress)
                    .run(first: first, automatic: automatic)
            }
        }
        func scene(_ name: String) throws -> Scene {
            let base = root.appendingPathComponent(name)
            for part in ["disco", "nube", "memoria"] { try fm.createDirectory(at: base.appendingPathComponent(part), withIntermediateDirectories: true) }
            return Scene(source: base.appendingPathComponent("disco"), cloud: FakeCloud(base.appendingPathComponent("nube")), memory: base.appendingPathComponent("memoria"), limits: limits)
        }

        // 1. 60 MB go through a Mac with 20 MB, and 5 MB always stay free.
        let a = try scene("tandas")
        for i in 0..<30 { try write(a.source, "Fotos/Año \(i % 3)/foto \(i).jpg", 2 * MB, seed: UInt8(i)) }
        for i in 0..<20 { try write(a.source, "Notas/nota \(i).txt", 40 + i) }
        try write(a.source, "Proyecto/node_modules/x.js", 10)
        try write(a.source, "Proyecto/build/salida.bin", 10)
        try write(a.source, "Pesado/Repo/codigo.swift", 10)
        try write(a.source, "Video.MP4", 10)
        try write(a.source, "Proyecto/leer.sh", 12)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: a.source.appendingPathComponent("Proyecto/leer.sh").path)
        try fm.createSymbolicLink(atPath: a.source.appendingPathComponent("Proyecto/enlace").path, withDestinationPath: "leer.sh")
        let tag = [UInt8]("etiqueta de Mami".utf8)
        setxattr(a.source.appendingPathComponent("Fotos/Año 0/foto 0.jpg").path, "com.apple.metadata:_kMDItemUserTags", tag, tag.count, 0, 0)
        let original = tree(a.source)
        let excludes = ["node_modules", "build", "/Pesado/Repo/**", "/Pesado/Repo", "*.mp4"]
        var steps = Set<String>()
        var report = a.run(excludes: excludes) { steps.insert("\($0.step)") }
        precondition(report.isComplete && report.copied == 52, "\(report)")
        precondition(a.cloud.lowest >= 5 * MB, "El Mac bajó a \(a.cloud.lowest)")
        precondition(steps == ["comparing", "copying", "makingRoom", "uploading"], "\(steps)")
        var copies = tree(a.cloud.root)
        let left = ["Proyecto/node_modules/x.js", "Proyecto/build/salida.bin", "Pesado/Repo/codigo.swift", "Video.MP4"]
        precondition(Set(copies.keys) == Set(original.keys).subtracting(left), "\(Set(original.keys).symmetricDifference(copies.keys))")
        precondition(copies.allSatisfy { original[$0.key] == $0.value }, "Una copia no es igual")
        precondition(tree(a.source) == original, "El respaldo tocó los originales")
        let photo = a.cloud.root.appendingPathComponent("Fotos/Año 0/foto 0.jpg")
        precondition((try? fm.attributesOfItem(atPath: photo.path))?[.modificationDate] as? Date == Date(timeIntervalSince1970: 1_700_000_000))
        precondition(getxattr(photo.path, "com.apple.metadata:_kMDItemUserTags", nil, 0, 0, 0) == tag.count, "Se perdió la etiqueta")
        precondition(fm.isExecutableFile(atPath: a.cloud.root.appendingPathComponent("Proyecto/leer.sh").path))
        precondition(try! fm.destinationOfSymbolicLink(atPath: a.cloud.root.appendingPathComponent("Proyecto/enlace").path) == "leer.sh")
        precondition(a.cloud.released.count == 30, "Se liberaron \(a.cloud.released.count)")

        // 2. The second time there is nothing to do, and what was deleted in the backup by hand is not noticed at once…
        try fm.removeItem(at: photo)
        report = a.run(excludes: excludes)
        precondition(report.isComplete && report.copied == 0, "\(report)")
        // …but it is after a month, or at once if the whole folder is gone.
        precondition(!BackupLedger(folder: a.memory, target: a.cloud.root).entries.isEmpty)
        precondition(BackupLedger(folder: a.memory, target: a.cloud.root, now: Date().addingTimeInterval(31 * 86_400)).entries.isEmpty)
        report = a.run(excludes: excludes)
        precondition(report.copied == 1 && fm.fileExists(atPath: photo.path), "\(report)")

        // 3. A changed file replaces its copy; a copy that is newer stays; an identical one is not copied again.
        try write(a.source, "Notas/nota 1.txt", 90, seed: 7, date: 1_700_000_900)
        try write(a.source, "Notas/nota 2.txt", 91, seed: 7, date: 1_700_000_900)
        try write(a.cloud.root, "Notas/nota 2.txt", 33, seed: 9, date: 1_700_009_000)
        try write(a.source, "Notas/igual.txt", 50, seed: 3); try write(a.cloud.root, "Notas/igual.txt", 50, seed: 3)
        report = a.run(excludes: excludes)
        copies = tree(a.cloud.root)
        precondition(report.copied == 1 && report.newerInBackup == 1 && report.missing == 0, "\(report)")
        precondition(copies["Notas/nota 1.txt"]?.count == 90 && copies["Notas/nota 2.txt"]?.count == 33)

        // 4. A file that does not fit on the Mac is left for later, and the rest goes on.
        let big = try scene("grande")
        try write(big.source, "pequeño.txt", 100); try write(big.source, "mediano.mov", 9 * MB); try write(big.source, "enorme.mov", 16 * MB)
        big.cloud.capacity = 20 * MB
        report = big.run()
        precondition(report.copied == 2 && report.tooBig == 1 && report.missing == 1 && report.stop == nil && !report.isComplete, "\(report)")
        precondition(report.largest == Int64(16 * MB) && report.text("Nube").contains("no cabe"), report.text("Nube"))
        precondition(big.cloud.lowest >= 5 * MB)

        // 5. Without internet it waits, stops by itself and does not fill the Mac. Later it goes on where it was.
        let offline = try scene("sin internet")
        for i in 0..<20 { try write(offline.source, "v\(i).mov", 2 * MB, seed: UInt8(i)) }
        offline.cloud.isStuck = true
        report = offline.run()
        precondition(report.stop == .notUploading && report.copied == 7 && report.missing == 13, "\(report)")
        precondition(offline.cloud.lowest >= 5 * MB && offline.cloud.clock < 60 * 60, "\(offline.cloud.clock)")
        offline.cloud.isStuck = false
        report = offline.run()
        precondition(report.isComplete && report.copied == 13 && tree(offline.cloud.root) == tree(offline.source), "\(report)")
        precondition(offline.cloud.released.count == 20, "Lo copiado antes también se libera")

        // 6. The cloud has no more room.
        let full = try scene("nube llena")
        for i in 0..<20 { try write(full.source, "v\(i).mov", 2 * MB, seed: UInt8(i)) }
        full.cloud.isFull = true
        report = full.run()
        precondition(report.stop == .cloudFull && report.missing > 0 && full.cloud.lowest >= 5 * MB, "\(report)")
        // The next one knows it from the start and puts nothing else on the Mac.
        let stuck = tree(full.cloud.root).count
        try write(full.source, "nuevo.txt", 10)
        report = full.run(first: ["nuevo.txt"], automatic: true)
        precondition(report.stop == .cloudFull && report.copied == 0 && tree(full.cloud.root).count == stuck, "\(report)")
        full.cloud.isFull = false
        precondition(full.run().isComplete && tree(full.cloud.root) == tree(full.source))
        let small = try scene("nube llena, muchos pequeños")
        for i in 0..<200 { try write(small.source, "n\(i).txt", 1_000) }
        small.cloud.isFull = true
        report = small.run()
        precondition(report.stop == .cloudFull && report.copied <= 25 && report.copied + report.missing == 200, "\(report)")

        // 7. The Mac is already full: nothing is copied.
        let packed = try scene("mac lleno")
        try write(packed.source, "a.txt", 1_000)
        packed.cloud.capacity = 4 * MB
        report = packed.run()
        precondition(report.stop == .macFull && report.copied == 0 && tree(packed.cloud.root).isEmpty, "\(report)")

        // 8. By itself it copies what was just organized, and asks before something big.
        let auto = try scene("automático")
        for i in 0..<8 { try write(auto.source, "Videos/v\(i).mov", 2 * MB, seed: UInt8(i)) }
        try write(auto.source, "Facturas/nueva.pdf", 500); try write(auto.source, "Curso nuevo/clase/1.pdf", 500)
        report = auto.run(first: ["Facturas/nueva.pdf", "Curso nuevo"], automatic: true)
        precondition(report.stop == .needsApproval && report.copied == 2 && report.missing == 8 && report.missingBytes == Int64(16 * MB), "\(report)")
        precondition(Set(tree(auto.cloud.root).keys) == ["Facturas/nueva.pdf", "Curso nuevo/clase/1.pdf"])
        precondition(auto.run().isComplete && tree(auto.cloud.root) == tree(auto.source))

        // 9. «Detener» halfway leaves whole files only, and the next one finishes.
        let stopped = try scene("detenido")
        for i in 0..<10 { try write(stopped.source, "v\(i).mov", MB, seed: UInt8(i)) }
        var asked = 0
        report = stopped.run(cancelled: { asked += 1; return asked > 25 })
        precondition(report.stop == .cancelled && report.missing > 0 && report.copied + report.missing == 10, "\(report)")
        let source = tree(stopped.source)
        precondition(tree(stopped.cloud.root).allSatisfy { source[$0.key] == $0.value }, "Quedó un archivo a medias")
        precondition(stopped.run().isComplete && tree(stopped.cloud.root) == source)

        // 10. The disk with the files is not there: the backup stays as it is.
        let gone = try scene("sin disco")
        try write(gone.cloud.root, "a.txt", 10)
        try fm.removeItem(at: gone.source)
        precondition(gone.run().stop == .sourceGone && tree(gone.cloud.root).count == 1)

        try await app(root.appendingPathComponent("app"), write: { try write($0, $1, $2) })
        print("CloudBackupWorkflow OK")
    }

    /// From the app: an ordinary folder as destination, so nothing has to be uploaded.
    @MainActor static func app(_ base: URL, write: (URL, String, Int) throws -> Void) async throws {
        let organized = base.appendingPathComponent("Organizado"), copy = base.appendingPathComponent("Copia")
        try fm.createDirectory(at: organized, withIntermediateDirectories: true)
        let state = AppState()
        state.settings.destinationRootPath = organized.path
        state.settings.googleDriveSyncEnabled = true; state.settings.googleDriveFolderPath = copy.path
        state.settings.iCloudSyncEnabled = false; state.settings.gcsSyncEnabled = false
        state.settings.autoSyncCloudAfterOrganize = true
        FileOrganizerService.shared.backupLimits.reserve = 0

        // 2,5 GB that take no room on the disk.
        try write(organized, "Videos/enorme.mov", 1)
        truncate(organized.appendingPathComponent("Videos/enorme.mov").path, 2_500_000_000)
        try write(organized, "Facturas/a.pdf", 300)
        func record(_ path: String) -> MoveRecord {
            MoveRecord(filename: "a.pdf", sourcePath: "/x/a.pdf", destinationPath: organized.appendingPathComponent(path).path, category: "Facturas", wasAutoMoved: false, wasStaged: false)
        }
        func settle() async throws {
            for _ in 0..<400 { try await Task.sleep(for: .milliseconds(25)); if !state.isSyncingCloud { return } }
            preconditionFailure("El respaldo no terminó")
        }
        state.backUpAfterOrganizing([record("Facturas/a.pdf")])
        try await settle()
        precondition(fm.fileExists(atPath: copy.appendingPathComponent("Facturas/a.pdf").path) && !fm.fileExists(atPath: copy.appendingPathComponent("Videos/enorme.mov").path))
        let noticeText = state.cloudNotice?.text ?? ""
        precondition(state.cloudNotice?.canStart == true && (noticeText.contains("Falta 1 archivo (2,5") || noticeText.contains("Falta 1 archivo (2.5")), noticeText.isEmpty ? "sin aviso" : noticeText)

        // It asks once; what is organized later is copied all the same.
        state.cloudNotice = nil
        try write(organized, "Facturas/b.pdf", 300)
        state.backUpAfterOrganizing([record("Facturas/b.pdf")])
        try await settle()
        precondition(fm.fileExists(atPath: copy.appendingPathComponent("Facturas/b.pdf").path) && state.cloudNotice == nil, state.cloudNotice?.text ?? "")

        // Started by hand, it says how it ended.
        try fm.removeItem(at: organized.appendingPathComponent("Videos"))
        try write(organized, "Facturas/c.pdf", 300)
        await state.runCloudBackupNow()
        precondition(state.cloudNotice?.text.contains("1 archivo copiado") == true && state.cloudChannelStatus["gdrive"]?.hasPrefix("✓") == true, "\(state.cloudNotice?.text ?? "") \(state.cloudChannelStatus)")

        // Something organized during a long backup goes first, and the long one still finishes.
        for i in 0..<400 { try write(organized, "Archivo/\(i % 40)/n\(i).bin", 200_000) }
        let long = Task { await state.runCloudBackupNow() }
        while !state.isSyncingCloud { await Task.yield() }
        try write(organized, "Zeta/urgente.pdf", 300)
        state.backUpAfterOrganizing([record("Zeta/urgente.pdf")])
        let urgent = copy.appendingPathComponent("Zeta/urgente.pdf")
        for _ in 0..<2_000 where !fm.fileExists(atPath: urgent.path) { try await Task.sleep(for: .milliseconds(5)) }
        precondition(fm.fileExists(atPath: urgent.path))
        _ = await long.value
        try await settle()
        precondition(tree(copy).count == tree(organized).count && state.cloudFresh.isEmpty, "\(tree(copy).count) de \(tree(organized).count)")

        // Switched off, nothing is copied.
        state.settings.autoSyncCloudAfterOrganize = false
        try write(organized, "Facturas/d.pdf", 300)
        state.backUpAfterOrganizing([record("Facturas/d.pdf")])
        try await settle()
        precondition(!fm.fileExists(atPath: copy.appendingPathComponent("Facturas/d.pdf").path))
    }
}
