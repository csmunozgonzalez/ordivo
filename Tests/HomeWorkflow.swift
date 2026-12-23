import Foundation

// Home screen: what the confirmation promises, the real move behind the animation, and taking it all back.
@main
struct HomeWorkflow {
    @MainActor
    static func main() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let source = root.appendingPathComponent("Descargas"), target = root.appendingPathComponent("Organizado")
        try fm.createDirectory(at: source, withIntermediateDirectories: true)
        try fm.createDirectory(at: target, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let names = (1...22).map { String(format: "archivo_%02d.bin", $0) }
        for (index, name) in names.enumerated() { try Data("contenido \(index)".utf8).write(to: source.appendingPathComponent(name)) }
        func listed(_ url: URL) -> [String] { ((try? fm.contentsOfDirectory(atPath: url.path)) ?? []).filter { !$0.hasPrefix(".") }.sorted() }

        var snapshot = FileOrganizerService.shared.loadSnapshot()
        snapshot.settings.watchFolderPath = source.path
        snapshot.settings.destinationRootPath = target.path
        snapshot.settings.aiProvider = .none
        snapshot.settings.autoSyncCloudAfterOrganize = false
        let app = AppState(testSnapshot: snapshot, documentCache: nil)
        app.refreshDriveStatus()
        func scan() async throws {
            app.scanExistingDownloads()
            for _ in 0..<400 where app.isScanningBatch { try await Task.sleep(for: .milliseconds(25)) }
            for _ in 0..<400 where app.readingDocuments { try await Task.sleep(for: .milliseconds(25)) }
            precondition(!app.isScanningBatch && app.batchItems.count == names.count, "\(app.batchItems.count) archivos")
        }
        try await scan()

        // Twenty files get a destination by hand; two stay doubtful.
        let category = app.categories[0].name, other = app.categories[1].name
        for (index, item) in app.batchItems.enumerated() {
            guard index < 20 else { continue }
            app.updateBatchCategory(itemId: item.id, newCategory: index < 12 ? category : other)
            app.updateBatchSubtopic(itemId: item.id, newSubtopic: index < 12 ? "Pruebas/2026" : nil)
        }
        let ready = app.batchItems.filter(\.isReadyToMove)
        precondition(ready.count == 20 && app.batchItems.filter { !$0.isReadyToMove }.count == 2)

        // The confirmation counts every file once and says where it goes.
        precondition(MovePlan(app: app, items: []) == nil)
        let plan = MovePlan(app: app, items: ready, hiddenByFilter: 3)!
        precondition(plan.total == 20 && plan.stops.map(\.count).reduce(0, +) == 20)
        precondition(plan.stops.first?.route == "\(category) › Pruebas/2026" && plan.stops.first?.count == 12, "\(plan.stops)")
        precondition(plan.notes.contains { $0.hasPrefix("3 ") })
        app.isDestinationMounted = false
        precondition(MovePlan(app: app, items: ready)!.notes.contains { $0.contains("no está conectado") })
        app.refreshDriveStatus()
        print("OK · la confirmación dice lo que va a pasar")

        // Around the folder fly at most 18 ready files and 6 doubts, whatever the size of the batch.
        let mover = BatchMover()
        mover.refreshScene(app, animated: false)
        precondition(mover.scene.readyCards.count == 18 && mover.scene.cards.count == 20)
        precondition(Set(mover.scene.cards.map(\.id)).count == 20)

        // Asking changes nothing: neither the marks nor the files.
        let marks = app.batchItems.map(\.isSelected)
        mover.ask(app, items: ready)
        precondition(mover.plan?.total == 20 && app.batchItems.map(\.isSelected) == marks && listed(source).count == 22)

        let learned = app.totalSamples
        for animated in [false, true] {
            let items = app.batchItems.filter(\.isReadyToMove)
            await mover.move(MovePlan(app: app, items: items)!, app: app, learn: false, animated: animated)
            guard case .done(let outcome) = mover.phase else { preconditionFailure("\(mover.phase)") }
            precondition(outcome.moved == 20 && outcome.failed == 0 && outcome.waiting == 0 && outcome.records.count == 20)
            precondition(mover.scene.arrived == 18, "\(mover.scene.arrived) tarjetas")
            precondition(listed(source).count == 2 && app.batchItems.count == 2)
            precondition(listed(target.appendingPathComponent("\(category)/Pruebas/2026")).count == 12)
            precondition(app.totalSamples == learned + 20, "lo elegido a mano se aprende")

            await mover.undo(app, animated: animated)
            precondition(mover.phase == .idle && listed(source) == names, "\(listed(source).count) de vuelta")
            precondition(app.moveHistory.filter { !$0.undone }.isEmpty && app.totalSamples == learned, "al deshacer se olvida")
            for _ in 0..<400 where app.isScanningBatch || app.readingDocuments { try await Task.sleep(for: .milliseconds(25)) }
            // The destinations chosen by hand are still there, ready to try again.
            precondition(app.batchItems.filter(\.isReadyToMove).count == 20)
            precondition(app.batchItems.filter { $0.selectedCategory == category && $0.selectedSubtopic == "Pruebas/2026" }.count == 12)
            print("OK · mover 20 y deshacerlos, \(animated ? "con" : "sin") animación")
        }

        // A file that disappears from its new folder does not stop the others from coming back.
        let items = app.batchItems.filter(\.isReadyToMove)
        await mover.move(MovePlan(app: app, items: items)!, app: app, learn: false, animated: false)
        guard case .done(let outcome) = mover.phase else { preconditionFailure("\(mover.phase)") }
        let lost = app.moveHistory.first { $0.id == outcome.records[0] }!
        try fm.removeItem(atPath: lost.destinationPath)
        await mover.undo(app, animated: false)
        precondition(listed(source).count == 21 && app.statusBanner?.contains("no pudo volver") == true, app.statusBanner ?? "sin aviso")
        precondition(app.moveHistory.filter { !$0.undone }.map(\.id) == [lost.id])
        print("OK · deshacer avisa de lo que no pudo volver")
    }
}
