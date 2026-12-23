import SwiftUI
import AppKit

// MARK: - Moving a batch, from any screen

/// What is about to move, so the user sees it before saying yes.
struct MovePlan: Identifiable {
    struct Stop: Identifiable {
        var id: String { route }
        let route: String
        let icon: String
        let tint: Color
        let count: Int
    }
    let id = UUID()
    let files: Set<UUID>
    let stops: [Stop]
    let notes: [String]
    var total: Int { files.count }

    @MainActor
    init?(app: AppState, items: [BatchTriageItem], hiddenByFilter: Int = 0) {
        guard !items.isEmpty else { return nil }
        files = Set(items.map(\.id))
        let groups = Dictionary(grouping: items) { [$0.selectedCategory, $0.selectedSubtopic ?? ""].filter { !$0.isEmpty }.joined(separator: " › ") }
        stops = groups.map { route, files in
            let category = app.categories.first { $0.name == files[0].selectedCategory }
            return Stop(route: route, icon: category?.icon ?? "folder.fill",
                        tint: Color(hex: category?.colorHex ?? "8C94B8"), count: files.count)
        }.sorted { ($1.count, $0.route) < ($0.count, $1.route) }

        var notes: [String] = []
        if !app.isDestinationMounted {
            notes.append(L10n.t("Your drive is disconnected. Files will stay queued and transfer automatically once connected.", "Tu disco no está conectado. Quedarán en cola y pasarán solos cuando lo conectes."))
        }
        let renames = items.filter { $0.renameEnabled && $0.proposedFilename != nil && $0.proposedFilename != $0.filename }.count
        if renames > 0 { notes.append(renames == 1 ? L10n.t("One file will get a cleaner name.", "Uno cambia a un nombre más claro.") : L10n.t("\(renames.formatted()) files will get cleaner names.", "\(renames.formatted()) cambian a un nombre más claro.")) }
        if items.allSatisfy({ $0.audioReview != nil }) {
            notes.append(L10n.t("Audio copies are kept and do not train the classifier.", "Se conservan las copias de audio y no entrenan el clasificador."))
        } else if items.allSatisfy({ $0.localPlan != nil }) {
            let manual = items.filter { $0.localPlan?.topic == .manual }.count
            notes.append(L10n.t("Copies are kept.", "Se conservan las copias.") + (manual > 0 ? L10n.t(" Under manual review (no training): \(manual).", " En revisión manual, sin aprendizaje: \(manual).") : ""))
        } else if app.settings.deduplicateBySHA256 {
            notes.append(L10n.t("If an identical copy is already saved, the duplicate moves to Trash.", "Si uno ya está guardado, idéntico, la copia repetida va a la Papelera."))
        }
        if hiddenByFilter > 0 { notes.append(L10n.t("\(hiddenByFilter.formatted()) of them are hidden by the current filter.", "\(hiddenByFilter.formatted()) de ellos no se ven con el filtro actual.")) }
        self.notes = notes
    }
}

/// Asks, moves and takes back batches. It lives with the window, so changing section does not interrupt anything.
@MainActor
final class BatchMover: ObservableObject {
    struct Outcome: Equatable {
        let moved: Int, waiting: Int, failed: Int, total: Int
        let records: [UUID]
    }
    enum Phase: Equatable {
        case idle
        case moving(total: Int)
        case done(Outcome)
        case undoing
    }

    @Published var plan: MovePlan?
    @Published private(set) var phase = Phase.idle
    let scene = FolderSceneModel()
    private var later: Task<Void, Never>?
    /// Destinations the user chose by hand in the last batch: undoing the move does not undo the decision.
    private var chosen: [URL: BatchTriageItem] = [:]

    var isBusy: Bool {
        switch phase {
        case .moving, .undoing: return true
        default: return false
        }
    }

    func ask(_ app: AppState, items: [BatchTriageItem], hiddenByFilter: Int = 0) {
        guard !isBusy else { return }
        plan = MovePlan(app: app, items: items, hiddenByFilter: hiddenByFilter)
    }

    /// Draws the files of the folder that is open now.
    func refreshScene(_ app: AppState, animated: Bool) {
        guard !isBusy else { return }
        if case .done = phase { return }
        later?.cancel()
        if scene.isFlying && !app.batchItems.isEmpty {
            // News about the files arrive while they come out of the folder: let them land first.
            later = Task {
                while scene.isFlying && !Task.isCancelled { try? await Task.sleep(for: .milliseconds(80)) }
                if !Task.isCancelled { refreshScene(app, animated: false) }
            }
            return
        }
        let ready = app.batchItems.filter(\.isReadyToMove)
        let doubts = app.batchItems.filter { !$0.isReadyToMove }
        scene.show(ready: ready, doubts: doubts, discards: app.sureDiscards.map(\.url), flyOut: animated && scene.cards.isEmpty)
    }

    /// The result was seen: back to what is still pending.
    func forgetOutcome(_ app: AppState) {
        guard case .done = phase else { return }
        phase = .idle
        refreshScene(app, animated: false)
    }

    func move(_ plan: MovePlan, app: AppState, learn: Bool, animated: Bool) async {
        self.plan = nil
        guard !isBusy else { return }
        // The drawing shows the approved files, even if they came from another screen.
        let approved = app.batchItems.filter { plan.files.contains($0.id) }
        scene.show(ready: approved, doubts: app.batchItems.filter { !$0.isReadyToMove }, discards: app.sureDiscards.map(\.url), flyOut: false)
        chosen = Dictionary(approved.filter(\.userOverridden).map { ($0.url, $0) }, uniquingKeysWith: { first, _ in first })
        app.selectBatch(exactly: plan.files)
        phase = .moving(total: plan.total)

        let known = Set(app.moveHistory.map(\.id))
        var finished = false
        let work = Task {
            await app.organizeSelectedBatchItems(approvedIDs: plan.files, confirmLabels: learn)
            finished = true
        }
        while !finished && !app.isOrganizingBatch { await Task.yield() }

        // One card for every step of the real move, never faster than the eye.
        let cards = scene.readyCards.count
        var sent = 0
        while !finished && app.isOrganizingBatch {
            let share = Double(app.batchMoveCurrentIndex) / Double(max(1, app.batchMoveTotalCount))
            if animated, sent < Int(Double(cards) * share) { scene.sendNext(); sent += 1 }
            try? await Task.sleep(for: .milliseconds(85))
        }
        _ = work   // the cloud backup may go on after the files are in place; it has its own message

        let records = app.moveHistory.filter { !known.contains($0.id) && !$0.undone }
        let outcome = Outcome(moved: records.count, waiting: records.filter(\.wasStaged).count,
                              failed: plan.total - records.count, total: plan.total, records: records.map(\.id))
        guard outcome.moved > 0 else {
            phase = .idle
            refreshScene(app, animated: false)
            return
        }
        if animated {
            let last = Int((Double(cards) * Double(outcome.moved) / Double(max(1, plan.total))).rounded(.up))
            while sent < last { scene.sendNext(); sent += 1; try? await Task.sleep(for: .milliseconds(85)) }
            while scene.arrived < sent { try? await Task.sleep(for: .milliseconds(40)) }
            scene.celebrate()
        } else {
            scene.storeAll()
        }
        phase = .done(outcome)
    }

    /// What is surely no longer needed goes to the Trash; each card falls when its file is really there.
    func discard(_ app: AppState, animated: Bool) async {
        guard !isBusy else { return }
        await app.discard(app.sureDiscards) { [scene] url in if animated { scene.drop(url) } }
        while scene.isFlying { try? await Task.sleep(for: .milliseconds(60)) }
        refreshScene(app, animated: false)
    }

    func undo(_ app: AppState, animated: Bool) async {
        guard case .done(let outcome) = phase else { return }
        phase = .undoing
        scene.releaseAll(animated: animated)
        let back = await app.undoRecords(outcome.records)
        while scene.isFlying { try? await Task.sleep(for: .milliseconds(60)) }
        phase = .idle
        let missing = outcome.records.count - back
        if missing > 0 {
            app.statusBanner = missing == 1
                ? L10n.t("One file could not be returned to its folder. Check History.", "Un archivo no pudo volver a su carpeta. Está en Historial.")
                : L10n.t("\(missing) files could not be returned to their folders. Check History.", "\(missing) archivos no pudieron volver a su carpeta. Están en Historial.")
        }
        let moved = Set(chosen.keys)
        for item in app.batchItems where item.userOverridden { chosen[item.url] = item }   // also the ones that stayed
        app.scanExistingDownloads()
        while app.isScanningBatch { try? await Task.sleep(for: .milliseconds(60)) }
        for item in app.batchItems {
            guard let before = chosen[item.url] else { continue }
            app.updateBatchCategory(itemId: item.id, newCategory: before.selectedCategory)
            app.updateBatchSubtopic(itemId: item.id, newSubtopic: before.selectedSubtopic)
            if let name = before.proposedFilename { app.updateBatchRename(itemId: item.id, newFilename: name, enabled: before.renameEnabled) }
            app.setBatchChecked(item.id, moved.contains(item.url) || before.isSelected)
        }
        chosen = [:]
    }
}

extension BatchTriageItem {
    /// It has a destination and nothing blocks it.
    var isReadyToMove: Bool { BatchSelection.ready.includes(self, visible: true) }
}

extension AppState {
    /// "Descargas", "Escritorio"… or the name of the folder.
    var sourceName: String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if let preset = Profile.sourcePresets(home: home).first(where: { $0.2 == batchSourcePath }) { return preset.0 }
        let name = FileManager.default.displayName(atPath: batchSourcePath)
        return name.isEmpty ? "la carpeta" : name
    }
    var unreadDocuments: Int {
        batchItems.filter { $0.features.isDocument && !$0.features.hasEvidence && $0.readingState != .tooLarge && !$0.userOverridden }.count
    }
}

/// The folders Ordivo can look at, for any menu.
struct SourceMenuItems: View {
    @ObservedObject var appState: AppState

    var body: some View {
        ForEach(Profile.sourcePresets(home: FileManager.default.homeDirectoryForCurrentUser.path), id: \.2) { label, icon, path in
            if FileManager.default.fileExists(atPath: path) {
                Button { appState.setBatchSourceAndScan(path) } label: {
                    Label(label, systemImage: appState.batchSourcePath == path ? "checkmark" : icon)
                }
            }
        }
        Divider()
        Button(L10n.t("Choose another folder…", "Otra carpeta…")) {
            let panel = NSOpenPanel()
            panel.canChooseFiles = false
            panel.canChooseDirectories = true
            panel.allowsMultipleSelection = false
            panel.directoryURL = URL(fileURLWithPath: appState.batchSourcePath)
            if panel.runModal() == .OK, let url = panel.url { appState.setBatchSourceAndScan(url.path) }
        }
    }
}

// MARK: - Home

struct HomeView: View {
    @ObservedObject var appState: AppState
    @ObservedObject var mover: BatchMover
    @ObservedObject private var scene: FolderSceneModel
    let clarify: () -> Void
    let seeDiscards: () -> Void
    @State private var pointerMoves = false
    @State private var pointerRest: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.look) private var look

    init(appState: AppState, mover: BatchMover, clarify: @escaping () -> Void, seeDiscards: @escaping () -> Void) {
        self.appState = appState
        self.mover = mover
        self.scene = mover.scene
        self.clarify = clarify
        self.seeDiscards = seeDiscards
    }

    private var ready: [BatchTriageItem] { appState.batchItems.filter(\.isReadyToMove) }

    var body: some View {
        GeometryReader { geo in
            // The scene takes what the words leave, and both shrink together in a small window.
            let words: CGFloat = (geo.size.height < 700 ? 232 : 262) + (showsDiscards || scene.hasBin ? 34 : 0)
            let fit = min(geo.size.width / 1080, (geo.size.height - words) / FolderScene.size.height)
            let scale = min(max(fit, 0.5), 1.3)
            VStack(spacing: 0) {
                FolderScene(model: scene, isLooking: appState.isScanningBatch || appState.readingDocuments, isFollowed: pointerMoves)
                    .scaleEffect(scale)
                    .frame(width: geo.size.width, height: max(220, geo.size.height - words))
                message(compact: geo.size.height < 700)
                    .frame(width: geo.size.width, height: words, alignment: .top)
            }
            .contentShape(Rectangle())
            .onContinuousHover { hover in
                switch hover {
                case .active(let point):
                    scene.gaze.target = CGPoint(x: point.x / max(1, geo.size.width) - 0.5, y: point.y / max(1, geo.size.height) - 0.5)
                    followPointer()
                case .ended:
                    scene.gaze.target = .zero
                    followPointer()
                }
            }
        }
        .onAppear { mover.refreshScene(appState, animated: !reduceMotion) }
        .onChange(of: appState.isScanningBatch) { _, scanning in if scanning { mover.forgetOutcome(appState) } }
        .onChange(of: signature) { mover.refreshScene(appState, animated: !reduceMotion) }
        .onChange(of: appState.sureDiscards.map(\.id)) { if !appState.isDiscarding && !scene.isFlying { mover.refreshScene(appState, animated: false) } }
    }

    /// Smooth while the pointer moves; calm again a moment after it stops.
    private func followPointer() {
        if !pointerMoves { pointerMoves = true }
        pointerRest?.cancel()
        pointerRest = Task {
            try? await Task.sleep(for: .seconds(1.2))
            if !Task.isCancelled { pointerMoves = false }
        }
    }

    /// The scene only changes when the files or what is known about them do.
    private var signature: [UUID] {
        guard !appState.isScanningBatch, !appState.readingDocuments, !appState.isOrganizingBatch, !appState.isDiscarding else { return [] }
        return appState.batchItems.map(\.id) + appState.batchItems.filter(\.isReadyToMove).map(\.id)
    }

    // MARK: Words

    private struct Words {
        var number: Int?
        var title: String
        var detail: String
    }

    @ViewBuilder private func message(compact: Bool) -> some View {
        let words = words
        VStack(spacing: compact ? 8 : 12) {
            HStack(spacing: 0) {
                if let number = words.number {
                    Text(number.formatted())
                        .monospacedDigit()
                        .contentTransition(.numericText(value: Double(number)))
                        .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: number)
                    Text(" ")
                }
                Text(words.title)
            }
            .font(.system(size: compact ? 40 : 52, weight: .bold))
            .tracking(-1.6)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)

            Text(words.detail)
                .font(.system(size: compact ? 15 : 17))
                .lineSpacing(3)
                .foregroundStyle(look.soft)
                .multilineTextAlignment(.center)
                .lineLimit(2, reservesSpace: true)
                .frame(maxWidth: 560)

            actions.padding(.top, compact ? 4 : 8)
            if showsDiscards { discards }
        }
        .padding(.horizontal, 32)
        .animation(.easeOut(duration: 0.25), value: mover.phase)
    }

    private var words: Words {
        let total = appState.batchItems.count, ready = ready.count, doubts = total - ready
        switch mover.phase {
        case .moving(let moving):
            let share = scene.readyCards.isEmpty ? 0 : Double(scene.arrived) / Double(scene.readyCards.count)
            let left = moving - Int((Double(moving) * share).rounded())
            return Words(number: left, title: left == 1 ? L10n.t("file on the way", "archivo en camino") : L10n.t("files on the way", "archivos en camino"),
                         detail: appState.isOrganizingBatch ? appState.batchProgressText : L10n.t("Almost done.", "Casi listo."))
        case .done(let result):
            let place = result.waiting == result.moved
                ? L10n.t("queued for your drive", "en cola para tu disco")
                : (result.moved == 1 ? L10n.t("file is in its place", "ya está en su lugar") : L10n.t("files are in place", "ya están en su lugar"))
            var detail = doubts == 0
                ? L10n.t("Nothing left to clarify", "No queda nada por aclarar")
                : (doubts == 1 ? L10n.t("Only 1 left to clarify", "Solo queda 1 por aclarar") : L10n.t("Only \(doubts.formatted()) left to clarify", "Solo quedan \(doubts.formatted()) por aclarar"))
            if result.failed > 0 {
                detail = result.failed == 1
                    ? L10n.t("One file couldn't move and stayed in \(appState.sourceName)", "Uno no se pudo mover y sigue en \(appState.sourceName)")
                    : L10n.t("\(result.failed.formatted()) files couldn't move and stayed in \(appState.sourceName)", "\(result.failed.formatted()) no se pudieron mover y siguen en \(appState.sourceName)")
            }
            return Words(number: result.moved, title: place, detail: detail + L10n.t(", and you can undo anytime.", ", y puedes deshacerlo cuando quieras."))
        case .undoing:
            return Words(title: L10n.t("Returning everything…", "Devolviendo todo…"), detail: L10n.t("Each file is returning to its original folder.", "Cada archivo vuelve a la carpeta donde estaba."))
        case .idle: break
        }
        if appState.isScanningBatch {
            return Words(title: L10n.t("Scanning \(appState.sourceName)…", "Mirando \(appState.sourceName)…"), detail: L10n.t("Ordivo recognizes every file locally on this Mac, without uploading anything.", "Ordivo reconoce cada archivo en este Mac, sin enviarlo a ningún lado."))
        }
        if total == 0 {
            return Words(title: L10n.t("Everything is in place", "Todo está en su lugar"), detail: L10n.t("Nothing left to organize in \(appState.sourceName).\nWhen something new arrives, it will appear here.", "No hay nada por ordenar en \(appState.sourceName).\nCuando llegue algo nuevo, aparecerá aquí."))
        }
        let title = total == 1 ? L10n.t("file waiting for its place", "archivo espera su lugar") : L10n.t("files waiting for their place", "archivos esperan su lugar")
        if appState.readingDocuments {
            return Words(number: total, title: title, detail: L10n.t("Reading documents to figure out where they belong. \(appState.documentProgress)", "Leyendo los documentos para saber a dónde van. \(appState.documentProgress)"))
        }
        var detail: String
        if doubts == 0 { detail = ready == 1 ? L10n.t("Ready to go.", "Ya sé a dónde va.") : L10n.t("All files already have a destination.", "Todos ya tienen destino.") }
        else if ready == 0 { detail = L10n.t("These files need a quick hint from you.", "Necesitan que le cuentes a Ordivo un poco más.") }
        else {
            let first = ready == 1 ? L10n.t("1 is ready.", "1 ya tiene destino.") : L10n.t("\(ready.formatted()) are ready.", "\(ready.formatted()) ya tienen destino.")
            detail = first + (doubts > 6
                ? L10n.t("\nThe other \(doubts.formatted()) need a quick hint.", "\nLos otros \(doubts.formatted()) necesitan que les cuentes un poco más.")
                : doubts == 1
                    ? L10n.t("\nThe coral card needs a quick hint.", "\nEl de color coral necesita que le cuentes un poco más a Ordivo.")
                    : L10n.t("\nThe \(doubts.formatted()) coral cards need a quick hint.", "\nLos \(doubts.formatted()) de color coral necesitan que les cuentes un poco más."))
        }
        if !appState.isDestinationMounted { detail = L10n.t("Your drive is disconnected.\nFiles you organize will queue until it's connected.", "Tu disco no está conectado.\nLo que ordenes quedará en cola hasta que lo conectes.") }
        return Words(number: total, title: title, detail: detail)
    }

    // MARK: What can go

    private var showsDiscards: Bool {
        guard !appState.sureDiscards.isEmpty, !appState.isScanningBatch else { return false }
        switch mover.phase {
        case .idle, .done: return true
        default: return false
        }
    }

    private var discards: some View {
        let files = appState.sureDiscards, size = files.reduce(Int64(0)) { $0 + $1.size }.asFileSize
        return HStack(spacing: 10) {
            Text(files.count == 1 ? L10n.t("1 file you no longer need, \(size)", "1 que ya no necesitas, \(size)") : L10n.t("\(files.count.formatted()) files you no longer need, \(size)", "\(files.count.formatted()) que ya no necesitas, \(size)"))
                .font(.system(size: 13.5, weight: .medium)).foregroundStyle(look.soft)
            Button(L10n.t("Move to Trash", "A la Papelera")) { Task { await mover.discard(appState, animated: !reduceMotion) } }
                .buttonStyle(GhostPill()).disabled(appState.isDiscarding)
                .help(files.prefix(6).map(\.url.lastPathComponent).joined(separator: "\n"))
            Button(L10n.t("View", "Ver"), action: seeDiscards).buttonStyle(GhostPill())
        }
        .controlSize(.small)
        .padding(.top, 2)
    }

    // MARK: Actions

    private var actions: some View {
        HStack(spacing: 12) {
            let ready = ready, doubts = appState.batchItems.count - ready.count, unread = appState.unreadDocuments
            switch mover.phase {
            case .moving:
                Button(L10n.t("Stop", "Detener")) { appState.cancelBatchMove() }
                    .buttonStyle(GhostPill(big: true))
                    .disabled(appState.batchMoveCancelRequested)
                    .opacity(appState.isOrganizingBatch ? 1 : 0)
            case .undoing:
                ProgressView().controlSize(.regular).frame(height: 56)
            case .done:
                if doubts > 0 {
                    Button(doubts == 1 ? L10n.t("Clarify remaining 1", "Aclarar el que falta") : L10n.t("Clarify \(doubts.formatted())", "Aclarar los \(doubts.formatted())"), action: clarify).buttonStyle(PrimaryPill(big: true))
                } else {
                    Button(L10n.t("Done", "Listo")) { mover.forgetOutcome(appState) }.buttonStyle(PrimaryPill(big: true))
                }
                Button(L10n.t("Undo", "Deshacer")) { Task { await mover.undo(appState, animated: !reduceMotion) } }
                    .buttonStyle(GhostPill(big: true))
            case .idle:
                if appState.isScanningBatch {
                    ProgressView().controlSize(.regular).frame(height: 56)
                } else if appState.readingDocuments {
                    Button(L10n.t("Stop reading", "Detener la lectura")) { appState.cancelReadingDocuments() }.buttonStyle(GhostPill(big: true))
                } else if appState.batchItems.isEmpty {
                    PillMenu(title: L10n.t("Open another folder", "Mirar otra carpeta"), icon: "folder") { SourceMenuItems(appState: appState) }
                    Button(L10n.t("Scan again", "Volver a mirar")) { appState.scanExistingDownloads() }.buttonStyle(GhostPill())
                } else if !ready.isEmpty {
                    Button(ready.count == 1 ? L10n.t("Organize 1", "Ordenar 1") : L10n.t("Organize \(ready.count.formatted())", "Ordenar los \(ready.count.formatted())")) { mover.ask(appState, items: ready) }
                        .buttonStyle(PrimaryPill(big: true))
                        .disabled(!appState.pilotURLs.isEmpty || appState.isRunningAIAssist)
                    if unread > 0 {
                        Button(unread == 1 ? L10n.t("Read 1 document", "Leer 1 documento") : L10n.t("Read \(unread.formatted()) documents", "Leer \(unread.formatted()) documentos")) { appState.startReadingDocuments(pilot: false) }
                            .buttonStyle(GhostPill(big: true))
                            .help(L10n.t("Reads unread documents locally. Does not move anything.", "Descarga y lee los documentos que aún no conoce. No mueve nada."))
                    } else if doubts > 0 {
                        Button(doubts == 1 ? L10n.t("Clarify 1", "Aclarar el dudoso") : L10n.t("Clarify \(doubts.formatted())", "Aclarar los \(doubts.formatted())"), action: clarify).buttonStyle(GhostPill(big: true))
                    }
                } else {
                    if unread > 0 {
                        Button(unread == 1 ? L10n.t("Read 1 document", "Leer 1 documento") : L10n.t("Read \(unread.formatted()) documents", "Leer \(unread.formatted()) documentos")) { appState.startReadingDocuments(pilot: false) }
                            .buttonStyle(PrimaryPill(big: true))
                            .help(L10n.t("Reads unread documents locally. Does not move anything.", "Descarga y lee los documentos que aún no conoce. No mueve nada."))
                        Button(L10n.t("Clarify manually", "Aclararlos yo"), action: clarify).buttonStyle(GhostPill(big: true))
                    } else {
                        Button(doubts == 1 ? L10n.t("Clarify 1", "Aclarar 1") : L10n.t("Clarify \(doubts.formatted())", "Aclarar los \(doubts.formatted())"), action: clarify).buttonStyle(PrimaryPill(big: true))
                    }
                }
            }
        }
    }
}

// MARK: - The question before moving

struct MovePlanPanel: View {
    let plan: MovePlan
    let destination: String
    let move: (_ learn: Bool) -> Void
    let cancel: () -> Void
    @Environment(\.look) private var look
    private static let shown = 6

    var body: some View {
        ZStack {
            Color.black.opacity(0.46).ignoresSafeArea().onTapGesture(perform: cancel)
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(plan.total == 1 ? L10n.t("Organize 1 file?", "¿Ordenar 1 archivo?") : L10n.t("Organize \(plan.total.formatted()) files?", "¿Ordenar \(plan.total.formatted()) archivos?"))
                        .font(.system(size: 26, weight: .bold)).tracking(-0.5)
                        .accessibilityAddTraits(.isHeader)
                    Text(L10n.t("Destination: \(destination). You can undo anytime.", "Van a \(destination). Puedes deshacerlo después."))
                        .font(.system(size: 14)).foregroundStyle(look.soft)
                        .lineLimit(2).truncationMode(.middle)
                }
                VStack(spacing: 0) {
                    ForEach(plan.stops.prefix(Self.shown)) { stop in
                        HStack(spacing: 12) {
                            Image(systemName: stop.icon).font(.system(size: 14)).foregroundStyle(stop.tint).frame(width: 22)
                            Text(stop.route).font(.system(size: 14, weight: .medium)).lineLimit(1).truncationMode(.middle).help(stop.route)
                            Spacer(minLength: 12)
                            Text(stop.count.formatted()).font(.system(size: 14, weight: .semibold)).monospacedDigit()
                        }
                        .frame(height: 36)
                        .overlay(alignment: .top) { Rectangle().fill(OrdivoTheme.hairline).frame(height: 1) }
                    }
                    if plan.stops.count > Self.shown {
                        let rest = plan.stops.dropFirst(Self.shown)
                        HStack {
                            Text(rest.count == 1 ? L10n.t("1 other destination", "Otro destino") : L10n.t("\(rest.count) other destinations", "Otros \(rest.count) destinos")).foregroundStyle(look.soft)
                            Spacer()
                            Text(rest.reduce(0) { $0 + $1.count }.formatted()).monospacedDigit().foregroundStyle(look.soft)
                        }
                        .font(.system(size: 14))
                        .padding(.leading, 34)
                        .frame(height: 36)
                        .overlay(alignment: .top) { Rectangle().fill(OrdivoTheme.hairline).frame(height: 1) }
                    }
                }
                if !plan.notes.isEmpty {
                    VStack(alignment: .leading, spacing: 5) { ForEach(plan.notes, id: \.self) { Text($0) } }
                        .font(.system(size: 13)).foregroundStyle(look.soft)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 10) {
                    Button(L10n.t("Organize & learn", "Ordenar y aprender")) { move(true) }
                        .buttonStyle(PrimaryPill())
                        .keyboardShortcut(.defaultAction)
                        .help(L10n.t("Confirms these destinations so Ordivo improves future predictions", "Le confirma a Ordivo que estos destinos son correctos, para acertar más la próxima vez"))
                    Button(L10n.t("Organize only", "Solo ordenar")) { move(false) }
                        .buttonStyle(GhostPill())
                        .help(L10n.t("Moves the files without training on unconfirmed predictions", "Mueve los archivos. Ordivo solo aprende de los que confirmaste uno por uno"))
                    Spacer()
                    Button(L10n.t("Cancel", "Cancelar"), action: cancel).buttonStyle(GhostPill()).keyboardShortcut(.cancelAction)
                }
                Text(L10n.t("Learning confirms that these destinations are right.", "Al aprender, confirmas que estos destinos son los correctos."))
                    .font(.system(size: 12)).foregroundStyle(look.soft.opacity(0.85))
            }
            .padding(28)
            .frame(width: 520)
            .background {
                RoundedRectangle(cornerRadius: 26, style: .continuous).fill(.ultraThinMaterial)
                RoundedRectangle(cornerRadius: 26, style: .continuous).fill(look.background.opacity(0.72))
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .strokeBorder(LinearGradient(colors: [.white.opacity(0.34), .white.opacity(0.08)], startPoint: .top, endPoint: .bottom), lineWidth: 1)
            }
            .shadow(color: .black.opacity(0.45), radius: 50, y: 24)
        }
        .accessibilityAddTraits(.isModal)
    }
}
