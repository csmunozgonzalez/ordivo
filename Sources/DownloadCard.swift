import SwiftUI
import AppKit
import Combine

// What floats over the other apps: the card of a new download and the short notices with their "Deshacer".

/// The glass of the floating windows. They can be over any wallpaper, so the color is almost solid.
private struct FloatingGlass: View {
    let radius: CGFloat
    private let look = SectionLook.home

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        ZStack {
            shape.fill(.ultraThinMaterial)
            shape.fill(look.background.opacity(0.88))
            shape.fill(RadialGradient(colors: [Color(hex: "5C78FF").opacity(0.42), .clear], center: UnitPoint(x: 0.12, y: 0), startRadius: 0, endRadius: 330))
            shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.42), .white.opacity(0.08)], startPoint: .top, endPoint: .bottom), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.42), radius: 22, y: 12)
    }
}

/// The file itself, as the sheets that float around the folder in the home screen.
struct FilePaper: View {
    let url: URL
    var isFolder = false
    @State private var picture: NSImage?

    var body: some View {
        SceneCardView(kind: isFolder ? .folder : SceneCard.kind(of: url), picture: picture, type: isFolder ? "" : url.pathExtension.uppercased())
            .task(id: url) {
                let file = url
                guard !isFolder, await Task.detached(operation: { !FeatureExtractor.isCloudDatalessPlaceholder(url: file) }).value else { return }
                picture = await FileThumbnailView.generateThumbnail(for: file, size: 64)
            }
    }
}

// MARK: - A new download

struct DownloadCardView: View {
    @State var item: PendingFileItem
    @ObservedObject var appState: AppState
    let close: () -> Void

    @State private var category = ""
    @State private var subtopic: String?
    @State private var name = ""
    @State private var renames = false
    @State private var remember = false
    @State private var choosingDays = false
    @State private var showsMore = false
    @State private var creating: Creating?
    @State private var newName = ""
    @State private var isAsking = false
    @State private var isHovered = false
    @State private var isSaving = false
    @State private var appeared = false
    @State private var remaining = 18.0
    @ObservedObject private var voice = VoiceNoteRecorder.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Creating { case category, subfolder }
    private let look = SectionLook.home
    private let clock = Timer.publish(every: 0.2, on: .main, in: .common).autoconnect()

    /// Sure enough to propose one place; below that, the card asks.
    private var isSure: Bool { item.prediction.confidence >= 0.65 }
    private var isRecording: Bool { voice.isListening && voice.activeTargetId == item.id }
    private var total: Double { Double(max(5, appState.settings.popupAutoDismissSeconds)) }

    private var candidates: [String] {
        let known = Set(appState.categories.map(\.name))
        var names = item.prediction.topCandidates.map(\.category).filter(known.contains)
        if !names.contains(item.prediction.category) { names.insert(item.prediction.category, at: 0) }
        names = Array(names.prefix(3))
        if !category.isEmpty && !names.contains(category) { names[names.count - 1] = category }
        return names
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            destination
            actions
            if choosingDays { days }
            if showsMore { more }
        }
        .padding(20)
        .frame(width: 396)
        .background(FloatingGlass(radius: 28))
        .scaleEffect(appeared || reduceMotion ? 1 : 0.94, anchor: .topTrailing)
        .offset(x: appeared || reduceMotion ? 0 : 46)
        .opacity(appeared ? 1 : 0)
        .padding(FloatingPanelController.margin)   // room for the shadow
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .environment(\.look, look)
        .environment(\.colorScheme, .dark)
        .foregroundStyle(OrdivoTheme.text)
        .tint(look.accent)
        .onHover { isHovered = $0 }
        .onAppear {
            load(item.prediction)
            remaining = total
            withAnimation(reduceMotion ? nil : .spring(duration: 0.5, bounce: 0.22)) { appeared = true }
        }
        .onReceive(clock) { _ in
            guard !isHovered, !choosingDays, !showsMore, !isAsking, !isSaving, !voice.isListening else { return }
            remaining -= 0.2
            if remaining <= 0 { close() }
        }
    }

    // MARK: The file

    private var header: some View {
        HStack(alignment: .top, spacing: 16) {
            FilePaper(url: item.url, isFolder: item.features.isDirectory)
                .rotationEffect(.degrees(-5))
                .scaleEffect(isSaving ? 0.2 : 1)
                .offset(x: isSaving ? 8 : 0, y: isSaving ? 108 : 0)
                .opacity(isSaving ? 0 : 1)
                .onTapGesture { QuickLookWindowManager.shared.openPreview(for: item.url) }
                .help(L10n.t("Preview file", "Ver el archivo"))
                .accessibilityHidden(true)
                .zIndex(1)
            VStack(alignment: .leading, spacing: 5) {
                Text(L10n.t("Just arrived", "Acaba de llegar")).font(.system(size: 13, weight: .medium)).foregroundStyle(look.accent)
                Text(item.filename).font(.system(size: 17, weight: .semibold)).tracking(-0.2).lineLimit(2).truncationMode(.middle)
                    .fixedSize(horizontal: false, vertical: true).help(item.filename)
                Text(details).font(.system(size: 13)).foregroundStyle(look.soft).lineLimit(2)
            }
            .padding(.top, 2)
            Spacer(minLength: 0)
            closeButton
        }
    }

    private var details: String {
        var parts = [FeatureExtractor.humanReadableSize(item.features.fileSize)]
        if let domain = item.features.sourceDomain { parts.append(L10n.t("from \(domain)", "de \(domain)")) }
        parts += item.features.recognizedPeople.prefix(2)
        if item.features.recognizedPeople.isEmpty, item.features.faceCount > 0 {
            parts.append(item.features.faceCount == 1 ? L10n.t("1 face", "1 cara") : L10n.t("\(item.features.faceCount) faces", "\(item.features.faceCount) caras"))
        }
        return parts.joined(separator: " · ")
    }

    /// The ring empties while the card waits; with the pointer on it, it stops.
    private var closeButton: some View {
        Button(action: close) {
            ZStack {
                Circle().stroke(Color.white.opacity(0.14), lineWidth: 2)
                Circle().trim(from: 0, to: max(0, min(1, remaining / total)))
                    .stroke(look.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.linear(duration: 0.2), value: remaining)
                Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(look.soft)
            }
            .frame(width: 28, height: 28)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(L10n.t("Close. Stays in Organize › One by one", "Cerrar. Quedará en Organizar, en «Uno por uno»"))
        .accessibilityLabel(L10n.t("Close", "Cerrar"))
    }

    // MARK: Where

    private var destination: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(isSure || item.prediction.source == .hybridAI ? L10n.t("Goes to", "Va a") : L10n.t("Where should this go?", "¿A dónde va?")).font(.system(size: 15, weight: .semibold))
            if isSure || item.prediction.source == .hybridAI {
                place(category, isOn: true, isOnly: true)
            } else {
                ForEach(candidates, id: \.self) { name in place(name, isOn: name == category, isOnly: false) }
            }
            if !appState.isDestinationMounted {
                Text(L10n.t("Your drive is disconnected. Files queue safely until connected.", "Tu disco no está conectado. Quedará en cola y pasará solo cuando lo conectes."))
                    .font(.system(size: 12.5)).foregroundStyle(OrdivoTheme.doubt).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func place(_ name: String, isOn: Bool, isOnly: Bool) -> some View {
        let known = appState.categories.first { $0.name == name }
        let folders = isOn ? (subtopic ?? "").split(separator: "/").map { $0.trimmingCharacters(in: .whitespaces) } : []
        return Button { if !isOn { choose(name) } else if isOnly { toggleMore() } } label: {
            HStack(spacing: 13) {
                Image(systemName: known?.icon ?? "folder.fill")
                    .font(.system(size: 15, weight: .medium)).foregroundStyle(Color(hex: known?.colorHex ?? "8C94B8"))
                    .frame(width: 34, height: 34)
                    .background(Color(hex: known?.colorHex ?? "8C94B8").opacity(0.20), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .scaleEffect(isSaving && isOn ? 1.18 : 1)
                VStack(alignment: .leading, spacing: 2) {
                    Text(([name] + folders).joined(separator: " › ")).font(.system(size: 14.5, weight: .medium)).lineLimit(2).multilineTextAlignment(.leading)
                    if isOn { Text(reason).font(.system(size: 12.5)).foregroundStyle(look.soft).lineLimit(1) }
                }
                Spacer(minLength: 0)
                if isOnly {
                    Text(L10n.t("Change", "Cambiar")).font(.system(size: 13, weight: .medium)).foregroundStyle(look.accent)
                } else {
                    Image(systemName: isOn ? "largecircle.fill.circle" : "circle").font(.system(size: 16)).foregroundStyle(isOn ? look.accent : look.soft)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .background(Color.white.opacity(isOn ? 0.09 : 0.03), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(isOn && !isOnly ? look.accent.opacity(0.85) : Color.white.opacity(0.13), lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private var reason: String {
        if category != item.prediction.category { return L10n.t("Chosen by you", "Lo elegiste tú") }
        if isAsking { return L10n.t("Thinking…", "Pensando…") }
        switch item.prediction.source {
        case .explicitRule: return L10n.t("Matched your rule", "Por una regla tuya")
        case .hybridAI: return L10n.t("Suggested by AI", "Lo sugiere la IA")
        default: break
        }
        if item.prediction.confidence >= 0.85 { return L10n.t("High confidence", "Casi seguro") }
        return item.prediction.confidence >= 0.65 ? L10n.t("Very likely", "Muy probable") : L10n.t("Most likely", "Lo más probable")
    }

    // MARK: Actions

    private var actions: some View {
        HStack(spacing: 8) {
            Button(L10n.t("Save", "Guardar"), action: save)
                .buttonStyle(PrimaryPill()).disabled(isSaving || isAsking)
            if !item.features.isDirectory {
                Button { withAnimation(.spring(duration: 0.3)) { choosingDays.toggle(); if choosingDays { showsMore = false } } } label: {
                    HStack(spacing: 6) { Image(systemName: "hourglass"); Text(L10n.t("Temporary", "Es temporal")) }
                }
                .buttonStyle(GhostPill(tint: choosingDays ? look.accent : nil))
                .help(L10n.t("Moves to Trash automatically on the date you choose", "No piensas conservarlo: irá a la Papelera en la fecha que elijas"))
            }
            Spacer(minLength: 0)
            round(isRecording ? "stop.fill" : "mic.fill", isRecording ? L10n.t("Finish dictating", "Terminar de dictar") : L10n.t("Describe with voice", "Cuéntale qué es"), tint: isRecording ? OrdivoTheme.doubt : nil) {
                voice.toggleRecording(for: item.id) { ask($0) }
            }
            round("ellipsis", L10n.t("More options", "Más opciones"), tint: showsMore ? look.accent : nil, action: toggleMore)
        }
        .disabled(isSaving)
    }

    private func round(_ icon: String, _ label: String, tint: Color? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 14, weight: .semibold)).foregroundStyle(tint ?? OrdivoTheme.text)
                .frame(width: 38, height: 38)
                .background(Circle().fill(Color.white.opacity(0.06)))
                .overlay(Circle().strokeBorder(Color.white.opacity(0.20), lineWidth: 1))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }

    private var days: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L10n.t("Keep until when?", "¿Hasta cuándo lo necesitas?")).font(.system(size: 13.5, weight: .medium)).foregroundStyle(look.soft)
            HStack(spacing: 8) {
                ForEach(TemporaryMark.choices, id: \.self) { count in
                    Button(TemporaryMark.label(count)) { appState.markTemporary([item.url], days: count) }.buttonStyle(GhostPill())
                }
                Spacer(minLength: 0)
                Button(L10n.t("Trash now", "Borrar ya")) { Task { await appState.discardByHand([item.url]) } }.buttonStyle(GhostPill(tint: OrdivoTheme.doubt))
                    .help(L10n.t("Move to Trash now", "Enviarlo a la Papelera ahora"))
            }
            .controlSize(.small)
        }
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    // MARK: More

    private var more: some View {
        VStack(alignment: .leading, spacing: 13) {
            Rectangle().fill(OrdivoTheme.hairline).frame(height: 1)
            HStack(spacing: 8) {
                PillMenu(title: L10n.t("Other folder", "Otra carpeta")) {
                    ForEach(appState.categories) { option in Button(option.name, systemImage: option.icon) { choose(option.name) } }
                    Divider()
                    Button(L10n.t("Create folder…", "Crear una carpeta…")) { create(.category) }
                }
                PillMenu(title: subtopic == nil ? L10n.t("Choose subfolder", "Elegir subcarpeta") : L10n.t("Change subfolder", "Cambiar subcarpeta")) {
                    Button(L10n.t("No subfolder", "Sin subcarpeta")) { subtopic = nil }
                    Divider()
                    ForEach(appState.classifier.subtopics(for: category), id: \.self) { option in Button(option) { subtopic = option } }
                    Divider()
                    Button(L10n.t("Create subfolder…", "Crear una subcarpeta…")) { create(.subfolder) }
                }
            }
            .controlSize(.small)
            if let creating {
                HStack(spacing: 8) {
                    TextField(creating == .category ? L10n.t("Folder name", "Nombre de la carpeta") : L10n.t("Trips/Milan", "Viajes/Milán"), text: $newName)
                        .textFieldStyle(.plain).font(.system(size: 13)).padding(.horizontal, 11).frame(height: 32).glassField().onSubmit(finishCreating)
                    Button(L10n.t("Create", "Crear"), action: finishCreating).buttonStyle(GhostPill()).controlSize(.small)
                        .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            if !item.features.isDirectory {
                Toggle(isOn: $renames) { Text(L10n.t("Rename file", "Cambiar el nombre")).font(.system(size: 13.5)) }.toggleStyle(DotCheck())
                if renames {
                    TextField(L10n.t("Filename", "Nombre"), text: $name).textFieldStyle(.plain).font(.system(size: 13)).padding(.horizontal, 11).frame(height: 32).glassField()
                }
            }
            Toggle(isOn: $remember) { Text(L10n.t("Always apply to similar files", "Hacer siempre lo mismo con archivos parecidos")).font(.system(size: 13.5)) }.toggleStyle(DotCheck())
            HStack(spacing: 8) {
                if appState.settings.aiProvider != .none {
                    Button { ask(nil) } label: {
                        HStack(spacing: 6) {
                            if isAsking { ProgressView().controlSize(.mini) } else { Image(systemName: "sparkles") }
                            Text(L10n.t("Ask AI", "Preguntar a la IA"))
                        }
                    }
                    .buttonStyle(GhostPill()).disabled(isAsking)
                }
                Button(L10n.t("Preview", "Ver el archivo")) { QuickLookWindowManager.shared.openPreview(for: item.url) }.buttonStyle(GhostPill())
                Spacer(minLength: 0)
                Button(L10n.t("Leave it", "Dejarlo ahí")) { appState.dismissPendingItem(item, removeFromQueue: true) }.buttonStyle(GhostPill())
                    .help(L10n.t("Keep it here and don't ask again", "Se queda en la carpeta y Ordivo no vuelve a preguntar"))
            }
            .controlSize(.small)
        }
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    private func toggleMore() {
        withAnimation(.spring(duration: 0.32)) { showsMore.toggle(); if showsMore { choosingDays = false } }
    }

    private func create(_ what: Creating) {
        newName = ""
        creating = what
        NSApp.activate(ignoringOtherApps: true)   // the card floats without taking the keyboard; writing needs it
    }

    private func finishCreating() {
        let clean = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, let creating else { return }
        switch creating {
        case .category:
            appState.addCategory(name: clean)
            category = clean
            subtopic = nil
        case .subfolder:
            appState.addSubtopic(name: clean, toCategory: category)
            subtopic = clean
        }
        self.creating = nil
        newName = ""
    }

    // MARK: Decisions

    private func load(_ prediction: PredictionResult) {
        category = prediction.category
        subtopic = prediction.subtopic
        if let suggested = prediction.suggestedFilename, !suggested.isEmpty {
            name = suggested
            renames = appState.settings.smartRenameEnabled
        } else {
            name = item.filename
            renames = false
        }
    }

    private func choose(_ option: String) {
        category = option
        subtopic = option == item.prediction.category ? item.prediction.subtopic
            : appState.classifier.predictSubtopic(features: item.features, inCategory: option)
    }

    private func save() {
        guard !isSaving else { return }
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let newName = renames && !clean.isEmpty && clean != item.filename ? clean : nil
        // The sheet drops into its folder, and then the file really moves.
        withAnimation(reduceMotion ? nil : .spring(duration: 0.42, bounce: 0.12)) { isSaving = true }
        Task {
            if !reduceMotion { try? await Task.sleep(for: .milliseconds(380)) }
            appState.classifyPendingItem(item, chosenCategory: category, chosenSubtopic: subtopic, chosenFilename: newName, alwaysRememberSimilar: remember)
            if appState.pendingQueue.isEmpty, let record = appState.moveHistory.first, record.sourcePath == item.url.path, !record.undone {
                appState.onShowAutoToast?(record)
            }
        }
    }

    private func ask(_ spoken: String?) {
        isAsking = true
        Task {
            if let updated = await appState.reinforcePendingWithAI(item, voiceInstruction: spoken) {
                item = updated
                load(updated.prediction)
            }
            isAsking = false
        }
    }
}

// MARK: - Notices

struct FloatingToastView: View {
    let icon: String
    var tint = SectionLook.home.accent
    let title: String
    let detail: String
    let onUndo: () -> Void
    let onClose: () -> Void
    @State private var appeared = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(moved record: MoveRecord, onUndo: @escaping () -> Void, onClose: @escaping () -> Void) {
        let folder = (record.subtopic ?? "").split(separator: "/").last.map { $0.trimmingCharacters(in: .whitespaces) } ?? record.category
        icon = record.wasStaged ? "clock" : "checkmark"
        if record.wasStaged { tint = OrdivoTheme.doubt }
        title = record.wasStaged
            ? L10n.t("Queued for \(folder)", "En cola para \(folder)")
            : (record.wasAutoMoved ? L10n.t("Ordivo saved it to \(folder)", "Ordivo lo guardó en \(folder)") : L10n.t("Saved to \(folder)", "Guardado en \(folder)"))
        detail = record.renamedTo ?? record.filename
        self.onUndo = onUndo
        self.onClose = onClose
    }

    init(discarded records: [MoveRecord], onUndo: @escaping () -> Void, onClose: @escaping () -> Void) {
        icon = "trash"
        title = records.count == 1 ? L10n.t("1 temporary moved to Trash", "Un temporal fue a la Papelera") : L10n.t("\(records.count) temporaries moved to Trash", "\(records.count) temporales fueron a la Papelera")
        detail = (records.first?.filename ?? "") + (records.count > 1 ? L10n.t(" and \(records.count - 1) more", " y \(records.count - 1) más") : "")
        self.onUndo = onUndo
        self.onClose = onClose
    }

    var body: some View {
        HStack(spacing: 13) {
            Image(systemName: icon).font(.system(size: 14, weight: .bold)).foregroundStyle(tint)
                .frame(width: 36, height: 36)
                .background(Circle().fill(tint.opacity(0.18)))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                Text(detail).font(.system(size: 12.5)).foregroundStyle(SectionLook.home.soft).lineLimit(1).truncationMode(.middle).help(detail)
            }
            Spacer(minLength: 4)
            Button(L10n.t("Undo", "Deshacer"), action: onUndo).buttonStyle(GhostPill(tint: SectionLook.home.accent)).controlSize(.small)
            Button(action: onClose) {
                Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(SectionLook.home.soft).frame(width: 24, height: 24).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityLabel(L10n.t("Dismiss notice", "Cerrar aviso"))
        }
        .padding(.leading, 14).padding(.trailing, 12)
        .frame(width: 396, height: 64)
        .background(FloatingGlass(radius: 32))
        .offset(y: appeared || reduceMotion ? 0 : -26)
        .opacity(appeared ? 1 : 0)
        .padding(FloatingPanelController.margin)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .environment(\.look, .home)
        .environment(\.colorScheme, .dark)
        .foregroundStyle(OrdivoTheme.text)
        .onAppear { withAnimation(reduceMotion ? nil : .spring(duration: 0.45, bounce: 0.25)) { appeared = true } }
    }
}
