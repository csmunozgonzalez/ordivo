import SwiftUI
import AppKit

/// What the list shows.
enum OrganizeTab: Hashable { case all, ready, doubts, oneByOne, discard }

// MARK: - Screen

struct OrganizeView: View {
    @ObservedObject var appState: AppState
    @ObservedObject var mover: BatchMover
    @Binding var tab: OrganizeTab
    @State private var searchText = ""
    @State private var category: String? = nil
    @Binding var inspectedID: UUID?
    @State private var showDetail = true
    @FocusState private var listHasKeyboard: Bool
    @State private var showVoiceBatch = false
    @State private var showCleanup = false
    @Environment(\.look) private var look
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isPilot: Bool { !appState.pilotURLs.isEmpty }
    private var isBusy: Bool {
        appState.isScanningBatch || appState.isOrganizingBatch || appState.readingDocuments || appState.isRunningAIAssist
    }

    private var visible: [BatchTriageItem] {
        appState.batchItems.filter { item in
            guard !isPilot || appState.pilotURLs.contains(item.url) else { return false }
            switch tab {
            case .ready: guard item.isReadyToMove else { return false }
            case .doubts: guard !item.isReadyToMove else { return false }
            default: break
            }
            guard category == nil || item.selectedCategory == category else { return false }
            return searchText.isEmpty
                || item.filename.localizedCaseInsensitiveContains(searchText)
                || item.relativeFolder.localizedCaseInsensitiveContains(searchText)
                || item.selectedSubtopic?.localizedCaseInsensitiveContains(searchText) == true
                || item.proposedFilename?.localizedCaseInsensitiveContains(searchText) == true
                || item.selectedCategory.localizedCaseInsensitiveContains(searchText)
                || item.features.visionLabels.contains { $0.localizedCaseInsensitiveContains(searchText) }
        }
    }

    var body: some View {
        let visible = visible
        let inspected = visible.first { $0.id == inspectedID } ?? visible.first
        VStack(alignment: .leading, spacing: 16) {
            header(visible)
            controls(visible)
            strips
            if tab == .oneByOne {
                OneByOneView(appState: appState)
            } else if tab == .discard && !appState.isScanningBatch {
                DiscardView(appState: appState)
            } else if appState.isScanningBatch {
                EmptyNotice(title: L10n.t("Scanning \(appState.sourceName)…", "Mirando \(appState.sourceName)…"), detail: L10n.t("Ordivo recognizes documents, photos, videos, and code projects locally on your Mac.", "Ordivo reconoce documentos, fotos, videos y proyectos en este Mac."))
            } else if visible.isEmpty {
                nothingToShow
            } else {
                GeometryReader { geo in
                    HStack(alignment: .top, spacing: 20) {
                        list(visible, inspected: inspected)
                        if showDetail, let inspected {
                            FileDetailPane(item: inspected, appState: appState) { next(after: inspected, in: visible) }
                                .frame(width: min(390, max(310, geo.size.width * 0.42)))
                                .glass()
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 36)
        .padding(.top, 34)
        .padding(.bottom, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .sheet(isPresented: $showVoiceBatch) { VoiceBatchView(app: appState).controlSize(.small).sheetLook(.organize) }
        .sheet(isPresented: $showCleanup) { CleanupView(app: appState).controlSize(.small).sheetLook(.organize) }
    }

    // MARK: Header

    private var counts: (ready: Int, doubts: Int) {
        let ready = appState.batchItems.filter(\.isReadyToMove).count
        return (ready, appState.batchItems.count - ready)
    }

    private func header(_ visible: [BatchTriageItem]) -> some View {
        let counts = counts
        let marked = appState.selectedReady
        let ready = counts.ready == 1 ? L10n.t("1 ready", "1 listo") : L10n.t("\(counts.ready.formatted()) ready", "\(counts.ready.formatted()) listos")
        let subtitle = appState.isScanningBatch ? L10n.t("Scanning files…", "Buscando archivos…")
            : appState.batchItems.isEmpty ? L10n.t("Nothing to organize here", "Nada por ordenar aquí")
            : counts.doubts == 0 ? L10n.t("\(ready), none to clarify", "\(ready), ninguno por aclarar") : L10n.t("\(ready), \(counts.doubts.formatted()) to clarify", "\(ready), \(counts.doubts.formatted()) por aclarar")
        return ScreenHeader(title: L10n.t("Organize \(appState.sourceName)", "Organizar \(appState.sourceName)"), subtitle: subtitle) {
            PillMenu(title: L10n.t("Change folder", "Cambiar carpeta")) { SourceMenuItems(appState: appState) }
                .disabled(appState.isScanningBatch || appState.isOrganizingBatch)
                .help(appState.batchSourcePath)
            PillMenu(title: L10n.t("More", "Más")) { moreItems }
            Button(marked.isEmpty ? L10n.t("Organize", "Ordenar") : L10n.t("Organize \(marked.count.formatted())", "Ordenar \(marked.count.formatted())")) {
                let shown = Set(visible.map(\.id))
                mover.ask(appState, items: marked, hiddenByFilter: marked.filter { !shown.contains($0.id) }.count)
            }
            .buttonStyle(PrimaryPill())
            .disabled(marked.isEmpty || mover.isBusy)
            .help(L10n.t("Moves selected files that already have a destination. Others stay untouched.", "Mueve los marcados que ya tienen destino. Los demás se quedan donde están."))
        }
    }

    private func controls(_ visible: [BatchTriageItem]) -> some View {
        let counts = counts
        var tabs: [PillTabs<OrganizeTab>.Tab] = [
            .init(value: .all, title: L10n.t("All", "Todos"), count: appState.batchItems.count),
            .init(value: .ready, title: L10n.t("Ready", "Listos"), count: counts.ready),
            .init(value: .doubts, title: L10n.t("To clarify", "Por aclarar"), count: counts.doubts, tint: counts.doubts > 0 ? OrdivoTheme.doubt : nil)
        ]
        if !appState.pendingQueue.isEmpty || tab == .oneByOne {
            tabs.append(.init(value: .oneByOne, title: L10n.t("One by one", "Uno por uno"), count: appState.pendingQueue.count,
                              tint: appState.pendingQueue.isEmpty ? nil : OrdivoTheme.doubt))
        }
        let going = appState.discardSuggestions.count + appState.discardMemory.marks.filter { mark in !appState.discardSuggestions.contains { $0.url.path == mark.path } }.count
        if going > 0 || tab == .discard { tabs.append(.init(value: .discard, title: L10n.t("To discard", "Para borrar"), count: going)) }
        return HStack(spacing: 12) {
            PillTabs(tabs: tabs, selection: $tab)
            if tab != .oneByOne && tab != .discard {
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass").foregroundStyle(look.soft)
                    TextField(L10n.t("Filter", "Filtrar"), text: $searchText).textFieldStyle(.plain)
                    if !searchText.isEmpty {
                        Button { searchText = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain).foregroundStyle(look.soft).accessibilityLabel(L10n.t("Clear filter", "Quitar el filtro"))
                    }
                }
                .font(.system(size: 13.5))
                .padding(.horizontal, 12).frame(height: 36)
                .frame(minWidth: 80, maxWidth: 240)
                .glassField(radius: 18)
                Spacer(minLength: 0)
                if appState.batchItems.count > 0 {
                    PillMenu(title: category ?? L10n.t("All folders", "Todas las carpetas")) { categoryItems }.controlSize(.small)
                    if !isPilot { selectionMenu(visible).controlSize(.small) }
                }
            } else {
                Spacer(minLength: 0)
            }
        }
    }

    @ViewBuilder private var categoryItems: some View {
        let counts = Dictionary(grouping: appState.batchItems, by: \.selectedCategory).mapValues(\.count)
        Button(L10n.t("All folders", "Todas las carpetas")) { category = nil }
        Divider()
        ForEach(appState.categories.filter { counts[$0.name] != nil }) { item in
            Button("\(item.name) (\(counts[item.name] ?? 0))") { category = item.name }
        }
    }

    // MARK: Menus

    private func selectionMenu(_ visible: [BatchTriageItem]) -> some View {
        let rows = appState.batchItems
        let ids = Set(visible.map(\.id))
        let marked = rows.filter(\.isSelected)
        func apply(_ choice: BatchSelection) { appState.selectBatch(choice, visible: ids) }
        func count(_ choice: BatchSelection) -> Int { visible.filter { choice.includes($0, visible: true) }.count }
        return PillMenu(title: marked.count == 1 ? L10n.t("1 selected", "1 marcado") : L10n.t("\(marked.count.formatted()) selected", "\(marked.count.formatted()) marcados")) {
            Section(L10n.t("In current view", "En la lista que ves")) {
                Button(L10n.t("Select ready (\(count(.ready)))", "Marcar los listos (\(count(.ready)))")) { apply(.ready) }
                Button(L10n.t("Select confirmed (\(count(.confirmed)))", "Marcar los que confirmaste (\(count(.confirmed)))")) { apply(.confirmed) }
                Button(L10n.t("Select 80%+ confidence (\(count(.confidence(0.80))))", "Marcar los de 80 % o más (\(count(.confidence(0.80))))")) { apply(.confidence(0.80)) }
                Button(L10n.t("Select 90%+ confidence (\(count(.confidence(0.90))))", "Marcar los de 90 % o más (\(count(.confidence(0.90))))")) { apply(.confidence(0.90)) }
                Button(L10n.t("Select needing clarification (\(count(.pending)))", "Marcar los que faltan por aclarar (\(count(.pending)))")) { apply(.pending) }
                Button(L10n.t("Select all visible (\(visible.count))", "Marcar todos los que ves (\(visible.count))")) { apply(.filtered) }
            }
            Section(L10n.t("In entire folder", "En toda la carpeta")) {
                Button(L10n.t("Select all (\(rows.count))", "Marcar todos (\(rows.count))")) { apply(.all) }
                let byCategory = Dictionary(grouping: rows, by: \.selectedCategory).mapValues(\.count)
                Menu(L10n.t("Select one folder only", "Marcar solo una carpeta")) {
                    ForEach(byCategory.keys.sorted(), id: \.self) { name in
                        Button("\(name) (\(byCategory[name] ?? 0))") { apply(.category(name)) }
                    }
                }
                let groups = Dictionary(grouping: rows.compactMap { $0.audioReview?.group }, by: { $0 }).mapValues(\.count)
                if !groups.isEmpty {
                    Menu(L10n.t("Select audio by topic or duration", "Marcar audios por tema o duración")) {
                        ForEach(groups.keys.sorted(), id: \.self) { group in
                            Button("\(group) (\(groups[group] ?? 0))") { apply(.audioGroup(group)) }
                        }
                    }
                }
                Button(L10n.t("Clear selection", "No marcar ninguno")) { apply(.none) }.disabled(marked.isEmpty)
            }
            Section(L10n.t("With selected", "Con los marcados")) {
                Menu(L10n.t("Assign to…", "Mandarlos a…")) {
                    ForEach(appState.categories) { item in
                        Menu(item.name) {
                            Button(L10n.t("Let Ordivo pick subfolder", "Que Ordivo elija la subcarpeta")) { appState.bulkAssignSelectedBatch(category: item.name, subtopic: nil) }
                            if !item.subtopics.isEmpty {
                                Divider()
                                ForEach(item.subtopics, id: \.self) { sub in
                                    Button(sub) { appState.bulkAssignSelectedBatch(category: item.name, subtopic: sub) }
                                }
                            }
                        }
                    }
                }
                .disabled(marked.isEmpty)
                Menu(L10n.t("Don't need these", "No los necesito")) { DiscardMenuItems(appState: appState, urls: marked.filter { !$0.isDirectory }.map(\.url)) }
                    .disabled(!marked.contains { !$0.isDirectory })
            }
        }
        .disabled(isBusy)
    }

    @ViewBuilder private var moreItems: some View {
        let docs = appState.batchItems.filter { $0.features.isDocument }
        let pending = docs.filter { !$0.features.hasEvidence && $0.readingState != .tooLarge }.count
        let doubtful = appState.batchItems.filter { $0.needsReview(0.65) }.count
        Section(L10n.t("This folder", "Esta carpeta")) {
            Button(L10n.t("Rescan folder", "Volver a mirar"), systemImage: "arrow.clockwise") { appState.scanExistingDownloads() }
                .disabled(appState.isScanningBatch || appState.isOrganizingBatch)
            Picker(L10n.t("Scan mode", "Qué revisar"), selection: Binding(get: { appState.batchScanMode }, set: { appState.setBatchScanModeAndRescan($0) })) {
                ForEach(BatchScanMode.allCases) { Text($0.localizedName).tag($0) }
            }
            if appState.batchScanMode != .shallow {
                Toggle(L10n.t("Preserve subfolders when moving", "Conservar las subcarpetas al mover"), isOn: $appState.preserveRelativeSubfolders)
            }
            Toggle(L10n.t("Show file inspector", "Ver el detalle del archivo"), isOn: $showDetail.animation(.easeInOut(duration: 0.18)))
        }
        if !docs.isEmpty {
            Section(L10n.t("Documents", "Documentos")) {
                Button(L10n.t("Read unread (\(pending))", "Leer los pendientes (\(pending))")) { appState.startReadingDocuments(pilot: false) }
                    .disabled(pending == 0 || isBusy || isPilot)
                Button(L10n.t("Dry-run \(min(50, docs.count)) without moving", "Probar con \(min(50, docs.count)) sin mover nada")) {
                    searchText = ""; category = nil; tab = .all; inspectedID = nil; showDetail = true
                    appState.startReadingDocuments(pilot: true)
                }
                .disabled(isBusy || isPilot)
                if docs.contains(where: { $0.features.parentPath.lowercased().contains("sin_clasificar") }) {
                    Button(L10n.t("Deep-read uncertain docs", "Leer a fondo los dudosos")) { appState.startReadingDocuments(pilot: false, deepen: true) }.disabled(isBusy || isPilot)
                }
                let titles = docs.filter { $0.isSelected && !$0.nameEdited && $0.readingState != .tooLarge }.count
                if titles > 0 && appState.settings.smartRenameEnabled {
                    Button(L10n.t("Read titles of selected (\(titles))", "Leer los títulos de los marcados (\(titles))")) { appState.startReadingDocuments(pilot: false, titlesOnly: true) }
                        .disabled(isBusy || isPilot)
                }
            }
        }
        if appState.settings.aiProvider != .none && !isPilot {
            Section(appState.settings.usesLocalModel ? L10n.t("Local AI", "IA local") : L10n.t("External AI", "IA externa")) {
                let low = appState.batchItems.filter { $0.needsReview(appState.settings.aiConfidenceThreshold) }.count
                let marked = appState.batchItems.filter(\.isSelected).count
                Button(L10n.t("Classify low-confidence (\(low))", "Clasificar los dudosos (\(low))")) { Task { await appState.assistLowConfidenceBatchWithAI(includeAllSelected: false) } }
                    .disabled(low == 0 || isBusy)
                Button(L10n.t("Re-classify selected (\(marked))", "Volver a clasificar los marcados (\(marked))")) { Task { await appState.assistLowConfidenceBatchWithAI(includeAllSelected: true) } }
                    .disabled(marked == 0 || isBusy)
            }
        }
        Section(L10n.t("Tools", "Herramientas")) {
            Button(L10n.t("Review uncertain one by one (\(doubtful))", "Decidir los dudosos uno por uno (\(doubtful))")) {
                appState.sendLowConfidenceBatchToReviewQueue(threshold: 0.65)
                tab = .oneByOne
            }
            .disabled(doubtful == 0 || isBusy || isPilot)
            if hasVoiceNotes {
                Button(L10n.t("Organize all voice notes…", "Organizar todos los audios…")) { showVoiceBatch = true }
                    .disabled(!appState.batchScanTruncatedNote.isEmpty || isBusy || isPilot)
            }
            Button(L10n.t("Clean empty audio & duplicates…", "Limpiar audios vacíos y copias…")) { showCleanup = true }.disabled(isBusy || isPilot)
            if appState.batchSourcePath.hasSuffix("Documentos_Sin_Clasificar") && !LocalBatchPlan.entries.isEmpty {
                Button(L10n.t("Prepare reviewed batch", "Preparar el lote revisado")) { appState.prepareLocalBatch() }.disabled(isBusy)
            }
        }
    }

    private var hasVoiceNotes: Bool {
        appState.batchItems.contains { !$0.isDirectory && $0.url.pathExtension.lowercased() == "ogg" }
    }

    // MARK: What is going on

    @ViewBuilder private var strips: some View {
        if case .done(let result) = mover.phase {
            strip("checkmark.circle.fill", result.moved == 1 ? L10n.t("1 file is in its place", "1 ya está en su lugar") : L10n.t("\(result.moved.formatted()) files are in place", "\(result.moved.formatted()) ya están en su lugar")) {
                Button(L10n.t("Undo", "Deshacer")) { Task { await mover.undo(appState, animated: !reduceMotion) } }
                Button(L10n.t("Done", "Listo")) { mover.forgetOutcome(appState) }
            }
        } else if mover.phase == .undoing {
            strip(nil, L10n.t("Returning files to their original folders…", "Devolviendo cada archivo a su carpeta…")) {}
        } else if appState.isRunningAIAssist || appState.isOrganizingBatch {
            let moving = appState.isOrganizingBatch
            strip(nil, appState.batchProgressText,
                  progress: moving ? share(appState.batchMoveCurrentIndex, appState.batchMoveTotalCount)
                                   : share(appState.aiBatchCurrentIndex, appState.aiBatchTotalCount)) {
                Button(L10n.t("Stop", "Detener")) { moving ? appState.cancelBatchMove() : appState.cancelAIAssist() }
            }
        } else if appState.readingDocuments {
            strip(nil, appState.documentProgress.isEmpty ? L10n.t("Reading documents…", "Leyendo documentos…") : appState.documentProgress) {
                Button(L10n.t("Stop", "Detener")) { appState.cancelReadingDocuments() }
            }
        } else if isPilot {
            strip("checklist", L10n.t("Dry run (no moves). \(appState.pilotSummary)", "Prueba sin mover. \(appState.pilotSummary)")) {
                if appState.batchItems.contains(where: { appState.pilotURLs.contains($0.url) && $0.pilotPrediction == nil && $0.features.isDocument }) {
                    Button(L10n.t("Continue", "Continuar")) { appState.startReadingDocuments(pilot: true) }
                }
                Button(L10n.t("Exit dry run", "Salir de la prueba")) { appState.endPilot() }
            }
        } else if tab != .oneByOne, tab != .discard, !appState.isScanningBatch {
            let unread = appState.unreadDocuments
            if unread > 0 {
                strip("doc.text.magnifyingglass", unread == 1
                    ? L10n.t("1 unread document. Reading it helps Ordivo classify it accurately.", "Hay 1 documento sin leer. Al leerlo, Ordivo sabrá a dónde va.")
                    : L10n.t("\(unread.formatted()) unread documents. Reading them helps Ordivo classify them accurately.", "Hay \(unread.formatted()) documentos sin leer. Al leerlos, Ordivo sabrá a dónde van.")) {
                    Button(unread == 1 ? L10n.t("Read it", "Leerlo") : L10n.t("Read all", "Leerlos")) { appState.startReadingDocuments(pilot: false) }
                }
            } else if !appState.batchProgressText.isEmpty {
                strip("info.circle", appState.batchProgressText) { Button(L10n.t("Close", "Cerrar")) { appState.batchProgressText = "" } }
            }
        }
        if !appState.batchScanTruncatedNote.isEmpty {
            Text(appState.batchScanTruncatedNote).font(.system(size: 13)).foregroundStyle(OrdivoTheme.doubt)
        }
    }

    private func share(_ done: Int, _ total: Int) -> Double? { total > 0 ? Double(done) / Double(total) : nil }

    private func strip<Buttons: View>(_ icon: String?, _ text: String, progress: Double? = nil, @ViewBuilder buttons: () -> Buttons) -> some View {
        HStack(spacing: 12) {
            if let icon { Image(systemName: icon).foregroundStyle(look.accent) } else { ProgressView().controlSize(.small) }
            Text(text).font(.system(size: 13.5, weight: .medium)).lineLimit(1).truncationMode(.middle).help(text)
            Spacer(minLength: 8)
            HStack(spacing: 8, content: buttons).buttonStyle(GhostPill()).controlSize(.small)
        }
        .padding(.horizontal, 16)
        .frame(height: 46)
        .background(alignment: .bottomLeading) {
            if let progress {
                GeometryReader { geo in
                    Rectangle().fill(look.accent.opacity(0.26)).frame(width: geo.size.width * progress)
                        .animation(.easeOut(duration: 0.2), value: progress)
                }
            }
        }
        .background(Color.white.opacity(0.07))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // MARK: List

    private var nothingToShow: some View {
        let empty = appState.batchItems.isEmpty
        let title = empty ? L10n.t("Everything is in place", "Todo está en su lugar")
            : tab == .doubts && searchText.isEmpty && category == nil ? L10n.t("Nothing to clarify", "Nada por aclarar")
            : L10n.t("No matching files", "Ningún archivo coincide")
        let detail = empty ? L10n.t("Nothing left to organize in \(appState.sourceName).", "No hay nada por ordenar en \(appState.sourceName).")
            : tab == .doubts && searchText.isEmpty && category == nil ? L10n.t("Every file in this folder already has a destination.", "Todos los archivos de esta carpeta ya tienen destino.")
            : L10n.t("Try another filter.", "Prueba con otro filtro.")
        return EmptyNotice(icon: "checkmark.seal", title: title, detail: detail) {
            if !empty && (tab != .all || !searchText.isEmpty || category != nil) {
                Button(L10n.t("Show all", "Ver todos")) { tab = .all; searchText = ""; category = nil }.buttonStyle(GhostPill())
            }
        }
    }

    private func list(_ visible: [BatchTriageItem], inspected: BatchTriageItem?) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(visible) { item in
                        OrganizeRow(
                            item: item, isInspected: showDetail && item.id == inspected?.id, showsCheck: !isPilot,
                            route: route(of: item),
                            inspect: { inspectedID = item.id; showDetail = true },
                            preview: { QuickLookWindowManager.shared.openPreview(for: item.url) },
                            setChecked: { appState.setBatchChecked(item.id, $0) }
                        )
                        .id(item.id)
                    }
                }
                .padding(.bottom, 8)
            }
            .focusable()
            .focused($listHasKeyboard)
            .focusEffectDisabled()
            .onAppear { listHasKeyboard = true }   // arrows and space work right away
            .onMoveCommand { direction in
                guard let current = visible.firstIndex(where: { $0.id == inspected?.id }) else { return }
                let next = direction == .down ? current + 1 : direction == .up ? current - 1 : current
                guard visible.indices.contains(next) else { return }
                inspectedID = visible[next].id
                proxy.scrollTo(visible[next].id)
            }
            .onKeyPress(.space) {
                guard let inspected else { return .ignored }
                QuickLookWindowManager.shared.openPreview(for: inspected.url)
                return .handled
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func route(of item: BatchTriageItem) -> String {
        var parts = [item.selectedCategory]
        if let sub = item.selectedSubtopic, !sub.isEmpty { parts += sub.split(separator: "/").map(String.init) }
        if appState.preserveRelativeSubfolders && appState.batchScanMode != .shallow && !item.relativeFolder.isEmpty {
            parts += item.relativeFolder.split(separator: "/").map(String.init)
        }
        return parts.joined(separator: " › ")
    }

    /// After confirming one, go to the next that needs an answer.
    private func next(after item: BatchTriageItem, in visible: [BatchTriageItem]) {
        guard let index = visible.firstIndex(where: { $0.id == item.id }) else { return }
        let others = visible[(index + 1)...] + visible[..<index]
        if let next = others.first(where: { !$0.isReadyToMove }) ?? others.first { inspectedID = next.id }
    }
}

private extension ReadingState {
    var friendly: String {
        switch self {
        case .metadata: return L10n.t("Not read yet", "Sin leer todavía")
        case .cloud: return L10n.t("In cloud, not read", "En la nube, sin leer")
        case .reading: return L10n.t("Reading…", "Leyendo…")
        case .ready, .cached: return L10n.t("Read, still needs destination", "Leído, pero falta saber a dónde va")
        case .insufficient: return L10n.t("Too little text to classify", "Tiene muy poco texto para saber a dónde va")
        case .unavailable: return L10n.t("Could not read", "No se pudo leer")
        case .tooLarge: return L10n.t("Too large to read", "Es muy grande para leerlo")
        }
    }
}

// MARK: - Row

private struct OrganizeRow: View {
    let item: BatchTriageItem
    let isInspected: Bool
    let showsCheck: Bool
    let route: String
    let inspect: () -> Void
    let preview: () -> Void
    let setChecked: (Bool) -> Void
    @State private var hovering = false
    @Environment(\.look) private var look

    private var isReady: Bool { item.isReadyToMove }

    private var line: (text: String, color: Color) {
        if item.readingState == .reading { return (L10n.t("Reading…", "Leyendo…"), look.soft) }
        if let audio = item.audioReview { return (audio.label, audio.ready ? look.soft : OrdivoTheme.doubt) }
        if isReady { return (route, look.soft) }
        if item.features.isDocument && !item.features.hasEvidence { return (item.readingState.friendly, OrdivoTheme.doubt) }
        if item.prediction.conflictNote?.isEmpty == false { return (L10n.t("Mixed signals. \(route)?", "Hay señales contrarias. ¿\(route)?"), OrdivoTheme.doubt) }
        return (L10n.t("Move to \(route)?", "¿Irá en \(route)?"), OrdivoTheme.doubt)
    }

    var body: some View {
        HStack(spacing: 13) {
            if showsCheck {
                Toggle(L10n.t("Select \(item.filename)", "Marcar \(item.filename)"), isOn: Binding(get: { item.isSelected }, set: setChecked))
                    .toggleStyle(DotCheck(showsLabel: false))
            }
            Button(action: inspect) {
                HStack(spacing: 13) {
                    thumbnail.frame(width: 38, height: 38)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 7) {
                            Text(item.filename).font(.system(size: 14.5, weight: .medium)).lineLimit(1).truncationMode(.middle)
                            if item.isDevProjectBundle { tag(L10n.t("Project", "Proyecto")) }
                            ForEach(item.features.recognizedPeople.prefix(2), id: \.self) { tag($0) }
                        }
                        HStack(spacing: 6) {
                            Text(line.text).foregroundStyle(line.color).lineLimit(1).truncationMode(.middle)
                            if item.renameEnabled, let name = item.proposedFilename, name != item.filename {
                                Image(systemName: "pencil").foregroundStyle(look.accent).help(L10n.t("Will be renamed to \(name)", "Se llamará \(name)"))
                            }
                        }
                        .font(.system(size: 13))
                    }
                    Spacer(minLength: 8)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isInspected ? .isSelected : [])
            if hovering {
                Button(action: preview) { Image(systemName: "eye").frame(width: 28, height: 28).contentShape(Rectangle()) }
                    .buttonStyle(.plain).foregroundStyle(look.soft)
                    .help(L10n.t("Quick Look (Spacebar)", "Vista rápida (barra espaciadora)")).accessibilityLabel(L10n.t("Quick Look \(item.filename)", "Vista rápida de \(item.filename)"))
            }
            if isReady {
                Image(systemName: item.userOverridden ? "checkmark.circle.fill" : "checkmark")
                    .font(.system(size: 14, weight: .bold)).foregroundStyle(look.accent)
                    .help(item.userOverridden ? L10n.t("Confirmed by you", "Lo confirmaste tú") : L10n.t("Ready to organize (\(Int(item.prediction.confidence * 100))%)", "Listo para ordenar (\(Int(item.prediction.confidence * 100)) %)"))
            } else {
                Image(systemName: "questionmark").font(.system(size: 14, weight: .bold)).foregroundStyle(OrdivoTheme.doubt)
                    .help(L10n.t("Destination needs clarification", "Falta aclarar su destino"))
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 58)
        .background(Color.white.opacity(isInspected ? 0.11 : (hovering ? 0.05 : 0)), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onHover { hovering = $0 }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var thumbnail: some View {
        if item.features.isDocument && item.readingState != .ready {
            Image(systemName: item.readingState == .cloud ? "icloud" : "doc.text")
                .font(.system(size: 20)).foregroundStyle(isReady ? look.soft : OrdivoTheme.doubt)
        } else {
            FileThumbnailView(url: item.url, size: 38)
        }
    }

    private func tag(_ text: String) -> some View {
        Text(text).font(.system(size: 11, weight: .semibold)).foregroundStyle(look.accent)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(look.accent.opacity(0.16), in: Capsule()).fixedSize()
    }
}

// MARK: - Detail

/// Everything about one file: what it is, where it could go, and how to tell Ordivo.
struct FileDetailPane: View {
    let item: BatchTriageItem
    @ObservedObject var appState: AppState
    let confirmed: () -> Void
    @ObservedObject private var voice = VoiceNoteRecorder.shared
    @State private var newFolder = ""
    @State private var addingFolder = false
    @State private var showWhy = false
    @Environment(\.look) private var look

    private var isPilot: Bool { !appState.pilotURLs.isEmpty }

    /// The candidates stay in the same order when the user changes their mind.
    private var candidates: [String] {
        var names = item.prediction.topCandidates.prefix(3).map(\.category)
        if !names.contains(item.selectedCategory) { names.insert(item.selectedCategory, at: 0) }
        return names.filter { name in appState.categories.contains { $0.name == name } || name == item.selectedCategory }
    }

    private var finalPath: String {
        var parts = [appState.settings.destinationRootPath, item.selectedCategory]
        if let sub = item.selectedSubtopic, !sub.isEmpty { parts.append(sub) }
        if appState.preserveRelativeSubfolders && appState.batchScanMode != .shallow && !item.relativeFolder.isEmpty { parts.append(item.relativeFolder) }
        parts.append((item.renameEnabled ? item.proposedFilename : nil) ?? item.filename)
        return parts.joined(separator: "/")
    }

    private var summary: String {
        var parts = [item.isDirectory ? L10n.t("Folder", "Carpeta") : item.features.fileExtension.uppercased(), FeatureExtractor.humanReadableSize(item.fileSize)]
        if let type = item.features.documentType { parts.append(type.displayName) }
        if let scene = item.features.photoScene { parts.append(scene.displayName) }
        if let domain = item.features.sourceDomain { parts.append(L10n.t("from \(domain)", "de \(domain)")) }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(item.filename).font(.system(size: 19, weight: .semibold)).tracking(-0.2).lineLimit(2).truncationMode(.middle)
                            .textSelection(.enabled)
                        Text(summary).font(.system(size: 13)).foregroundStyle(look.soft).lineLimit(2)
                    }
                    preview
                    if item.features.utiGroup == "image" { DetectedFacesInspectorSection(item: item, appState: appState) }
                    destination
                    tell
                    if !item.isDirectory { rename }
                    why
                }
                .padding(20)
            }
            .scrollIndicators(.automatic)
            footer
        }
        .task(id: item.id) {
            newFolder = ""
            addingFolder = false
            await appState.deepInspectBatchItem(itemId: item.id, force: false)
        }
    }

    private var preview: some View {
        Group {
            if item.features.isDocument && (item.readingState == .reading || FeatureExtractor.isCloudDatalessPlaceholder(url: item.url)) {
                VStack(spacing: 10) {
                    Image(systemName: "icloud.and.arrow.down").font(.system(size: 26, weight: .light)).foregroundStyle(look.soft)
                    Text(item.readingState.friendly).font(.system(size: 13)).foregroundStyle(look.soft)
                    if item.readingState != .reading && !isPilot {
                        Button(L10n.t("Download & read", "Descargar y leer")) { Task { await appState.deepInspectBatchItem(itemId: item.id, force: true) } }
                            .buttonStyle(GhostPill()).controlSize(.small).disabled(appState.readingDocuments)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                FilePreviewBodyView(url: item.url)
            }
        }
        .frame(height: 190)
        .background(Color.black.opacity(0.18))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // MARK: Where

    private var destination: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(item.isReadyToMove ? L10n.t("Goes to", "Va a") : L10n.t("Could go to", "Podría ir en")).font(.system(size: 15, weight: .semibold)).padding(.bottom, 2)
            if let conflict = item.prediction.conflictNote, !conflict.isEmpty, !item.userOverridden {
                Text(conflict).font(.system(size: 12.5)).foregroundStyle(OrdivoTheme.doubt).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(candidates, id: \.self) { name in
                let on = name == item.selectedCategory
                let score = item.prediction.topCandidates.first { $0.category == name }?.score
                Button { if !on { appState.updateBatchCategory(itemId: item.id, newCategory: name) } } label: {
                    HStack(spacing: 12) {
                        Image(systemName: on ? "largecircle.fill.circle" : "circle").font(.system(size: 16)).foregroundStyle(on ? look.accent : look.soft)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(on ? ([name] + (item.selectedSubtopic ?? "").split(separator: "/").map(String.init)).joined(separator: " › ") : name)
                                .font(.system(size: 14, weight: .medium)).lineLimit(2).multilineTextAlignment(.leading)
                            Text(on && item.userOverridden
                                ? L10n.t("Chosen by you", "Lo elegiste tú")
                                : name == item.prediction.category
                                    ? L10n.t("Most likely", "Lo más probable")
                                    : L10n.t("Other option", "Otra posibilidad") + ((score ?? 0) >= 0.01 ? ", \(Int((score ?? 0) * 100))%" : ""))
                                .font(.system(size: 12)).foregroundStyle(look.soft)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 13).padding(.vertical, 8).frame(minHeight: 50)
                    .background(Color.white.opacity(on ? 0.05 : 0), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(on ? look.accent : Color.white.opacity(0.14), lineWidth: 1))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
            HStack(spacing: 8) {
                PillMenu(title: item.selectedSubtopic?.isEmpty == false ? L10n.t("Change subfolder", "Cambiar subcarpeta") : L10n.t("Choose subfolder", "Elegir subcarpeta")) {
                    Button(L10n.t("No subfolder", "Sin subcarpeta")) { appState.updateBatchSubtopic(itemId: item.id, newSubtopic: nil) }
                    Divider()
                    ForEach(appState.classifier.subtopics(for: item.selectedCategory), id: \.self) { sub in
                        Button(sub) { appState.updateBatchSubtopic(itemId: item.id, newSubtopic: sub) }
                    }
                    Divider()
                    Button(L10n.t("Create new…", "Crear una nueva…")) { addingFolder = true }
                }
                PillMenu(title: L10n.t("Other folder", "Otra carpeta")) {
                    ForEach(appState.categories) { category in
                        Button(category.name, systemImage: category.icon) { appState.updateBatchCategory(itemId: item.id, newCategory: category.name) }
                    }
                }
            }
            .controlSize(.small)
            if addingFolder {
                HStack(spacing: 8) {
                    TextField(L10n.t("Trips/Milan", "Viajes/Milán"), text: $newFolder).textFieldStyle(.plain).font(.system(size: 13))
                        .padding(.horizontal, 11).frame(height: 32).glassField().onSubmit(addFolder)
                    Button(L10n.t("Create", "Crear"), action: addFolder).buttonStyle(GhostPill()).controlSize(.small)
                        .disabled(newFolder.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }

    private func addFolder() {
        let name = newFolder.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        appState.updateBatchSubtopic(itemId: item.id, newSubtopic: name)
        newFolder = ""
        addingFolder = false
    }

    // MARK: Tell

    private var tell: some View {
        let recording = voice.isListening && voice.activeTargetId == item.id
        return VStack(spacing: 8) {
            Button {
                voice.toggleRecording(for: item.id) { spoken in
                    Task { await appState.assistBatchItemWithAI(itemId: item.id, voiceInstruction: spoken) }
                }
            } label: {
                HStack(spacing: 13) {
                    Image(systemName: recording ? "stop.circle.fill" : "mic.fill").font(.system(size: 19))
                        .foregroundStyle(recording ? OrdivoTheme.doubt : look.accent).frame(width: 26)
                        .symbolEffect(.pulse, isActive: recording)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(recording ? L10n.t("Listening… click to finish", "Te escucho. Toca para terminar") : L10n.t("Describe with voice", "Cuéntale qué es")).font(.system(size: 14, weight: .semibold))
                        Text(L10n.t("Say it in your own words and Ordivo picks the folder & filename", "Dilo con tus palabras y Ordivo elige la carpeta y el nombre")).font(.system(size: 12)).foregroundStyle(look.soft)
                            .multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14).frame(minHeight: 56)
                .background(look.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if appState.settings.aiProvider != .none && !isPilot {
                HStack {
                    Button { Task { await appState.assistBatchItemWithAI(itemId: item.id) } } label: {
                        HStack(spacing: 7) {
                            if appState.isRunningAIAssist { ProgressView().controlSize(.mini) } else { Image(systemName: "sparkles") }
                            Text(appState.settings.usesLocalModel ? L10n.t("Ask local AI", "Preguntar a la IA local") : L10n.t("Ask external AI", "Preguntar a la IA externa"))
                        }
                    }
                    .buttonStyle(GhostPill()).controlSize(.small)
                    .disabled(appState.isRunningAIAssist || appState.readingDocuments || !item.features.hasEvidence)
                    .help(L10n.t("Ask \(appState.activeAIModelName) for folder and filename", "Pide carpeta y nombre a \(appState.activeAIModelName)"))
                    Spacer(minLength: 0)
                }
            }
        }
    }

    private var rename: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: Binding(
                get: { item.renameEnabled },
                set: { appState.updateBatchRename(itemId: item.id, newFilename: item.proposedFilename ?? item.filename, enabled: $0) }
            )) { Text(L10n.t("Rename when moving", "Cambiar el nombre al guardarlo")).font(.system(size: 13.5, weight: .medium)) }
                .toggleStyle(DotCheck())
            if item.renameEnabled {
                HStack(spacing: 8) {
                    TextField(L10n.t("Filename", "Nombre"), text: Binding(
                        get: { item.proposedFilename ?? item.filename },
                        set: { appState.updateBatchRename(itemId: item.id, newFilename: $0, enabled: true) }
                    ))
                    .textFieldStyle(.plain).font(.system(size: 13)).padding(.horizontal, 11).frame(height: 32).glassField()
                    Button { appState.updateBatchRename(itemId: item.id, newFilename: item.filename, enabled: false) } label: {
                        Image(systemName: "arrow.uturn.backward").frame(width: 28, height: 28).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).foregroundStyle(look.soft).help(L10n.t("Keep original filename", "Dejar el nombre original")).accessibilityLabel(L10n.t("Keep original filename", "Dejar el nombre original"))
                }
            }
        }
    }

    // MARK: Why

    private var why: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { withAnimation(.easeInOut(duration: 0.18)) { showWhy.toggle() } } label: {
                HStack(spacing: 6) {
                    Text(L10n.t("Why this suggestion", "Por qué lo sugiere"))
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).rotationEffect(.degrees(showWhy ? 90 : 0))
                }
                .font(.system(size: 13, weight: .medium)).foregroundStyle(look.soft).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if showWhy {
                VStack(alignment: .leading, spacing: 8) {
                    Text(item.prediction.reasons.joined(separator: ". "))
                    if item.features.isDocument { Text(item.scoreSummary).monospacedDigit() }
                    let seen = item.features.visionLabels.prefix(4) + item.features.devSignals.prefix(3)
                    if !seen.isEmpty { Text(L10n.t("Visual/dev cues: \(seen.joined(separator: ", "))", "Se ve: \(seen.joined(separator: ", "))")) }
                    if item.features.faceCount > 0 {
                        Text(item.features.faceCount == 1 ? L10n.t("1 face detected", "Hay 1 cara") : L10n.t("\(item.features.faceCount) faces detected", "Hay \(item.features.faceCount) caras"))
                    }
                    if !item.features.contentTokens.isEmpty {
                        Text(L10n.t("Extracted text: \(item.features.contentTokens.prefix(12).joined(separator: ", "))", "Se lee: \(item.features.contentTokens.prefix(12).joined(separator: ", "))")).lineLimit(3)
                    }
                    Text(finalPath).font(.system(size: 11.5, design: .monospaced)).textSelection(.enabled)
                    if !item.isDirectory && (item.features.isDocument || item.features.utiGroup == "image") {
                        Button(item.features.contentTokens.isEmpty ? L10n.t("Read text", "Leer el texto") : L10n.t("Re-read text", "Volver a leer el texto")) {
                            Task { await appState.deepInspectBatchItem(itemId: item.id, force: true) }
                        }
                        .buttonStyle(GhostPill()).controlSize(.small).disabled(appState.readingDocuments || isPilot)
                    }
                }
                .font(.system(size: 12.5)).foregroundStyle(look.soft).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if isPilot && appState.pilotURLs.contains(item.url) {
                Button(item.validated ? L10n.t("Validated", "Destino validado") : L10n.t("Validate destination", "Validar destino")) { appState.validatePilot(item.id); confirmed() }
                    .buttonStyle(PrimaryPill())
                    .disabled(item.validated || item.pilotPrediction == nil || item.readingState == .reading)
            } else if item.userOverridden {
                Label(L10n.t("Confirmed", "Confirmado"), systemImage: "checkmark.circle.fill").font(.system(size: 14, weight: .semibold)).foregroundStyle(look.accent)
            } else {
                Button {
                    appState.confirmBatchSelection(itemId: item.id)
                    appState.setBatchChecked(item.id, true)
                    confirmed()
                } label: {
                    ViewThatFits(in: .horizontal) { Text(L10n.t("Confirm destination", "Confirmar destino")); Text(L10n.t("Confirm", "Confirmar")) }
                }
                    .buttonStyle(PrimaryPill())
                    .disabled(appState.isOrganizingBatch)
                    .help(L10n.t("Marks ready to organize. Does not move yet", "Queda listo para ordenar. No lo mueve todavía"))
            }
            Spacer(minLength: 0)
            if !item.isDirectory && !isPilot {
                PillMenu(title: "", icon: "trash") { DiscardMenuItems(appState: appState, urls: [item.url]) }
                    .help(L10n.t("Don't need it", "No lo necesito")).accessibilityLabel(L10n.t("Don't need it", "No lo necesito"))
            }
            Button(L10n.t("Preview", "Ver")) { QuickLookWindowManager.shared.openPreview(for: item.url) }.buttonStyle(GhostPill()).help(L10n.t("Quick Look preview", "Ver el archivo en grande"))
                .contextMenu { Button(L10n.t("Open with default app", "Abrir con su app")) { NSWorkspace.shared.open(item.url) } }
        }
        .padding(.horizontal, 20).padding(.vertical, 16)
        .overlay(alignment: .top) { Rectangle().fill(OrdivoTheme.hairline).frame(height: 1) }
    }
}

// MARK: - One by one

/// New downloads and doubtful files, each with its preview and one decision.
struct OneByOneView: View {
    @ObservedObject var appState: AppState
    @ObservedObject private var voice = VoiceNoteRecorder.shared
    @State private var selectedID: UUID?
    @State private var category = ""
    @State private var subtopic: String?
    @State private var name = ""
    @State private var applyName = true
    @State private var remember = false
    @State private var newFolder = ""
    @State private var addingFolder = false
    @State private var isAsking = false
    @Environment(\.look) private var look

    private var current: PendingFileItem? {
        appState.pendingQueue.first { $0.id == selectedID } ?? appState.pendingQueue.first
    }

    var body: some View {
        if let current {
            HStack(alignment: .top, spacing: 20) {
                list(current)
                FilePreviewBodyView(url: current.url)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.black.opacity(0.18))
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                decision(current).frame(width: 340).glass()
            }
            .onAppear { load(current) }
            .onChange(of: current.id) { load(current) }
        } else {
            EmptyNotice(icon: "checkmark.seal", title: L10n.t("Nothing to decide", "Nada por decidir"),
                        detail: L10n.t("When a download arrives that Ordivo isn't sure where to store, it will appear here.", "Cuando llegue una descarga que Ordivo no sepa dónde guardar, aparecerá aquí."))
        }
    }

    private func list(_ current: PendingFileItem) -> some View {
        ScrollView {
            LazyVStack(spacing: 2) {
                ForEach(appState.pendingQueue) { item in
                    Button { selectedID = item.id } label: {
                        HStack(spacing: 11) {
                            FileThumbnailView(url: item.url, size: 34)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.filename).font(.system(size: 13.5, weight: .medium)).lineLimit(1).truncationMode(.middle)
                                Text("¿\(item.prediction.category)?").font(.system(size: 12.5)).foregroundStyle(OrdivoTheme.doubt).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 12).frame(height: 54)
                        .background(Color.white.opacity(item.id == current.id ? 0.11 : 0), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .frame(width: 250)
        .padding(.leading, -12)
    }

    private func decision(_ item: PendingFileItem) -> some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(item.filename).font(.system(size: 18, weight: .semibold)).lineLimit(3).truncationMode(.middle)
                        Text("\(FeatureExtractor.humanReadableSize(item.features.fileSize)) · \(item.prediction.reasons.joined(separator: ". "))")
                            .font(.system(size: 12.5)).foregroundStyle(look.soft).lineLimit(4)
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        Text(L10n.t("Where does it go?", "¿A dónde va?")).font(.system(size: 15, weight: .semibold))
                        Picker(L10n.t("Folder", "Carpeta"), selection: Binding(get: { category }, set: { choose($0, for: item) })) {
                            ForEach(appState.categories) { Text($0.name).tag($0.name) }
                        }
                        Picker(L10n.t("Subfolder", "Subcarpeta"), selection: Binding(get: { subtopic ?? "" }, set: { subtopic = $0.isEmpty ? nil : $0 })) {
                            Text(L10n.t("None", "Ninguna")).tag("")
                            ForEach(folders, id: \.self) { Text($0).tag($0) }
                        }
                        if addingFolder {
                            HStack(spacing: 8) {
                                TextField(L10n.t("Trips/Milan", "Viajes/Milán"), text: $newFolder).textFieldStyle(.plain).font(.system(size: 13))
                                    .padding(.horizontal, 11).frame(height: 32).glassField().onSubmit(addFolder)
                                Button(L10n.t("Create", "Crear"), action: addFolder).buttonStyle(GhostPill()).controlSize(.small)
                                    .disabled(newFolder.trimmingCharacters(in: .whitespaces).isEmpty)
                            }
                        } else {
                            Button(L10n.t("Create subfolder", "Crear una subcarpeta")) { addingFolder = true }.buttonStyle(GhostPill()).controlSize(.small)
                        }
                    }
                    if !item.features.isDirectory {
                        VStack(alignment: .leading, spacing: 8) {
                            Toggle(isOn: $applyName) { Text(L10n.t("Rename file", "Cambiar el nombre")).font(.system(size: 13.5, weight: .medium)) }.toggleStyle(DotCheck())
                            if applyName {
                                TextField(L10n.t("Filename", "Nombre"), text: $name).textFieldStyle(.plain).font(.system(size: 13))
                                    .padding(.horizontal, 11).frame(height: 32).glassField()
                            }
                        }
                    }
                    Toggle(isOn: $remember) { Text(L10n.t("Always apply to similar files", "Hacer siempre lo mismo con archivos parecidos")).font(.system(size: 13)) }.toggleStyle(DotCheck())
                    helpers(item)
                }
                .padding(20)
            }
            HStack(spacing: 10) {
                Button(L10n.t("Save", "Guardar")) { save(item) }.buttonStyle(PrimaryPill()).keyboardShortcut(.return, modifiers: .command)
                    .help(L10n.t("Moves the file there (⌘↩)", "Lo mueve a esa carpeta (⌘↩)"))
                Spacer(minLength: 0)
                if !item.features.isDirectory {
                    PillMenu(title: "", icon: "trash") { DiscardMenuItems(appState: appState, urls: [item.url]) }
                        .help(L10n.t("Don't need it", "No lo necesito")).accessibilityLabel(L10n.t("Don't need it", "No lo necesito"))
                }
                Button(L10n.t("Leave it there", "Dejarlo donde está")) { appState.dismissPendingItem(item, removeFromQueue: true); selectedID = nil }.buttonStyle(GhostPill())
            }
            .padding(.horizontal, 20).padding(.vertical, 16)
            .overlay(alignment: .top) { Rectangle().fill(OrdivoTheme.hairline).frame(height: 1) }
        }
    }

    private func helpers(_ item: PendingFileItem) -> some View {
        let recording = voice.isListening && voice.activeTargetId == item.id
        return HStack(spacing: 8) {
            Button { voice.toggleRecording(for: item.id) { ask(item, spoken: $0) } } label: {
                Label(recording ? L10n.t("Finish", "Terminar") : L10n.t("Describe with voice", "Cuéntale qué es"), systemImage: recording ? "stop.circle.fill" : "mic.fill")
            }
            .buttonStyle(GhostPill(tint: recording ? OrdivoTheme.doubt : nil))
            if appState.settings.aiProvider != .none {
                Button { ask(item, spoken: nil) } label: {
                    HStack(spacing: 6) {
                        if isAsking { ProgressView().controlSize(.mini) } else { Image(systemName: "sparkles") }
                        Text(L10n.t("Ask AI", "Preguntar a la IA"))
                    }
                }
                .buttonStyle(GhostPill()).disabled(isAsking)
            }
        }
        .controlSize(.small)
    }

    private var folders: [String] {
        var list = appState.classifier.subtopics(for: category)
        if let subtopic, !list.contains(subtopic) { list.append(subtopic) }
        return list
    }

    /// Only a choice of the user changes the subfolder; loading a file keeps the one Ordivo proposed.
    private func choose(_ name: String, for item: PendingFileItem) {
        category = name
        subtopic = name == item.prediction.category ? item.prediction.subtopic
            : appState.classifier.predictSubtopic(features: item.features, inCategory: name)
    }

    private func load(_ item: PendingFileItem) {
        category = item.prediction.category
        subtopic = item.prediction.subtopic
        if let suggested = item.prediction.suggestedFilename, !suggested.isEmpty {
            name = suggested
            applyName = appState.settings.smartRenameEnabled
        } else {
            name = item.filename
            applyName = false
        }
        remember = false
        addingFolder = false
        newFolder = ""
    }

    private func save(_ item: PendingFileItem) {
        let clean = name.trimmingCharacters(in: .whitespaces)
        appState.classifyPendingItem(item, chosenCategory: category, chosenSubtopic: subtopic,
                                     chosenFilename: applyName && !clean.isEmpty ? name : nil, alwaysRememberSimilar: remember)
        selectedID = nil
    }

    private func addFolder() {
        let clean = newFolder.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        appState.addSubtopic(name: clean, toCategory: category)
        subtopic = clean
        newFolder = ""
        addingFolder = false
    }

    private func ask(_ item: PendingFileItem, spoken: String?) {
        isAsking = true
        Task {
            if let updated = await appState.reinforcePendingWithAI(item, voiceInstruction: spoken) { load(updated) }
            isAsking = false
        }
    }
}
