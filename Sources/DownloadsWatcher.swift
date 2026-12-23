import Foundation

final class DownloadsWatcher {
    private var watchPath: String
    private var ignoredNames: Set<String>
    private var fileDescriptor: Int32 = -1
    private var source: DispatchSourceFileSystemObject?
    private var knownEntries: Set<String> = []
    private var pendingStability: [String: (size: Int64, stableTicks: Int)] = [:]
    private var stabilityTimer: DispatchSourceTimer?
    private var isPaused: Bool = false
    private let queue = DispatchQueue(label: "com.cristianmunoz.ordivo.watcher", qos: .utility)

    // A new entry is ready only after two full checks (3 s) with the same size
    // and no writes during the last 3 s. Some apps write the final name directly.
    private let requiredStableTicks = 2
    private let minimumQuietSeconds: TimeInterval = 3

    var onNewStableFile: ((URL) -> Void)?

    private let tempExtensions: Set<String> = [
        "crdownload", "download", "part", "tmp", "opdownload", "aria2", "filepart"
    ]

    init(watchPath: String, ignoredNames: Set<String> = ["Ordivo", "Organizado", "Organized"]) {
        self.watchPath = watchPath
        self.ignoredNames = ignoredNames
    }

    func updateWatchPath(_ newPath: String, ignoredNames: Set<String>) {
        stop()
        // Changed on the watcher queue, between stop and start, never while a scan reads them.
        queue.async {
            self.watchPath = newPath
            self.ignoredNames = ignoredNames
        }
        start()
    }

    func setPaused(_ paused: Bool) {
        queue.async {
            self.isPaused = paused
        }
    }

    func markAsKnown(_ filename: String) {
        queue.async {
            self.knownEntries.insert(filename)
            self.pendingStability.removeValue(forKey: filename)
        }
    }

    func start() {
        queue.async {
            self.snapshotCurrentEntries()
            self.setupDirectorySource()
            self.setupStabilityTimer()
        }
    }

    func stop() {
        queue.async {
            self.source?.cancel()
            self.source = nil
            self.stabilityTimer?.cancel()
            self.stabilityTimer = nil
            // The source's cancel handler closes its own descriptor.
            self.fileDescriptor = -1
        }
    }

    private func snapshotCurrentEntries() {
        let items = (try? FileManager.default.contentsOfDirectory(atPath: watchPath)) ?? []
        knownEntries = Set(items)
        pendingStability.removeAll()
    }

    private func setupDirectorySource() {
        let fd = open(watchPath, O_EVTONLY)
        guard fd >= 0 else { return }
        fileDescriptor = fd
        let src = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .extend],
            queue: queue
        )
        src.setEventHandler { [weak self] in
            self?.scanForNewEntries()
        }
        // Each source closes the descriptor it was created with. Reading self.fileDescriptor here
        // would close the folder opened by a later start() after a change of folder.
        src.setCancelHandler {
            close(fd)
        }
        src.resume()
        self.source = src
    }

    private func setupStabilityTimer() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 1.5, repeating: 1.5)
        timer.setEventHandler { [weak self] in
            self?.checkPendingStability()
        }
        timer.resume()
        self.stabilityTimer = timer
    }

    private func shouldIgnore(filename: String) -> Bool {
        if filename.hasPrefix(".") || filename.hasPrefix("~$") { return true }
        if ignoredNames.contains(filename) { return true }
        let ext = (filename as NSString).pathExtension.lowercased()
        if tempExtensions.contains(ext) { return true }
        return false
    }

    private func scanForNewEntries() {
        guard !isPaused else { return }
        let fm = FileManager.default
        guard let current = try? fm.contentsOfDirectory(atPath: watchPath) else { return }
        let currentSet = Set(current)

        // Remove deleted files from knownEntries so re-downloading same filename triggers again
        knownEntries = knownEntries.intersection(currentSet)

        for name in current {
            guard !knownEntries.contains(name) else { continue }
            guard !shouldIgnore(filename: name) else { continue }
            if pendingStability[name] == nil {
                let url = URL(fileURLWithPath: watchPath).appendingPathComponent(name)
                var isDir: ObjCBool = false
                let exists = fm.fileExists(atPath: url.path, isDirectory: &isDir)
                guard exists else { continue }
                let size = FeatureExtractor.itemSize(url: url, isDirectory: isDir.boolValue)
                pendingStability[name] = (size: size, stableTicks: 0)
            }
        }
    }

    private func checkPendingStability() {
        guard !isPaused else { return }
        // Entries found by the catch-up scan below were measured just now.
        // They are compared on the next tick, never in the same one.
        let measured = Set(pendingStability.keys)
        // Also run a lightweight catch-up scan in case an FSEvent coalesced
        scanForNewEntries()

        let fm = FileManager.default
        var readyToEmit: [URL] = []

        for (name, state) in pendingStability where measured.contains(name) {
            let url = URL(fileURLWithPath: watchPath).appendingPathComponent(name)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else {
                pendingStability.removeValue(forKey: name)
                continue
            }
            let currentSize = FeatureExtractor.itemSize(url: url, isDirectory: isDir.boolValue)
            if currentSize == state.size && (currentSize > 0 || isDir.boolValue) {
                let nextTicks = state.stableTicks + 1
                if nextTicks >= requiredStableTicks && secondsSinceLastWrite(url) >= minimumQuietSeconds {
                    pendingStability.removeValue(forKey: name)
                    knownEntries.insert(name)
                    readyToEmit.append(url)
                } else {
                    pendingStability[name] = (size: currentSize, stableTicks: nextTicks)
                }
            } else {
                pendingStability[name] = (size: currentSize, stableTicks: 0)
            }
        }

        for url in readyToEmit {
            DispatchQueue.main.async { [weak self] in
                self?.onNewStableFile?(url)
            }
        }
    }

    private func secondsSinceLastWrite(_ url: URL) -> TimeInterval {
        guard let modified = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate else {
            return .infinity
        }
        let age = Date().timeIntervalSince(modified)
        // A date in the future comes from the file's origin, not from an ongoing write.
        return age < -1 ? .infinity : age
    }
}
