import SwiftUI
import AppKit

/// "No lo necesito": the ways to let go of a file, for any menu.
struct DiscardMenuItems: View {
    @ObservedObject var appState: AppState
    let urls: [URL]

    var body: some View {
        Section(urls.count == 1 ? L10n.t("Temporary", "Es temporal") : L10n.t("Temporary", "Son temporales")) {
            ForEach(TemporaryMark.choices, id: \.self) { days in
                Button(L10n.t("Trash in \(TemporaryMark.label(days))", "Borrar en \(TemporaryMark.label(days))")) { appState.markTemporary(urls, days: days) }
            }
        }
        Section {
            Button(L10n.t("Move to Trash now", "Enviar a la Papelera ahora")) { Task { await appState.discardByHand(urls) } }
        }
    }
}

// MARK: - Organizar › Para borrar

struct DiscardView: View {
    @ObservedObject var appState: AppState
    /// Marked by the user; the sure ones come marked.
    @State private var unmarked: Set<String> = []
    @State private var marked: Set<String> = []
    @Environment(\.look) private var look

    private var chosen: [DiscardSuggestion] {
        appState.discardSuggestions.filter { $0.isSure ? !unmarked.contains($0.id) : marked.contains($0.id) }
    }

    private var groups: [(kind: DiscardKind, files: [DiscardSuggestion])] {
        var order: [DiscardKind] = []
        for file in appState.discardSuggestions where !order.contains(file.kind) { order.append(file.kind) }
        return order.map { kind in (kind, appState.discardSuggestions.filter { $0.kind == kind }) }
    }

    private var temporaries: [TemporaryMark] {
        let asked = Set(appState.discardSuggestions.map(\.url.path))
        return appState.discardMemory.marks.filter { !asked.contains($0.path) }.sorted { $0.due < $1.due }
    }

    var body: some View {
        content.onAppear { appState.forgetMissingTemporaries() }
    }

    @ViewBuilder private var content: some View {
        if appState.discardSuggestions.isEmpty && temporaries.isEmpty {
            EmptyNotice(icon: "leaf", title: L10n.t("Nothing to discard", "Nada por borrar"),
                        detail: appState.discardMemory.suggests
                            ? L10n.t("Mark downloads you don't need to keep as temporary and Ordivo will move them to Trash on the date you pick.", "Si descargas algo que no piensas conservar, márcalo como temporal y Ordivo lo enviará a la Papelera en la fecha que elijas.")
                            : L10n.t("Discard suggestions are off. You can enable them in Settings › Intelligence.", "Las sugerencias están apagadas. Puedes activarlas en Ajustes › Inteligencia."))
        } else {
            VStack(spacing: 14) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        ForEach(groups, id: \.kind) { group in section(group.kind, group.files) }
                        if !temporaries.isEmpty { temporary }
                    }
                    .padding(.trailing, 10)
                }
                if !appState.discardSuggestions.isEmpty { footer }
            }
        }
    }

    private func section(_ kind: DiscardKind, _ files: [DiscardSuggestion]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Text(kind.title).font(.system(size: 16, weight: .semibold))
                if files.count > 1 {
                    Text(L10n.t("\(files.count) files, \(files.reduce(Int64(0)) { $0 + $1.size }.asFileSize)", "\(files.count) archivos, \(files.reduce(Int64(0)) { $0 + $1.size }.asFileSize)")).font(.system(size: 13.5)).foregroundStyle(look.soft)
                    let all = files.allSatisfy { isOn($0) }
                    Button(all ? L10n.t("Uncheck all", "Desmarcar") : L10n.t("Select all", "Marcar todos")) { files.forEach { set($0, !all) } }.buttonStyle(GhostPill()).controlSize(.small)
                }
                Spacer()
            }
            .frame(minHeight: 34)
            .padding(.bottom, 6)
            ForEach(files) { row($0) }
        }
    }

    private func row(_ file: DiscardSuggestion) -> some View {
        HStack(spacing: 13) {
            Toggle("Borrar \(file.url.lastPathComponent)", isOn: Binding(get: { isOn(file) }, set: { set(file, $0) })).toggleStyle(DotCheck(showsLabel: false))
            FileThumbnailView(url: file.url, size: 38).frame(width: 38, height: 38)
            VStack(alignment: .leading, spacing: 4) {
                Text(file.url.lastPathComponent).font(.system(size: 14.5, weight: .medium)).lineLimit(1).truncationMode(.middle)
                Text(file.reason).font(.system(size: 13)).foregroundStyle(look.soft).lineLimit(1).truncationMode(.middle).help(file.witness?.path ?? file.reason)
            }
            Spacer(minLength: 10)
            Text(file.size.asFileSize).font(.system(size: 13)).monospacedDigit().foregroundStyle(look.soft)
            Button { QuickLookWindowManager.shared.openPreview(for: file.url) } label: { Image(systemName: "eye").frame(width: 28, height: 28).contentShape(Rectangle()) }
                .buttonStyle(.plain).foregroundStyle(look.soft).help(L10n.t("Quick Look", "Vista rápida")).accessibilityLabel(L10n.t("Quick Look \(file.url.lastPathComponent)", "Vista rápida de \(file.url.lastPathComponent)"))
            PillMenu(title: L10n.t("Keep", "Conservar")) {
                Button(L10n.t("Keep this file", "Conservar este archivo")) { appState.keepFiles([file.url]) }
                if file.kind != .changedTemporary {
                    Button(file.kind == .habit
                        ? L10n.t("Don't suggest .\(file.url.pathExtension.lowercased()) files again", "No volver a sugerir los .\(file.url.pathExtension.lowercased())")
                        : L10n.t("Don't suggest: \(file.kind.title.lowercased())", "No volver a sugerir: \(file.kind.title.lowercased())")) {
                        appState.alwaysKeep(file.topic)
                    }
                }
            }
            .controlSize(.small)
        }
        .frame(height: 58)
        .overlay(alignment: .top) { Rectangle().fill(OrdivoTheme.hairline).frame(height: 1) }
    }

    private var temporary: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(L10n.t("Temporary", "Temporales")).font(.system(size: 16, weight: .semibold)).frame(minHeight: 34).padding(.bottom, 6)
            ForEach(temporaries) { mark in
                HStack(spacing: 13) {
                    Image(systemName: "hourglass").font(.system(size: 16)).foregroundStyle(look.accent).frame(width: 19)
                    FileThumbnailView(url: mark.url, size: 38).frame(width: 38, height: 38)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(mark.url.lastPathComponent).font(.system(size: 14.5, weight: .medium)).lineLimit(1).truncationMode(.middle).help(mark.path)
                        Text(mark.countdown()).font(.system(size: 13)).foregroundStyle(look.soft)
                    }
                    Spacer(minLength: 10)
                    Text(mark.size.asFileSize).font(.system(size: 13)).monospacedDigit().foregroundStyle(look.soft)
                    PillMenu(title: L10n.t("Change date", "Cambiar fecha")) {
                        ForEach(TemporaryMark.choices, id: \.self) { days in
                            Button(L10n.t("In \(TemporaryMark.label(days)) from today", "En \(TemporaryMark.label(days)) desde hoy")) { appState.postpone(mark, days: days) }
                        }
                        Divider()
                        Button(L10n.t("Move to Trash now", "Enviar a la Papelera ahora")) { Task { await appState.discardByHand([mark.url]) } }
                    }
                    .controlSize(.small)
                    Button(L10n.t("Keep", "Conservar")) { appState.keepFiles([mark.url]) }.buttonStyle(GhostPill()).controlSize(.small)
                }
                .frame(height: 58)
                .overlay(alignment: .top) { Rectangle().fill(OrdivoTheme.hairline).frame(height: 1) }
            }
        }
    }

    private var footer: some View {
        let chosen = chosen, size = chosen.reduce(Int64(0)) { $0 + $1.size }
        return HStack(spacing: 16) {
            Button(chosen.isEmpty ? L10n.t("Move to Trash", "Enviar a la Papelera") : L10n.t("Move \(chosen.count.formatted()) to Trash", "Enviar \(chosen.count.formatted()) a la Papelera")) {
                Task { await appState.discard(chosen) }
            }
            .buttonStyle(PrimaryPill())
            .disabled(chosen.isEmpty || appState.isDiscarding || appState.isOrganizingBatch)
            if appState.isDiscarding { ProgressView().controlSize(.small) }
            Text(chosen.isEmpty ? L10n.t("Select what you no longer need. You can always undo.", "Marca lo que ya no necesitas. Podrás deshacerlo.") : L10n.t("\(size.asFileSize). Moves safely to Trash with Undo.", "\(size.asFileSize). Quedan en la Papelera y podrás deshacerlo."))
                .font(.system(size: 13.5)).foregroundStyle(look.soft)
            Spacer(minLength: 0)
        }
        .padding(16)
        .glass(radius: 18)
    }

    private func isOn(_ file: DiscardSuggestion) -> Bool { file.isSure ? !unmarked.contains(file.id) : marked.contains(file.id) }
    private func set(_ file: DiscardSuggestion, _ on: Bool) {
        if file.isSure { if on { unmarked.remove(file.id) } else { unmarked.insert(file.id) } }
        else { if on { marked.insert(file.id) } else { marked.remove(file.id) } }
    }
}

// MARK: - Ajustes

struct DiscardSettingsBox: View {
    @ObservedObject var appState: AppState

    private func name(_ topic: String) -> String {
        if topic.hasPrefix("ext:") { return L10n.t(".\(topic.dropFirst(4)) files", "Archivos .\(topic.dropFirst(4))") }
        return DiscardKind(rawValue: topic)?.title ?? topic
    }

    var body: some View {
        GroupBox(L10n.t("Discard clutter safely", "Borrar lo que ya no hace falta")) {
            VStack(alignment: .leading, spacing: 12) {
                Toggle(L10n.t("Suggest files you no longer need", "Sugerir archivos que ya no necesitas"), isOn: Binding(
                    get: { appState.discardMemory.suggests },
                    set: { on in
                        appState.editDiscardMemory { $0.suggests = on }
                        appState.scanExistingDownloads()
                    }
                ))
                Text(L10n.t("Installers for already-installed apps, extracted ZIPs, exact duplicates, Word/Excel lock files, and old screenshots. Everything moves to Trash and can be undone.", "Instaladores de apps que ya tienes, ZIP descomprimidos, copias idénticas, restos de Word y Excel, y capturas viejas. Todo va a la Papelera y se puede deshacer."))
                    .font(.system(size: 12.5)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                if !appState.discardMemory.alwaysKeep.isEmpty {
                    Text(L10n.t("Never suggested again", "No se vuelven a sugerir")).font(.system(size: 13, weight: .semibold))
                    ForEach(appState.discardMemory.alwaysKeep.sorted(), id: \.self) { topic in
                        HStack {
                            Text(name(topic))
                            Spacer()
                            Button(L10n.t("Suggest again", "Volver a sugerir")) { appState.editDiscardMemory { $0.alwaysKeep.remove(topic) } }
                        }
                    }
                }
            }
            .padding(8)
        }
    }
}
