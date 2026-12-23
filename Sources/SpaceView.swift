import SwiftUI
import AppKit

struct SpaceView: View {
    @ObservedObject var appState: AppState
    @State private var open: Set<String> = []
    @State private var confirmClean = false
    @State private var confirmUnify = false
    @State private var showCopies = false
    @Environment(\.look) private var look

    private static let colors = ["B7A3FF", "7FD8F0", "FFA48A", "FFCB7D", "8CE0B0", "F29BC7", "8C94B8"].map { Color(hex: $0) }

    private struct Group: Identifiable {
        let name: String
        let items: [CacheCleanupItem]
        let color: Color
        var id: String { name }
        var bytes: Int64 { items.reduce(0) { $0 + $1.sizeBytes } }
        var marked: Int64 { items.filter(\.isSelected).reduce(0) { $0 + $1.sizeBytes } }
        var needsCare: Bool { items.contains { $0.safety == .review } }
    }

    private var groups: [Group] {
        Dictionary(grouping: appState.cacheItems, by: \.category)
            .map { ($0.key, $0.value.sorted { $0.sizeBytes > $1.sizeBytes }) }
            .sorted { a, b in a.1.reduce(Int64(0)) { $0 + $1.sizeBytes } > b.1.reduce(Int64(0)) { $0 + $1.sizeBytes } }
            .enumerated().map { Group(name: $1.0, items: $1.1, color: Self.colors[$0 % Self.colors.count]) }
    }
    private var marked: [CacheCleanupItem] { appState.cacheItems.filter(\.isSelected) }
    private var markedBytes: Int64 { marked.reduce(0) { $0 + $1.sizeBytes } }

    var body: some View {
        let groups = groups
        GeometryReader { geo in
            if appState.isScanningCaches {
                EmptyNotice(title: L10n.t("Scanning space…", "Buscando espacio…"), detail: L10n.t("Ordivo measures build caches and downloads macOS can safely recreate.", "Ordivo mide compilaciones y descargas que tu Mac puede volver a crear."))
            } else if groups.isEmpty {
                ScrollView {
                    VStack(spacing: 20) {
                        EmptyNotice(icon: "leaf", title: L10n.t("Nothing to clean", "No hay nada que limpiar"),
                                    detail: appState.cacheStatusMessage.isEmpty ? L10n.t("No reclaimable caches found on your Mac.", "Tu Mac no tiene cachés que ocupen espacio.") : appState.cacheStatusMessage) {
                            Button(L10n.t("Scan again", "Volver a buscar")) { appState.scanCaches() }.buttonStyle(GhostPill())
                        }
                        copies
                    }
                    .frame(maxWidth: 820).frame(minHeight: geo.size.height - 60)
                    .frame(maxWidth: .infinity).padding(36)
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 28) {
                        cleaning(groups)
                        copies
                    }
                    .frame(maxWidth: 820)
                    .frame(minHeight: max(0, geo.size.height - 76))
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 40).padding(.vertical, 38)
                }
            }
        }
        .onAppear { if appState.cacheItems.isEmpty && !appState.isScanningCaches { appState.scanCaches() } }
        .alert(L10n.t("Move \(markedBytes.asFileSize) to Trash?", "¿Enviar \(markedBytes.asFileSize) a la Papelera?"), isPresented: $confirmClean) {
            Button(L10n.t("Cancel", "Cancelar"), role: .cancel) {}
            Button(L10n.t("Move to Trash", "Enviar a la Papelera"), role: .destructive) { appState.cleanSelectedCaches() }
        } message: {
            Text(L10n.t("\(marked.count) folders macOS can safely recreate. Space is freed when you empty Trash.", "Son \(marked.count) carpetas que tu Mac puede volver a crear. El espacio queda libre cuando vacíes la Papelera."))
        }
        .alert(L10n.t("Unify identical copies?", "¿Unificar las copias idénticas?"), isPresented: $confirmUnify) {
            Button(L10n.t("Cancel", "Cancelar"), role: .cancel) {}
            Button(L10n.t("Move duplicates to Trash", "Enviar las copias a la Papelera"), role: .destructive) { appState.unifySelectedDuplicates() }
        } message: {
            Text(L10n.t("One file from each group is kept. Only byte-identical duplicates move to Trash.", "Se conserva un archivo de cada grupo. Solo van a la Papelera las copias idénticas byte por byte."))
        }
    }

    // MARK: Caches

    private func cleaning(_ groups: [Group]) -> some View {
        let total = appState.cacheItems.reduce(Int64(0)) { $0 + $1.sizeBytes }
        return VStack(alignment: .leading, spacing: 0) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 16) { headline(total) }
                VStack(alignment: .leading, spacing: 4) { headline(total) }
            }
            GeometryReader { geo in
                HStack(spacing: 4) {
                    ForEach(groups) { group in
                        Rectangle().fill(group.color.opacity(group.marked > 0 ? 1 : 0.32))
                            .frame(width: max(5, (geo.size.width - CGFloat(groups.count - 1) * 4) * CGFloat(Double(group.bytes) / Double(max(1, total)))))
                            .help("\(group.name), \(group.bytes.asFileSize)")
                    }
                }
            }
            .frame(height: 22)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .padding(.top, 26).padding(.bottom, 16)
            .accessibilityElement()
            .accessibilityLabel(groups.map { "\($0.name) \($0.bytes.asFileSize)" }.joined(separator: ", "))

            ForEach(groups) { group in row(group) }

            HStack(spacing: 18) {
                Button(markedBytes > 0 ? L10n.t("Clean \(markedBytes.asFileSize)", "Limpiar \(markedBytes.asFileSize)") : L10n.t("Clean", "Limpiar")) { confirmClean = true }
                    .buttonStyle(PrimaryPill(big: true))
                    .disabled(marked.isEmpty || appState.isCleaningCaches)
                Text(L10n.t("Everything moves to Trash first. Ordivo never touches your code, projects, or .env files.", "Todo pasa primero por la Papelera. Ordivo no toca tu código, tus proyectos ni tus archivos .env."))
                    .font(.system(size: 14)).foregroundStyle(look.soft).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button(L10n.t("Scan again", "Volver a buscar")) { appState.scanCaches() }.buttonStyle(GhostPill()).disabled(appState.isCleaningCaches)
            }
            .padding(.top, 24)
            .overlay(alignment: .top) { Rectangle().fill(OrdivoTheme.hairline).frame(height: 1) }
            if appState.isCleaningCaches {
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text(L10n.t("Moving to Trash…", "Enviando a la Papelera…")) }
                    .font(.system(size: 13)).foregroundStyle(look.soft).padding(.top, 14)
            }
        }
    }

    @ViewBuilder private func headline(_ total: Int64) -> some View {
        Text(total.asFileSize).font(.system(size: 92, weight: .bold)).tracking(-3.5).lineLimit(1).fixedSize()
            .contentTransition(.numericText())
            .accessibilityAddTraits(.isHeader)
        Text(L10n.t("reclaimable", "que puedes recuperar")).font(.system(size: 24, weight: .medium)).tracking(-0.3).foregroundStyle(look.soft).fixedSize()
    }

    private func row(_ group: Group) -> some View {
        let all = group.items.allSatisfy(\.isSelected)
        let isOpen = open.contains(group.name)
        return VStack(spacing: 0) {
            HStack(spacing: 15) {
                Toggle(group.name, isOn: Binding(get: { all }, set: { mark(group.items.map(\.id), $0) })).toggleStyle(DotCheck(showsLabel: false))
                Button { withAnimation(.easeInOut(duration: 0.18)) { if isOpen { open.remove(group.name) } else { open.insert(group.name) } } } label: {
                    HStack(spacing: 15) {
                        RoundedRectangle(cornerRadius: 3).fill(group.color).frame(width: 10, height: 10)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(group.name).font(.system(size: 16, weight: .medium))
                            Text(group.needsCare
                                ? L10n.t("Dependencies from inactive projects. Review before cleaning", "Dependencias de proyectos sin uso reciente. Revísalas antes")
                                : (group.items.count == 1 ? group.items[0].subtitle : L10n.t("\(group.items.count) regenerable folders", "\(group.items.count) carpetas que se vuelven a crear solas")))
                                .font(.system(size: 13.5)).foregroundStyle(group.needsCare ? OrdivoTheme.doubt : look.soft).lineLimit(1)
                        }
                        Spacer(minLength: 12)
                        Text(group.bytes.asFileSize).font(.system(size: 16, weight: .semibold)).monospacedDigit()
                        Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold)).foregroundStyle(look.soft).rotationEffect(.degrees(isOpen ? 90 : 0))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(isOpen ? L10n.t("Hide folders", "Ocultar las carpetas") : L10n.t("Show folders", "Ver las carpetas"))
            }
            .frame(height: 62)
            if isOpen {
                VStack(spacing: 2) { ForEach(group.items) { detail($0) } }.padding(.leading, 34).padding(.bottom, 12)
            }
        }
        .overlay(alignment: .top) { Rectangle().fill(OrdivoTheme.hairline).frame(height: 1) }
    }

    private func detail(_ item: CacheCleanupItem) -> some View {
        HStack(spacing: 12) {
            Toggle(item.name, isOn: Binding(get: { item.isSelected }, set: { mark([item.id], $0) })).toggleStyle(DotCheck(showsLabel: false))
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).font(.system(size: 13.5, weight: .medium)).lineLimit(1)
                Text(item.path).font(.system(size: 11.5)).foregroundStyle(look.soft).lineLimit(1).truncationMode(.middle).help("\(item.subtitle)\n\(item.path)")
            }
            Spacer(minLength: 10)
            Text(item.sizeBytes.asFileSize).font(.system(size: 13)).monospacedDigit().foregroundStyle(look.soft)
            Button { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)]) } label: {
                Image(systemName: "folder").frame(width: 26, height: 26).contentShape(Rectangle())
            }
            .buttonStyle(.plain).foregroundStyle(look.soft).help(L10n.t("Show in Finder", "Ver en Finder")).accessibilityLabel(L10n.t("Show \(item.name) in Finder", "Ver \(item.name) en Finder"))
        }
        .frame(height: 44)
    }

    private func mark(_ ids: [UUID], _ on: Bool) {
        let ids = Set(ids)
        var items = appState.cacheItems
        for i in items.indices where ids.contains(items[i].id) { items[i].isSelected = on }
        appState.cacheItems = items
    }

    // MARK: Identical copies

    private var copies: some View {
        let groups = appState.duplicateGroups
        let chosen = groups.filter(\.isSelected)
        let waste = chosen.reduce(Int64(0)) { $0 + $1.wastedBytes }
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(groups.isEmpty ? L10n.t("Duplicate files on your drive", "Archivos repetidos en tu disco") : L10n.t("\(groups.count.formatted()) files have identical copies", "\(groups.count.formatted()) archivos tienen copias idénticas")).font(.system(size: 18, weight: .semibold))
                    Text(appState.duplicatesStatusMessage.isEmpty ? L10n.t("Ordivo compares file contents (SHA-256), never just names. Never touches Git repositories.", "Ordivo compara el contenido, no el nombre. Nunca mira dentro de repositorios Git.") : appState.duplicatesStatusMessage)
                        .font(.system(size: 13.5)).foregroundStyle(look.soft).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                if appState.isScanningDuplicates || appState.isUnifyingDuplicates {
                    ProgressView().controlSize(.small)
                } else {
                    Button(groups.isEmpty ? L10n.t("Find duplicates", "Buscar copias") : L10n.t("Scan again", "Buscar otra vez")) { appState.scanDuplicates() }
                        .buttonStyle(GhostPill()).disabled(!appState.isDestinationMounted)
                        .help(appState.isDestinationMounted ? L10n.t("Scan all organized files", "Revisa todo lo organizado") : L10n.t("Connect your drive first", "Conecta tu disco primero"))
                    if !chosen.isEmpty {
                        Button(L10n.t("Unify \(waste.asFileSize)", "Unificar \(waste.asFileSize)")) { confirmUnify = true }.buttonStyle(PrimaryPill())
                    }
                }
            }
            if !groups.isEmpty {
                ForEach(groups.prefix(showCopies ? 40 : 4)) { copyRow($0) }
                if groups.count > 4 {
                    Button(showCopies ? L10n.t("Show less", "Ver menos") : L10n.t("Show more", "Ver más")) { withAnimation { showCopies.toggle() } }.buttonStyle(GhostPill()).controlSize(.small)
                }
            }
            Toggle(isOn: $appState.settings.deduplicateBySHA256) {
                Text(L10n.t("While organizing, if an identical file is already saved, move the duplicate to Trash", "Al ordenar, si un archivo ya está guardado e idéntico, enviar la copia a la Papelera")).font(.system(size: 13.5))
            }
            .toggleStyle(DotCheck())
            .onChange(of: appState.settings.deduplicateBySHA256) { appState.persist() }
        }
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass()
    }

    private func copyRow(_ group: DuplicateGroup) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Toggle(group.filename, isOn: Binding(
                get: { group.isSelected },
                set: { on in
                    if let index = appState.duplicateGroups.firstIndex(where: { $0.id == group.id }) { appState.duplicateGroups[index].isSelected = on }
                }
            ))
            .toggleStyle(DotCheck(showsLabel: false))
            VStack(alignment: .leading, spacing: 3) {
                Text(group.filename).font(.system(size: 14, weight: .medium)).lineLimit(1).truncationMode(.middle)
                Text(L10n.t("Keep: \(group.keepPath)", "Se queda: \(group.keepPath)")).foregroundStyle(look.soft).lineLimit(1).truncationMode(.middle).help(group.keepPath)
                ForEach(group.duplicatePaths, id: \.self) { path in
                    Text(L10n.t("To Trash: \(path)", "A la Papelera: \(path)")).foregroundStyle(OrdivoTheme.doubt).lineLimit(1).truncationMode(.middle).help(path)
                }
            }
            .font(.system(size: 12))
            Spacer(minLength: 10)
            Text(group.wastedBytes.asFileSize).font(.system(size: 13.5, weight: .semibold)).monospacedDigit()
        }
        .padding(.vertical, 8)
        .overlay(alignment: .top) { Rectangle().fill(OrdivoTheme.hairline).frame(height: 1) }
    }
}
