import Foundation

@main struct CleanupWorkflow {
    static func blocked(_ action: () throws -> Void) {
        do { try action(); fatalError("Missing safeguard") } catch {}
    }
    @MainActor static func main() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at:root,withIntermediateDirectories:true)
        defer { try? fm.removeItem(at:root) }
        let store = CleanupStore(root:root)
        let app = AppState(testSnapshot:FileOrganizerService.shared.loadSnapshot(),documentCache:root.appendingPathComponent(".cache"))
        func scan(_ path:String) async {
            app.setBatchSourceAndScan(path)
            while app.isScanningBatch || app.readingDocuments { try? await Task.sleep(nanoseconds:50_000_000) }
        }
        for ext in ["pdf","jpg","mp4","ogg"] {
            for name in ["a","b"] { try Data(("local test "+ext).utf8).write(to:root.appendingPathComponent(name+"."+ext)) }
        }
        try fm.createSymbolicLink(at:root.appendingPathComponent("link.jpg"),withDestinationURL:root.appendingPathComponent("a.jpg"))
        await scan(root.path)
        let candidates = CleanupCandidate.scan(app.everyFile)
        precondition(candidates.count == 4 && candidates.allSatisfy { $0.witness != nil && $0.url.lastPathComponent.hasPrefix("b.") })
        precondition(DiscardScanner.looksLikeCopy(URL(fileURLWithPath:"/x/Factura (1).pdf")) && !DiscardScanner.looksLikeCopy(URL(fileURLWithPath:"/x/Factura.pdf")))
        let item = candidates[0]
        var state = try store.load()
        state.rules[item.kind] = .protect
        try store.save(state)
        blocked { try store.park(item) }
        state.rules[item.kind] = .suggest
        try store.save(state)
        try store.park(item)
        state = try store.load()
        let entry = state.bin[0]
        precondition(!fm.fileExists(atPath:item.url.path) && fm.fileExists(atPath:entry.parked.path))
        precondition(state.decisions[item.id]?.kept == false)
        blocked { try store.recover(entry.id,trash:true) }
        try Data("occupied".utf8).write(to:item.url)
        blocked { try store.recover(entry.id) }
        let unchanged = try String(contentsOf:item.url,encoding:.utf8)
        precondition(unchanged == "occupied")
        try fm.removeItem(at:item.url)
        try store.recover(entry.id)
        state = try store.load()
        precondition(state.bin.isEmpty && state.decisions.count == 1 && state.protected(item))
        precondition(!state.suggestions(candidates).contains(item))
        precondition(FileOrganizerService.shared.sha256Hex(of:item.url) == item.digest)
        try fm.removeItem(at:candidates[1].witness!)
        blocked { try store.park(candidates[1]) }
        try Data("changed".utf8).write(to:candidates[2].url)
        blocked { try store.park(candidates[2]) }
        precondition(fm.fileExists(atPath:candidates[1].url.path) && fm.fileExists(atPath:candidates[2].url.path))
        print("OK · duplicates, protection, restore, conflict, 30 days, invalidation")
        if CommandLine.arguments.count == 2 {
            await scan(CommandLine.arguments[1])
            let rows = app.batchItems
            let review = CleanupCandidate.scan(rows)
            print("read-only",rows.count,review.count,review.filter(\.priority).count,Dictionary(grouping:review,by:\.kind).mapValues(\.count))
            precondition(rows.count == 3091 && review.count == 98 && review.allSatisfy { $0.witness == nil })
            precondition(app.selectedReady.count == 230)
            precondition(review.filter(\.priority).count == 17 && review.filter { $0.kind == "Sin transcripción" }.count == 54)
        }
    }
}
