import Foundation

// Writes into a temporary folder only. Takes about 20 s.
@main
struct DownloadsWatcherWorkflow {
    @MainActor
    static func main() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        var emitted: [String: Date] = [:]
        let watcher = DownloadsWatcher(watchPath: root.path)
        watcher.onNewStableFile = { emitted[$0.lastPathComponent] = Date() }
        watcher.start()
        try await Task.sleep(nanoseconds: 300_000_000)

        func append(_ handle: FileHandle) { handle.write(Data(repeating: 7, count: 4096)) }
        func wait(_ seconds: Double) async throws { try await Task.sleep(nanoseconds: UInt64(seconds * 1e9)) }

        // A writer that pauses for more than one check (1.5 s) but less than 3 s
        // must not be treated as finished.
        let slow = root.appendingPathComponent("lenta.zip")
        fm.createFile(atPath: slow.path, contents: Data(repeating: 1, count: 4096))
        let handle = try FileHandle(forWritingTo: slow)
        try handle.seekToEnd()
        try await wait(1.6); append(handle)
        try await wait(2.8)
        precondition(emitted["lenta.zip"] == nil, "Se emitió durante una pausa de escritura")
        append(handle)
        let lastWrite = Date()
        try handle.close()

        // A finished file is emitted once it has been quiet for 3 s.
        let ready = root.appendingPathComponent("lista.dmg")
        try Data(repeating: 2, count: 8192).write(to: ready)

        let deadline = Date().addingTimeInterval(12)
        while (emitted["lenta.zip"] == nil || emitted["lista.dmg"] == nil) && Date() < deadline {
            try await wait(0.2)
        }
        guard let slowAt = emitted["lenta.zip"], emitted["lista.dmg"] != nil else {
            fatalError("No se emitieron los archivos terminados: \(emitted.keys.sorted())")
        }
        precondition(slowAt.timeIntervalSince(lastWrite) >= 3, "Se emitió antes de 3 s sin escritura")
        print("OK · pausa de escritura, espera de 3 s y archivo terminado")

        // Changing folder leaves exactly one open descriptor, for the new folder.
        func descriptors(for dir: URL) -> Int {
            guard let real = realpath(dir.path, nil) else { return 0 }
            let target = String(cString: real)
            free(real)
            var path = [CChar](repeating: 0, count: Int(MAXPATHLEN))
            return (0..<getdtablesize()).filter { fcntl($0, F_GETPATH, &path) != -1 && String(cString: path) == target }.count
        }
        let other = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: other, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: other) }
        precondition(descriptors(for: root) == 1)
        watcher.updateWatchPath(other.path, ignoredNames: [])
        try await wait(0.5)
        precondition(descriptors(for: other) == 1 && descriptors(for: root) == 0, "Descriptor cerrado o perdido al cambiar de carpeta")
        try Data(repeating: 3, count: 4096).write(to: other.appendingPathComponent("nueva.pdf"))
        let second = Date().addingTimeInterval(10)
        while emitted["nueva.pdf"] == nil && Date() < second { try await wait(0.2) }
        precondition(emitted["nueva.pdf"] != nil, "No se vigiló la carpeta nueva")
        watcher.stop()
        try await wait(0.3)
        precondition(descriptors(for: other) == 0, "Quedó un descriptor abierto al detener")
        print("OK · cambio de carpeta con un solo descriptor y sin fugas")
    }
}
