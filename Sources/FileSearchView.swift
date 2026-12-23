import SwiftUI
import AppKit

// MARK: - State

/// Keeps the list of organized files in memory and searches it off the main thread.
@MainActor
final class FileSearchModel: ObservableObject {
    enum Status: Equatable { case reading(Int), ready, diskMissing, folderMissing }

    static let pageSize = 300

    @Published var query = "" { didSet { if query != oldValue { search() } } }
    @Published var filter = SearchFilter() { didSet { if filter != oldValue { search() } } }
    /// Also look at the text of the documents (Spotlight).
    @Published var includesText = false { didSet { if includesText != oldValue { search() } } }
    @Published var visibleCount = FileSearchModel.pageSize
    @Published var focusRequest = 0

    @Published private(set) var status = Status.reading(0)
    @Published private(set) var index: FileSearchIndex?
    @Published private(set) var people: [String] = []
    @Published private(set) var hits: [SearchHit] = []
    /// Changes with every new search, so its results start at the top of a fresh list.
    @Published private(set) var resultsID = 0
    @Published private(set) var isRefreshing = false
    @Published private(set) var isSearchingText = false
    @Published private(set) var textUnavailable = false

    private var rootPath = ""
    private var scan: Task<Void, Never>?
    private var searching: Task<Void, Never>?
    /// Spotlight answers for the words already asked; cleared with every new list of files.
    private var textCache: [String: Set<String>] = [:]

    /// Reads the disk again. The previous list stays usable meanwhile.
    func refresh(rootPath: String, structure: [String], people names: [String], delay: Duration = .zero) {
        if rootPath != self.rootPath { forget(); self.rootPath = rootPath }
        scan?.cancel()
        isRefreshing = true
        if index == nil { status = .reading(0) }
        let report: @Sendable (Int) -> Void = { [weak self] count in
            Task { @MainActor in
                if case .reading = self?.status { self?.status = .reading(count) }
            }
        }
        scan = Task {
            if delay > .zero { try? await Task.sleep(for: delay) }
            guard !Task.isCancelled else { return }
            do {
                let found = try await Self.read(rootPath: rootPath, structure: structure, progress: report)
                let present = await Self.people(names, in: found)
                let first = index == nil ? await Self.find(query, filter, in: found, textHits: [:]) : hits
                guard !Task.isCancelled else { return }
                hits = first   // before "ready", or the screen would say for a moment that there is nothing
                index = found
                people = present
                textCache = [:]
                status = .ready
                if let year = filter.year, !found.years.contains(year) { filter.year = nil }
                if let kind = filter.kind, !found.kinds.contains(kind) { filter.kind = nil }
                if let person = filter.person, !present.contains(person) { filter.person = nil }
                isRefreshing = false
                search(keepingPage: true)
            } catch let problem as FileSearchScanner.Problem {
                guard !Task.isCancelled else { return }
                forget()
                status = problem == .diskMissing ? .diskMissing : .folderMissing
                isRefreshing = false
            } catch {}   // replaced by a newer reading
        }
    }

    /// Opening the search again soon does not need another reading.
    func isOlder(than seconds: TimeInterval) -> Bool {
        guard let index else { return !isRefreshing }
        return Date().timeIntervalSince(index.built) > seconds
    }

    func clearFilters() { filter = SearchFilter() }

    private func forget() {
        searching?.cancel()
        index = nil
        hits = []
        people = []
        textCache = [:]
        isSearchingText = false
    }

    private func search(keepingPage: Bool = false) {
        searching?.cancel()
        isSearchingText = false
        guard let index else { return }
        let query = query, filter = filter, rootPath = rootPath
        searching = Task {
            if !keepingPage { try? await Task.sleep(for: .milliseconds(90)) }   // still typing
            guard !Task.isCancelled else { return }
            let words = includesText ? SearchText.words(query).filter { $0.count > 1 } : []
            let known = words.allSatisfy { textCache[$0] != nil }
            // Names first: they are instant. The text of the documents joins when Spotlight answers.
            let first = await Self.find(query, filter, in: index, textHits: known ? textCache : [:])
            guard !Task.isCancelled else { return }
            hits = first
            if !keepingPage { visibleCount = Self.pageSize; resultsID += 1 }
            guard !words.isEmpty, !known else { return }

            isSearchingText = true
            let missing = words.filter { textCache[$0] == nil }
            let answer = await Self.text(missing, rootPath: rootPath)
            guard !Task.isCancelled else { return }
            textCache.merge(answer.hits) { $1 }
            textUnavailable = !answer.available
            let full = await Self.find(query, filter, in: index, textHits: textCache)
            guard !Task.isCancelled else { return }
            hits = full   // same list: whoever is already moving through it keeps the place and the keyboard
            isSearchingText = false
        }
    }

    // `nonisolated async`: these run outside the main thread and stop when their task is cancelled.

    private nonisolated static func read(rootPath: String, structure: [String],
                                         progress: @escaping @Sendable (Int) -> Void) async throws -> FileSearchIndex {
        try FileSearchScanner.scan(rootPath: rootPath, structure: structure, progress: progress)
    }

    private nonisolated static func people(_ names: [String], in index: FileSearchIndex) async -> [String] {
        index.people(among: names)
    }

    private nonisolated static func find(_ query: String, _ filter: SearchFilter, in index: FileSearchIndex,
                                         textHits: [String: Set<String>]) async -> [SearchHit] {
        index.search(query, filter: filter, textHits: textHits)
    }

    private nonisolated static func text(_ words: [String], rootPath: String) async -> (hits: [String: Set<String>], available: Bool) {
        let hits = DocumentTextSearch.hits(words: words, rootPath: rootPath)
        let available = hits.values.contains { !$0.isEmpty } || DocumentTextSearch.isAvailable(rootPath: rootPath)
        return (hits, available)
    }
}

// MARK: - Screen

struct FileSearchView: View {
    @ObservedObject var appState: AppState
    @ObservedObject var model: FileSearchModel
    @State private var selection: String?
    @FocusState private var focus: Field?
    @Environment(\.look) private var look

    private enum Field { case query, results }

    private var diskName: String {
        appState.organizer.destinationVolumeName(rootPath: appState.settings.destinationRootPath)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header.padding(.horizontal, 36).padding(.top, 34).padding(.bottom, 14)
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear {
            focus = .query
            if model.isOlder(than: 20) { refresh() }
        }
        .onChange(of: model.focusRequest) { focus = .query }
        .onChange(of: appState.isDestinationMounted) { refresh() }
        .onChange(of: appState.settings.destinationRootPath) { refresh() }
        // Files that Ordivo moves while the search is open. A batch moves many: wait for a pause.
        .onChange(of: appState.moveHistory.first?.id) { refresh(delay: .seconds(1)) }
        .onChange(of: appState.totalUndos) { refresh(delay: .seconds(1)) }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if model.isOlder(than: 60) { refresh() }
        }
    }

    private func refresh(delay: Duration = .zero) {
        let structure = appState.categories.flatMap { category in
            [category.name] + category.subtopics.map { "\(category.name)/\($0)" }
        }
        model.refresh(rootPath: appState.settings.destinationRootPath, structure: structure,
                      people: appState.peopleProfiles.map(\.name), delay: delay)
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 16) {
            ScreenHeader(title: L10n.t("Search Files", "Buscar archivos"), subtitle: subtitle) {
                if model.isRefreshing { ProgressView().controlSize(.small) }
                Button(L10n.t("Refresh", "Actualizar")) { refresh() }
                    .buttonStyle(GhostPill())
                    .disabled(model.isRefreshing)
                    .help(L10n.t("Rescan destination drive", "Volver a leer el disco"))
            }

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(look.accent)
                TextField(L10n.t("Name, folder, person, type, or date…", "Nombre, carpeta, persona, tipo o fecha…"), text: $model.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 20))
                    .focused($focus, equals: .query)
                    .onSubmit(goToResults)
                    .onKeyPress(.downArrow) { goToResults(); return .handled }
                    .accessibilityLabel(L10n.t("Search organized files", "Buscar archivos organizados"))
                if model.isSearchingText { ProgressView().controlSize(.small) }
                if !model.query.isEmpty {
                    Button { model.query = ""; focus = .query } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain)
                        .foregroundColor(.secondary)
                        .accessibilityLabel(L10n.t("Clear search", "Borrar búsqueda"))
                }
            }
            .padding(.horizontal, 20)
            .frame(height: 58)
            .background(Color.black.opacity(0.20), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(focus == .query ? look.accent.opacity(0.8) : Color.white.opacity(0.18), lineWidth: focus == .query ? 1.5 : 1))

            HStack(spacing: 12) {
                Picker(L10n.t("Type", "Tipo"), selection: $model.filter.kind) {
                    Text(L10n.t("All", "Todos")).tag(SearchKind?.none)
                    ForEach(model.index?.kinds ?? []) { Text($0.localizedName).tag(Optional($0)) }
                }
                Picker(L10n.t("Year", "Año"), selection: $model.filter.year) {
                    Text(L10n.t("All", "Todos")).tag(Int?.none)
                    ForEach(model.index?.years ?? [], id: \.self) { Text(String($0)).tag(Optional($0)) }
                }
                if !model.people.isEmpty {
                    Picker(L10n.t("Person", "Persona"), selection: $model.filter.person) {
                        Text(L10n.t("All", "Todas")).tag(String?.none)
                        ForEach(model.people, id: \.self) { Text($0).tag(Optional($0)) }
                    }
                }
                if !model.filter.isEmpty {
                    Button(L10n.t("Clear filters", "Quitar filtros")) { model.clearFilters() }
                        .buttonStyle(.link)
                }
                Spacer(minLength: 0)
                Toggle(L10n.t("Search inside documents", "Buscar dentro de los documentos"), isOn: $model.includesText)
                    .toggleStyle(DotCheck())
                    .help(L10n.t("Uses macOS Spotlight text index (PDF, Word, notes…). Unindexed scans won't match.", "Usa el texto que macOS ya tiene indexado (PDF, Word, notas…). Un documento escaneado sin texto no aparece."))
            }
            .pickerStyle(.menu)
            .font(.system(size: 13))
            .fixedSize(horizontal: false, vertical: true)
            .disabled(model.index == nil)

            if model.includesText && model.textUnavailable {
                Label(L10n.t("macOS has no Spotlight index for “\(diskName)”, searching by filename and folder only.", "macOS no tiene un índice de texto de «\(diskName)», así que solo se busca por nombre y carpeta."),
                      systemImage: "exclamationmark.triangle")
                    .font(.system(size: 11))
                    .foregroundColor(.orange)
            }
        }
    }

    private var subtitle: String {
        switch model.status {
        case .reading: return L10n.t("Reading files on “\(diskName)”…", "Leyendo los archivos de «\(diskName)»…")
        case .diskMissing: return L10n.t("“\(diskName)” is disconnected", "«\(diskName)» no está conectado")
        case .folderMissing: return L10n.t("Organized folder not found", "No se encontró la carpeta de archivos organizados")
        case .ready:
            let total = model.index?.files.count ?? 0
            guard !model.query.isEmpty || !model.filter.isEmpty else {
                return L10n.t("\(total.formatted()) organized files on “\(diskName)”", "\(total.formatted()) archivos organizados en «\(diskName)»")
            }
            let found = model.hits.count
            return L10n.t(
                "\(found.formatted()) \(found == 1 ? "result" : "results") of \(total.formatted()) files",
                "\(found.formatted()) \(found == 1 ? "resultado" : "resultados") de \(total.formatted()) archivos"
            )
        }
    }

    // MARK: Results

    @ViewBuilder private var content: some View {
        switch model.status {
        case .reading(let count):
            VStack(spacing: 10) {
                ProgressView()
                Text(count == 0 ? L10n.t("Scanning drive…", "Leyendo el disco…") : L10n.t("Scanning drive… \(count.formatted()) files", "Leyendo el disco… \(count.formatted()) archivos"))
                    .foregroundColor(.secondary)
            }
        case .diskMissing:
            notice("externaldrive.badge.exclamationmark", L10n.t("“\(diskName)” is disconnected", "«\(diskName)» no está conectado"),
                   L10n.t("Your organized files live there. Connect the drive and search activates automatically.", "Ahí están tus archivos organizados. Conecta el disco y la búsqueda se activará sola."), tint: .orange)
        case .folderMissing:
            notice("folder.badge.questionmark", L10n.t("Organized folder not found", "No se encontró la carpeta de archivos organizados"),
                   L10n.t("Ordivo looks in \(appState.settings.destinationRootPath). You can change it in Settings › Disk & Cloud.", "Ordivo la busca en \(appState.settings.destinationRootPath). Puedes cambiarla en «Ajustes › Disco y nube»."), tint: .orange)
        case .ready where model.hits.isEmpty && model.index?.files.isEmpty == true:
            notice("tray", L10n.t("No organized files yet", "Aún no hay archivos organizados"), L10n.t("Once Ordivo moves files to “\(diskName)”, you can search them here.", "Cuando Ordivo mueva archivos a «\(diskName)», podrás buscarlos aquí."))
        case .ready where model.hits.isEmpty && model.isSearchingText:
            VStack(spacing: 10) {
                ProgressView()
                Text(L10n.t("Searching inside documents…", "Buscando dentro de los documentos…")).foregroundColor(.secondary)
            }
        case .ready where model.hits.isEmpty:
            noResults
        case .ready:
            results
        }
    }

    private var results: some View {
        List(selection: $selection) {
            ForEach(model.hits.prefix(model.visibleCount)) { hit in
                SearchResultRow(hit: hit, people: model.people, open: { open(hit.file) }, reveal: { reveal(hit.file) },
                                preview: { preview(hit.file) })
                    .tag(hit.id)
                    .listRowBackground(Color.clear)
                    .listRowSeparatorTint(OrdivoTheme.hairline)
            }
            if model.hits.count > model.visibleCount {
                HStack {
                    Spacer()
                    Button(L10n.t("Show more (\((model.hits.count - model.visibleCount).formatted()) remaining)", "Mostrar más (quedan \((model.hits.count - model.visibleCount).formatted()))")) {
                        model.visibleCount += FileSearchModel.pageSize
                    }
                    Spacer()
                }
                .padding(.vertical, 6)
            }
        }
        .listStyle(.inset)
        .scrollContentBackground(.hidden)
        .padding(.horizontal, 20)
        .id(model.resultsID)
        .focused($focus, equals: .results)
        .contextMenu(forSelectionType: String.self) { ids in
            if let file = file(ids.first) {
                Button(L10n.t("Open", "Abrir")) { open(file) }
                Button(L10n.t("Show in Finder", "Mostrar en Finder")) { reveal(file) }
                Button(L10n.t("Quick Look", "Vista rápida")) { preview(file) }
                Divider()
                Button(L10n.t("Copy path", "Copiar ruta")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(file.path, forType: .string)
                }
            }
        } primaryAction: { ids in   // double click or Return
            if let file = file(ids.first) { open(file) }
        }
        .onKeyPress(.space) {
            guard let file = file(selection) else { return .ignored }
            preview(file)
            return .handled
        }
    }

    private var noResults: some View {
        VStack(spacing: 12) {
            notice("magnifyingglass", model.query.isEmpty ? L10n.t("No files match these filters", "Ningún archivo tiene esos filtros") : L10n.t("No matches for “\(model.query)”", "Nada coincide con «\(model.query)»"),
                   L10n.t("Try fewer words or another part of the filename.", "Prueba con menos palabras o con otra parte del nombre."))
            HStack(spacing: 10) {
                if !model.filter.isEmpty { Button(L10n.t("Clear filters", "Quitar filtros")) { model.clearFilters() } }
                if !model.includesText && !model.query.isEmpty {
                    Button(L10n.t("Search inside documents", "Buscar dentro de los documentos")) { model.includesText = true }
                }
            }
            .buttonStyle(GhostPill())
        }
    }

    private func notice(_ icon: String, _ title: String, _ detail: String, tint: Color = .secondary) -> some View {
        VStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 44, weight: .light)).foregroundStyle(tint == .secondary ? look.accent : tint).padding(.bottom, 6)
            Text(title).font(.system(size: 22, weight: .semibold)).multilineTextAlignment(.center)
            Text(detail).font(.system(size: 14)).foregroundStyle(look.soft).multilineTextAlignment(.center).frame(maxWidth: 460)
        }
        .padding(24)
    }

    // MARK: Actions

    private func goToResults() {
        guard let first = model.hits.first else { return }
        if file(selection) == nil { selection = first.id }
        focus = .results
    }

    private func file(_ id: String?) -> SearchFile? {
        guard let id else { return nil }
        return model.hits.prefix(model.visibleCount).first { $0.id == id }?.file
    }

    private func open(_ file: SearchFile) {
        guard stillThere(file) else { return }
        if !NSWorkspace.shared.open(file.url) {
            appState.statusBanner = L10n.t("No app available to open “\(file.name)”. Try Show in Finder.", "No hay una app para abrir «\(file.name)». Puedes verlo en Finder.")
        }
    }

    private func reveal(_ file: SearchFile) {
        if stillThere(file) { NSWorkspace.shared.activateFileViewerSelecting([file.url]) }
    }

    private func preview(_ file: SearchFile) {
        if stillThere(file) { QuickLookWindowManager.shared.openPreview(for: file.url) }
    }

    /// The list is a photo of the disk: the file may have been moved or renamed since.
    private func stillThere(_ file: SearchFile) -> Bool {
        if FileManager.default.fileExists(atPath: file.path) { return true }
        appState.refreshDriveStatus()
        if appState.isDestinationMounted {
            appState.statusBanner = L10n.t("“\(file.name)” is no longer in that folder. Refreshing…", "«\(file.name)» ya no está en esa carpeta. Actualizando la lista…")
        }
        refresh()
        return false
    }
}

struct SearchResultRow: View {
    let hit: SearchHit
    let people: [String]
    let open: () -> Void
    let reveal: () -> Void
    let preview: () -> Void

    private var file: SearchFile { hit.file }
    @Environment(\.look) private var look

    private var details: String {
        [file.date?.display, file.size.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) }]
            .compactMap { $0 }.joined(separator: " · ")
    }

    var body: some View {
        HStack(spacing: 10) {
            thumbnail.frame(width: 38, height: 38)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(file.name)
                        .font(.system(size: 14.5, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(file.name)
                    if file.kind == .project { badge(L10n.t("Project", "Proyecto"), .indigo) }
                    if hit.onlyInText { badge(L10n.t("In text", "En el texto"), .teal) }
                    ForEach(people.filter { file.shows(person: SearchText.fold($0)) }, id: \.self) { badge($0, .pink) }
                }
                Text(file.folders.isEmpty ? L10n.t("Root folder", "Carpeta principal") : file.folders.joined(separator: " › "))
                    .font(.system(size: 13))
                    .foregroundStyle(look.soft)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(file.path)
            }

            Spacer(minLength: 8)

            Text(details)
                .font(.system(size: 13))
                .monospacedDigit()
                .foregroundStyle(look.soft)
                .fixedSize()

            Button(action: preview) { Image(systemName: "eye") }
                .buttonStyle(.borderless)
                .help(L10n.t("Quick Look (Spacebar)", "Vista rápida (barra espaciadora)"))
                .accessibilityLabel(L10n.t("Quick Look \(file.name)", "Vista rápida de \(file.name)"))
            Button("Finder", action: reveal)
                .help(L10n.t("Show in Finder", "Mostrar en Finder"))
            Button(L10n.t("Open", "Abrir"), action: open)
                .help(L10n.t("Open (Return or double-click)", "Abrir (Intro o doble clic)"))
        }
        .buttonStyle(GhostPill())
        .controlSize(.small)
        .padding(.vertical, 6)
    }

    /// A cloud placeholder shows its icon: a thumbnail would download the file.
    @ViewBuilder private var thumbnail: some View {
        if file.kind == .project || FeatureExtractor.isCloudDatalessPlaceholder(url: file.url) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: file.path)).resizable().aspectRatio(contentMode: .fit)
        } else {
            FileThumbnailView(url: file.url, size: 38)
        }
    }

    private func badge(_ text: String, _ color: Color) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(color.opacity(0.2), in: Capsule())
            .foregroundColor(color)
            .fixedSize()
    }
}
