import SwiftUI
import AppKit

/// Everything that is set up once: the folders, what Ordivo learns, the disk and the cloud.
enum SettingsPage: String, CaseIterable {
    case structure = "Carpetas"
    case brain = "Inteligencia"
    case storage = "Disco y nube"
    case check = "Revisar lo guardado"

    var localizedTitle: String {
        switch self {
        case .structure: return L10n.t("Folders", "Carpetas")
        case .brain: return L10n.t("Intelligence", "Inteligencia")
        case .storage: return L10n.t("Disk & Cloud", "Disco y nube")
        case .check: return L10n.t("Audit Archive", "Revisar lo guardado")
        }
    }
}

struct SettingsView: View {
    @ObservedObject var appState: AppState
    @Binding var page: SettingsPage
    let goToOrganize: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            ScreenHeader(title: L10n.t("Settings", "Ajustes")) {
                HStack(spacing: 8) {
                    Image(systemName: "globe").foregroundStyle(.secondary)
                    Picker(L10n.t("Language", "Idioma"), selection: Binding(
                        get: { appState.settings.appLanguage },
                        set: { appState.setLanguage($0) }
                    )) {
                        ForEach(AppLanguage.allCases) { lang in
                            Text(lang.displayName).tag(lang)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 170)
                }
            }
            PillTabs(tabs: SettingsPage.allCases.map { .init(value: $0, title: $0.localizedTitle) }, selection: $page)
            Group {
                switch page {
                case .structure: StructureBlueprintView(appState: appState, onGoToOrganize: goToOrganize)
                case .brain: BrainDashboardView(appState: appState)
                case .storage: StorageAndCloudView(appState: appState)
                case .check: FolderAuditorView(appState: appState)
                }
            }
            .buttonStyle(GhostPill())
            .controlSize(.small)
            .font(.system(size: 13.5))
            .groupBoxStyle(GlassGroupBoxStyle())
            .toggleStyle(DotCheck())
            .frame(maxWidth: 1060, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(.horizontal, 36).padding(.top, 34)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

// MARK: - Structure: unlimited folder levels and personal context

struct FolderTreeNode: Identifiable {
    let id: String // full path inside category e.g. "Contratos y Acuerdos/Clientes/2026"
    let name: String
    var children: [FolderTreeNode]

    static func buildForest(from paths: [String]) -> [FolderTreeNode] {
        var rootMap: [String: [String]] = [:]
        var orderedRoots: [String] = []
        var directEntries: Set<String> = []

        for raw in paths {
            let parts = raw.split(separator: "/").map { String($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            guard let first = parts.first else { continue }
            if !orderedRoots.contains(first) {
                orderedRoots.append(first)
            }
            directEntries.insert(first)
            if parts.count > 1 {
                let tail = parts.dropFirst().joined(separator: "/")
                rootMap[first, default: []].append(tail)
            }
        }

        func makeNode(name: String, fullPath: String, subPaths: [String]) -> FolderTreeNode {
            var childMap: [String: [String]] = [:]
            var orderedChildren: [String] = []
            for sp in subPaths {
                let parts = sp.split(separator: "/").map { String($0) }
                guard let first = parts.first else { continue }
                if !orderedChildren.contains(first) {
                    orderedChildren.append(first)
                }
                if parts.count > 1 {
                    childMap[first, default: []].append(parts.dropFirst().joined(separator: "/"))
                }
            }
            let children = orderedChildren.map { childName in
                makeNode(name: childName, fullPath: "\(fullPath)/\(childName)", subPaths: childMap[childName] ?? [])
            }
            return FolderTreeNode(id: fullPath, name: name, children: children)
        }

        return orderedRoots.map { rootName in
            makeNode(name: rootName, fullPath: rootName, subPaths: rootMap[rootName] ?? [])
        }
    }
}

struct RecursiveFolderNodeRow: View {
    let node: FolderTreeNode
    let depth: Int
    let categoryName: String
    let accentHex: String
    @ObservedObject var appState: AppState

    @State private var isExpanded: Bool = true
    @State private var isAddingChild: Bool = false
    @State private var newChildName: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                if !node.children.isEmpty {
                    Button {
                        withAnimation(.easeInOut(duration: 0.14)) { isExpanded.toggle() }
                    } label: {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(.secondary)
                            .frame(width: 14)
                    }
                    .buttonStyle(.plain)
                } else {
                    Color.clear.frame(width: 14, height: 1)
                }

                Image(systemName: node.children.isEmpty ? "folder.fill" : "folder.fill.badge.plus")
                    .font(.system(size: 12))
                    .foregroundColor(Color(hex: accentHex).opacity(0.9))

                Text(node.name)
                    .font(.system(size: 13, weight: depth == 0 ? .medium : .regular))

                Spacer()

                Button {
                    isAddingChild.toggle()
                    isExpanded = true
                } label: {
                    Label(L10n.t("Subfolder", "Subcarpeta"), systemImage: "plus")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.cyan)
                }
                .buttonStyle(.plain)
                .help(L10n.t("Add a subfolder inside \(node.id)", "Añadir una subcarpeta dentro de \(node.id)"))

                Button {
                    appState.deleteSubtopic(name: node.id, fromCategory: categoryName)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
            }
            .padding(.leading, CGFloat(depth * 18))
            .padding(.vertical, 4)
            .padding(.horizontal, 8)
            .background(Color.primary.opacity(depth == 0 ? 0.055 : 0.03), in: RoundedRectangle(cornerRadius: 7, style: .continuous))

            if isAddingChild {
                HStack(spacing: 6) {
                    TextField(L10n.t("New subfolder inside \(node.name)…", "Nueva subcarpeta dentro de \(node.name)..."), text: $newChildName)
                        .textFieldStyle(GlassTextFieldStyle())
                        .font(.system(size: 12))
                        .onSubmit { commitChild() }
                    Button(L10n.t("Add", "Agregar")) { commitChild() }
                        .controlSize(.small)
                        .buttonStyle(PrimaryPill())
                        .disabled(newChildName.trimmingCharacters(in: .whitespaces).isEmpty)
                    Button(L10n.t("Cancel", "Cancelar")) {
                        isAddingChild = false
                        newChildName = ""
                    }
                    .controlSize(.small)
                }
                .padding(.leading, CGFloat((depth + 1) * 18 + 16))
                .padding(.vertical, 2)
            }

            if isExpanded {
                ForEach(node.children) { child in
                    RecursiveFolderNodeRow(
                        node: child,
                        depth: depth + 1,
                        categoryName: categoryName,
                        accentHex: accentHex,
                        appState: appState
                    )
                }
            }
        }
    }

    private func commitChild() {
        let trimmed = newChildName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        appState.addSubtopic(name: "\(node.id)/\(trimmed)", toCategory: categoryName)
        newChildName = ""
        isAddingChild = false
    }
}

struct StructureBlueprintView: View {
    @ObservedObject var appState: AppState
    let onGoToOrganize: () -> Void

    @State private var newCategoryName: String = ""
    @State private var newSubtopicByCategory: [String: String] = [:]
    @State private var showContextEditor: Bool = true
    @Environment(\.look) private var look

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text(L10n.t("These are the folders where Ordivo stores your files. Add as many levels as you want.", "Estas son las carpetas donde Ordivo guarda todo. Puedes crear los niveles que quieras."))
                    .font(.system(size: 14))
                    .foregroundStyle(look.soft)
                Spacer()
                Button(L10n.t("Create folders on disk", "Crear las carpetas en el disco")) { appState.materializeCurrentStructureOnDisk() }
                    .disabled(!appState.isDestinationMounted)
                    .help(L10n.t("Creates empty folders inside \(appState.settings.destinationRootPath)", "Crea las carpetas vacías en \(appState.settings.destinationRootPath)"))
                Button(L10n.t("Go to Organize", "Ir a Organizar")) { onGoToOrganize() }
                    .buttonStyle(PrimaryPill())
            }
            .padding(.bottom, 16)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // Personal Context Layer Card (used by Ollama 100% offline!)
                    GroupBox {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(L10n.t("About you", "Sobre ti"))
                                    .font(.system(size: 14, weight: .bold))
                                Spacer()
                                if appState.settings.aiProvider != .none {
                                    Label(L10n.t("AI: \(appState.activeAIModelName)", "IA: \(appState.activeAIModelName)"), systemImage: "checkmark.circle.fill")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundColor(.green)
                                }
                                Button(showContextEditor ? L10n.t("Hide", "Ocultar") : L10n.t("Edit", "Editar")) {
                                    withAnimation { showContextEditor.toggle() }
                                }
                                .controlSize(.small)
                            }

                            if showContextEditor {
                                Text(L10n.t("Tell Ordivo about your projects, clients, companies, or trips. Optional AI uses this for better accuracy.", "Cuéntale a Ordivo de tus proyectos, clientes, empresas o viajes. La IA que elijas lo usa para acertar más."))
                                    .font(.system(size: 12))
                                    .foregroundColor(.secondary)

                                TextEditor(text: $appState.settings.userContext)
                                    .font(.system(size: 13))
                                    .scrollContentBackground(.hidden)
                                    .frame(height: 86)
                                    .padding(8)
                                    .glassField()
                                    .onChange(of: appState.settings.userContext) { _, _ in appState.persistSoon() }
                            }
                        }
                        .padding(6)
                    }

                    // Root banner + Add main category
                    HStack(spacing: 10) {
                        Image(systemName: "externaldrive.fill")
                            .foregroundColor(.cyan)
                        Text(appState.settings.destinationRootPath)
                            .font(.system(size: 13))
                            .lineLimit(1).truncationMode(.middle)
                            .foregroundColor(.secondary)
                        Spacer()
                        TextField(L10n.t("New top-level category (e.g., Clients, Study)…", "Nueva categoría principal (ej: Clientes, Estudio)..."), text: $newCategoryName)
                            .textFieldStyle(GlassTextFieldStyle())
                            .frame(width: 280)
                            .onSubmit { createNewCategory() }
                        Button(L10n.t("Add category", "Agregar categoría")) { createNewCategory() }
                            .disabled(newCategoryName.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    .padding(12)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                    // Category cards with unlimited interactive recursive tree
                    ForEach(appState.categories) { cat in
                        let forest = FolderTreeNode.buildForest(from: cat.subtopics)
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                Image(systemName: cat.icon)
                                    .font(.system(size: 14))
                                    .foregroundColor(Color(hex: cat.colorHex))
                                    .frame(width: 24, height: 24)
                                    .background(Color(hex: cat.colorHex).opacity(0.15), in: RoundedRectangle(cornerRadius: 6))

                                Text(cat.name)
                                    .font(.system(size: 14, weight: .bold))

                                Text(L10n.t("\(cat.subtopics.count) subfolders", "\(cat.subtopics.count) subcarpetas"))
                                    .font(.system(size: 12))
                                    .foregroundColor(.secondary)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.primary.opacity(0.06), in: Capsule())

                                Spacer()

                                if appState.categories.count > 2 && cat.name != "Otros" {
                                    Button(role: .destructive) {
                                        appState.deleteCategory(name: cat.name)
                                    } label: {
                                        Image(systemName: "trash")
                                            .font(.system(size: 12))
                                            .foregroundColor(.secondary)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }

                            if forest.isEmpty {
                                Text(L10n.t("No subfolders yet — files go directly into /\(cat.name)", "Sin subcarpetas aún — los archivos irán directo a /\(cat.name)"))
                                    .font(.system(size: 12))
                                    .foregroundColor(.secondary)
                            } else {
                                VStack(alignment: .leading, spacing: 4) {
                                    ForEach(forest) { rootNode in
                                        RecursiveFolderNodeRow(
                                            node: rootNode,
                                            depth: 0,
                                            categoryName: cat.name,
                                            accentHex: cat.colorHex,
                                            appState: appState
                                        )
                                    }
                                }
                            }

                            // Inline Add Top-Level Subfolder (or deep path with '/')
                            HStack(spacing: 6) {
                                TextField(
                                    L10n.t("Add subfolder in \(cat.name) (e.g., \(placeholderExample(for: cat.name)))…", "Añadir subcarpeta en \(cat.name) (ej: \(placeholderExample(for: cat.name)))..."),
                                    text: Binding(
                                        get: { newSubtopicByCategory[cat.name] ?? "" },
                                        set: { newSubtopicByCategory[cat.name] = $0 }
                                    )
                                )
                                .textFieldStyle(GlassTextFieldStyle())
                                .font(.system(size: 12))
                                .onSubmit { addSubtopic(to: cat.name) }

                                Button(L10n.t("+ Subfolder", "+ Subcarpeta")) {
                                    addSubtopic(to: cat.name)
                                }
                                .controlSize(.small)
                                .disabled((newSubtopicByCategory[cat.name] ?? "").trimmingCharacters(in: .whitespaces).isEmpty)
                            }
                        }
                        .padding(12)
                        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
                        )
                    }
                }
                .padding(.bottom, 24)
            }
        }
    }

    private func createNewCategory() {
        let trimmed = newCategoryName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        appState.addCategory(name: trimmed)
        newCategoryName = ""
    }

    private func addSubtopic(to category: String) {
        let raw = (newSubtopicByCategory[category] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }
        appState.addSubtopic(name: raw, toCategory: category)
        newSubtopicByCategory[category] = ""
    }

    private func placeholderExample(for catName: String) -> String {
        switch catName {
        case "Personal", "Personal & Learning": return L10n.t("Trip to Milan or Travel/Milan 2026", "Viaje a Milán o Viajes/Milán 2026")
        case "Legal y Contratos": return "Contratos/Clientes/2026"
        case "Trabajo y Negocios", "Work & Business": return L10n.t("Marketing/Campaigns 2026", "Marketing/Campañas 2026")
        case "Proyectos Dev", "Engineering & Code": return L10n.t("macOS/Ordivo or Clients/API", "iOS/Ordivo o Clientes/API")
        case "Finanzas y Bancos", "Finance & Legal": return L10n.t("2026/Invoices", "2026/Facturas")
        default: return L10n.t("Subfolder or Level2/Level3", "Subcarpeta o Nivel2/Nivel3")
        }
    }
}

// MARK: - Intelligence: local learning, optional AI, rules

struct BrainDashboardView: View {
    @ObservedObject var appState: AppState
    @State private var newCategoryName: String = ""
    @State private var newRuleType: ExplicitRule.RuleMatchType = .keyword
    @State private var newRulePattern: String = ""
    @State private var newRuleCategory: String = "Proyectos Dev"

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                // Metrics Row
                HStack(spacing: 12) {
                    StatCard(title: L10n.t("Learned examples", "Ejemplos aprendidos"), value: "\(appState.totalSamples)")
                    StatCard(title: L10n.t("Auto-moved", "Movidos solos"), value: "\(appState.totalAutoMoves)")
                    StatCard(title: L10n.t("AI queries", "Consultas a la IA"), value: "\(appState.totalAICalls)")
                    StatCard(title: L10n.t("Fixed rules", "Reglas fijas"), value: "\(appState.explicitRules.count)")
                }

                // Local ML Auto-Move Controls
                GroupBox(L10n.t("Auto-move confident matches", "Mover solo lo que ya conoce")) {
                    VStack(alignment: .leading, spacing: 12) {
                        Toggle(L10n.t("Automatically move non-document files when confidence is high", "Mover solo los archivos que no son documentos cuando esté muy seguro"), isOn: $appState.settings.autoMoveEnabled)
                            .onChange(of: appState.settings.autoMoveEnabled) { _, _ in appState.persistSoon() }

                        HStack {
                            Text(L10n.t("Minimum confidence:", "Qué tan seguro debe estar:"))
                            Slider(value: $appState.settings.autoMoveConfidenceThreshold, in: 0.65...0.95, step: 0.01)
                                .frame(width: 180)
                                .onChange(of: appState.settings.autoMoveConfidenceThreshold) { _, _ in appState.persistSoon() }
                            Text("\(Int(appState.settings.autoMoveConfidenceThreshold * 100))%")
                                .font(.system(.body, design: .monospaced))
                        }

                        HStack {
                            Text(L10n.t("Examples needed before auto-moving:", "Ejemplos que necesita antes de mover solo:"))
                            Stepper("\(appState.settings.minExamplesForAutoMove)", value: $appState.settings.minExamplesForAutoMove, in: 1...8)
                                .onChange(of: appState.settings.minExamplesForAutoMove) { _, _ in appState.persistSoon() }
                        }

                        HStack {
                            Text(L10n.t("Floating card auto-dismiss:", "Tiempo que se ve la tarjeta flotante:"))
                            Stepper(L10n.t("\(appState.settings.popupAutoDismissSeconds) sec", "\(appState.settings.popupAutoDismissSeconds) seg"), value: $appState.settings.popupAutoDismissSeconds, in: 6...60, step: 2)
                                .onChange(of: appState.settings.popupAutoDismissSeconds) { _, _ in appState.persistSoon() }
                        }
                    }
                    .padding(8)
                }

                // Smart Auto-Renaming Section
                GroupBox(L10n.t("Smart clean filenames", "Nombres más claros")) {
                    VStack(alignment: .leading, spacing: 10) {
                        Toggle(L10n.t("Suggest & apply clean filenames automatically (protects code & dev repos)", "Sugerir y aplicar nombres limpios automáticamente (protege código y carpetas dev)"), isOn: $appState.settings.smartRenameEnabled)
                            .onChange(of: appState.settings.smartRenameEnabled) { _, _ in
                                appState.persist()
                                appState.refreshBatchRenameSuggestions()
                            }

                        if appState.settings.smartRenameEnabled {
                            Toggle(L10n.t("Rename only messy or cryptic names (IMG_, Screenshot, numbers, hashes)", "Renombrar solo nombres genéricos o crípticos (IMG_, Captura, números, hashes)"), isOn: $appState.settings.renameOnlyMessyNames)
                                .onChange(of: appState.settings.renameOnlyMessyNames) { _, _ in
                                    appState.persist()
                                    appState.refreshBatchRenameSuggestions()
                                }

                            Picker(L10n.t("Filename format:", "Formato de nombre:"), selection: $appState.settings.renameStyle) {
                                ForEach(RenameStyle.allCases, id: \.self) { style in
                                    Text(style.localizedName).tag(style)
                                }
                            }
                            .onChange(of: appState.settings.renameStyle) { _, _ in
                                appState.persist()
                                appState.refreshBatchRenameSuggestions()
                            }

                            Text(L10n.t("Never renames code projects, folders, or config/credential files. Undo restores the exact original name.", "Nunca renombra proyectos de desarrollo, carpetas ni archivos de código/credenciales. Deshacer restaura el nombre original exacto."))
                                .font(.system(size: 12.5))
                                .foregroundColor(.secondary)
                        }
                    }
                    .padding(8)
                }

                DiscardSettingsBox(appState: appState)

                // Direct 1-click macOS Microphone & Speech Permissions Shortcut
                GroupBox(L10n.t("Voice dictation", "Dictar con la voz")) {
                    HStack(spacing: 10) {
                        Image(systemName: "mic.badge.plus")
                            .font(.system(size: 20))
                            .foregroundColor(.cyan)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L10n.t("In Organize, click “Describe with voice” and say what a file is", "En Organizar, toca «Cuéntale qué es» y dilo con tus palabras"))
                                .font(.system(size: 13, weight: .semibold))
                            Text(L10n.t("If macOS blocks Microphone or Speech Recognition, open permissions here.", "Si macOS bloquea el micrófono o el dictado, abre aquí los permisos."))
                                .font(.system(size: 12.5))
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        Button(L10n.t("Mic Permission", "Permiso Micrófono")) {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        .controlSize(.small)
                        Button(L10n.t("Speech Permission", "Permiso Voz")) {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_SpeechRecognition") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        .controlSize(.small)
                    }
                    .padding(8)
                }

                // Hybrid AI Reinforcement Section
                GroupBox(L10n.t("Optional AI fallback when Ordivo is unsure", "Ayuda de una IA cuando Ordivo duda")) {
                    VStack(alignment: .leading, spacing: 12) {
                        Picker(L10n.t("AI Provider:", "Motor de IA:"), selection: $appState.settings.aiProvider) {
                            ForEach(AIProvider.allCases, id: \.self) { prov in
                                Text(prov.localizedName).tag(prov)
                            }
                        }
                        .onChange(of: appState.settings.aiProvider) { _, _ in
                            appState.persist()
                            appState.refreshSystemDetections()
                        }

                        if appState.settings.aiProvider == .ollama {
                            HStack {
                                Text("URL Ollama:")
                                TextField("http://localhost:11434", text: $appState.settings.ollamaBaseURL)
                                    .textFieldStyle(GlassTextFieldStyle())
                                    .frame(width: 210)
                                    .onChange(of: appState.settings.ollamaBaseURL) { _, _ in appState.persistSoon() }
                                Button("Detectar modelos") { appState.refreshSystemDetections() }
                                Button("Probar") {
                                    Task { await appState.testOllamaConnection() }
                                }
                                .buttonStyle(PrimaryPill())
                                .controlSize(.small)
                            }
                            HStack {
                                Text("Modelo:")
                                if !appState.detectedOllamaModels.isEmpty {
                                    Picker("", selection: $appState.settings.ollamaModel) {
                                        ForEach(appState.detectedOllamaModels, id: \.self) { m in
                                            let isVL = m.lowercased().contains("vl") || m.lowercased().contains("vision")
                                            Text(isVL ? "\(m) (Visión + Texto)" : "\(m) (Rápido)").tag(m)
                                        }
                                    }
                                    .labelsHidden()
                                    .frame(width: 235)
                                    .onChange(of: appState.settings.ollamaModel) { _, _ in appState.persistSoon() }
                                }
                                TextField("o escribe otro modelo...", text: $appState.settings.ollamaModel)
                                    .textFieldStyle(GlassTextFieldStyle())
                                    .frame(width: 190)
                                    .onChange(of: appState.settings.ollamaModel) { _, _ in appState.persistSoon() }
                            }
                            if !appState.ollamaStatusNote.isEmpty {
                                Text(appState.ollamaStatusNote)
                                    .font(.system(size: 12.5))
                                    .foregroundColor(appState.ollamaStatusNote.hasPrefix("✗") ? .orange : .green)
                            }
                        } else if appState.settings.aiProvider == .ollamaCloud {
                            Toggle("Usar vía mi Ollama local firmado (modelos :cloud sin API Key)", isOn: $appState.settings.ollamaCloudUseLocalProxy)
                                .onChange(of: appState.settings.ollamaCloudUseLocalProxy) { _, _ in
                                    appState.persist()
                                    appState.refreshSystemDetections()
                                }

                            if !appState.settings.ollamaCloudUseLocalProxy {
                                HStack {
                                    Text("Host Cloud:")
                                    TextField("https://ollama.com", text: $appState.settings.ollamaCloudBaseURL)
                                        .textFieldStyle(GlassTextFieldStyle())
                                        .frame(width: 200)
                                        .onChange(of: appState.settings.ollamaCloudBaseURL) { _, _ in appState.persistSoon() }
                                    Text("API Key:")
                                    SecureField("ollama_...", text: $appState.settings.ollamaAPIKey)
                                        .textFieldStyle(GlassTextFieldStyle())
                                        .frame(width: 210)
                                        .onChange(of: appState.settings.ollamaAPIKey) { _, _ in appState.persistSoon() }
                                    Button("Obtener Key") {
                                        if let url = URL(string: "https://ollama.com/settings/keys") {
                                            NSWorkspace.shared.open(url)
                                        }
                                    }
                                    .controlSize(.small)
                                }
                            }

                            HStack {
                                Text("Modelo Cloud:")
                                TextField("qwen3-vl:235b-cloud", text: $appState.settings.ollamaCloudModel)
                                    .textFieldStyle(GlassTextFieldStyle())
                                    .frame(width: 230)
                                    .onChange(of: appState.settings.ollamaCloudModel) { _, _ in appState.persistSoon() }

                                if !appState.detectedOllamaCloudModels.isEmpty {
                                    Picker("Detectados", selection: $appState.settings.ollamaCloudModel) {
                                        ForEach(appState.detectedOllamaCloudModels, id: \.self) { m in
                                            Text(m).tag(m)
                                        }
                                    }
                                    .frame(width: 195)
                                    .onChange(of: appState.settings.ollamaCloudModel) { _, _ in appState.persistSoon() }
                                }

                                Button("Detectar") { appState.refreshSystemDetections() }
                                    .controlSize(.small)
                                Button("Probar Cloud") {
                                    Task { await appState.testOllamaConnection() }
                                }
                                .buttonStyle(PrimaryPill())
                                .controlSize(.small)
                            }

                            // Quick presets for top Ollama Cloud models
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    Text("Modelos recomendados:")
                                        .font(.system(size: 12.5))
                                        .foregroundColor(.secondary)
                                    ForEach(["qwen3-vl:235b-cloud", "gpt-oss:120b-cloud", "deepseek-v3.1:671b-cloud", "qwen3-coder:480b-cloud", "kimi-k2:1t-cloud"], id: \.self) { preset in
                                        Button(preset) {
                                            appState.settings.ollamaCloudModel = preset
                                            appState.persist()
                                        }
                                        .controlSize(.small)
                                        .buttonStyle(GhostPill())
                                    }
                                }
                            }

                            if !appState.ollamaStatusNote.isEmpty {
                                Text(appState.ollamaStatusNote)
                                    .font(.system(size: 12.5))
                                    .foregroundColor(appState.ollamaStatusNote.hasPrefix("✗") ? .orange : .green)
                            }
                        } else if appState.settings.aiProvider == .gemini {
                            HStack {
                                Text("Gemini API Key:")
                                SecureField("AIza...", text: $appState.settings.geminiAPIKey)
                                    .textFieldStyle(GlassTextFieldStyle())
                                    .frame(width: 280)
                                    .onChange(of: appState.settings.geminiAPIKey) { _, _ in appState.persistSoon() }
                            }
                            HStack {
                                Text("Modelo:")
                                TextField("gemini-2.5-flash", text: $appState.settings.geminiModel)
                                    .textFieldStyle(GlassTextFieldStyle())
                                    .frame(width: 200)
                                    .onChange(of: appState.settings.geminiModel) { _, _ in appState.persistSoon() }
                            }
                        }

                        if appState.settings.aiProvider != .none {
                            Toggle("Consultar solo Ollama local automáticamente si la confianza ML es menor al \(Int(appState.settings.aiConfidenceThreshold * 100))%", isOn: $appState.settings.aiAutoAssistBelowConfidence)
                                .onChange(of: appState.settings.aiAutoAssistBelowConfidence) { _, _ in appState.persistSoon() }

                            VStack(alignment: .leading, spacing: 4) {
                                Text("Sobre ti (se envía a la IA que elijas):")
                                    .font(.system(size: 13, weight: .semibold))
                                TextEditor(text: $appState.settings.userContext)
                                    .font(.system(size: 12))
                                    .scrollContentBackground(.hidden)
                                    .frame(height: 82)
                                    .padding(8)
                                    .glassField()
                                    .onChange(of: appState.settings.userContext) { _, _ in appState.persistSoon() }
                            }

                            Text("Destilación automática: cada sugerencia de Ollama/IA que apruebes entrena al ML local para resolver archivos futuros en milisegundos.")
                                .font(.system(size: 12.5))
                                .foregroundColor(.secondary)
                        }
                    }
                    .padding(8)
                }

                // Categories & Learned Features
                GroupBox(L10n.t("What Ordivo learned per folder", "Lo que ha aprendido de cada carpeta")) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            TextField(L10n.t("New category (e.g., Clients, University, Freelance)…", "Nueva categoría (ej: Clientes, Universidad, Freelance)..."), text: $newCategoryName)
                                .textFieldStyle(GlassTextFieldStyle())
                            Button(L10n.t("Add", "Agregar")) {
                                appState.addCategory(name: newCategoryName)
                                newCategoryName = ""
                            }
                            .disabled(newCategoryName.trimmingCharacters(in: .whitespaces).isEmpty)
                        }

                        ForEach(appState.categories) { cat in
                            HStack(spacing: 10) {
                                Image(systemName: cat.icon)
                                    .foregroundColor(Color(hex: cat.colorHex))
                                    .frame(width: 20)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(cat.name)
                                        .font(.system(size: 14, weight: .semibold))
                                    let learned = appState.classifier.topLearnedFeatures(for: cat.name, limit: 6)
                                    Text(learned.isEmpty ? L10n.t("No personal examples yet (using built-in heuristics)", "Sin ejemplos propios aún (usa heurística inicial)") : L10n.t("Learned: \(learned.joined(separator: ", "))", "Aprendido: \(learned.joined(separator: ", "))"))
                                        .font(.system(size: 12))
                                        .foregroundColor(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                Text(L10n.t("\(appState.classifier.sampleCount(for: cat.name)) ex.", "\(appState.classifier.sampleCount(for: cat.name)) ejs"))
                                    .font(.system(size: 12))
                                    .foregroundColor(.secondary)
                                if appState.categories.count > 2 && cat.name != "Otros" {
                                    Button(role: .destructive) {
                                        appState.deleteCategory(name: cat.name)
                                    } label: {
                                        Image(systemName: "trash")
                                            .font(.system(size: 12))
                                    }
                                    .buttonStyle(.plain)
                                    .foregroundColor(.secondary)
                                }
                            }
                            .padding(.vertical, 3)
                        }
                    }
                    .padding(8)
                }

                // MCP Server Integration
                GroupBox(L10n.t("Connect AI Assistant (MCP)", "Conectar mi IA (MCP)")) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(L10n.t("Connect Ordivo directly to Antigravity, Claude Desktop, Cursor, or any MCP client with zero external servers or Node.js. Your AI can inspect folders, find SHA-256 duplicates, clean caches, and organize files with live UI refresh.", "Conecta Ordivo directamente a Antigravity, Claude Desktop, Cursor o cualquier cliente MCP sin servidores externos ni Node.js. Tu IA podrá consultar tu estructura, buscar duplicados SHA-256, limpiar cachés y organizar archivos con refresco en vivo."))
                            .font(.system(size: 12.5))
                            .foregroundColor(.secondary)

                        Toggle(L10n.t("MCP Read-Only Mode (blocks moves and cleanup from external clients)", "Modo Solo Lectura MCP (bloquea movimientos y limpieza desde clientes externos)"), isOn: $appState.settings.mcpReadOnlyMode)
                            .font(.system(size: 13))
                            .tint(OrdivoTheme.coral)
                            .onChange(of: appState.settings.mcpReadOnlyMode) { _, _ in appState.persist() }

                        HStack(spacing: 8) {
                            ForEach(MCPClientApp.allCases) { client in
                                let connected = appState.mcpClientStatus[client] ?? false
                                Button {
                                    appState.toggleMCPClient(client)
                                } label: {
                                    Label(
                                        connected ? "✓ \(client.rawValue)" : L10n.t("Connect \(client.rawValue)", "Conectar \(client.rawValue)"),
                                        systemImage: client.icon
                                    )
                                    .font(.system(size: 12, weight: .semibold))
                                }
                                .buttonStyle(GhostPill())
                                .tint(connected ? .green : OrdivoTheme.cyan)
                                .controlSize(.small)
                                .help(connected ? L10n.t("Click to disconnect Ordivo from \(client.rawValue)", "Haz clic para desconectar Ordivo de \(client.rawValue)") : L10n.t("Automatically registers Ordivo --mcp in \(client.configPath) (creates .bak backup first)", "Registra Ordivo --mcp automáticamente en \(client.configPath) (crea backup .bak antes)"))
                            }

                            Spacer()

                            Button {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(MCPClientRegistrar.shared.snippetJSON, forType: .string)
                                appState.statusBanner = L10n.t("✓ Ordivo MCP JSON config copied to clipboard.", "✓ Configuración JSON de Ordivo MCP copiada al portapapeles.")
                            } label: {
                                Label(L10n.t("Copy MCP JSON", "Copiar JSON MCP"), systemImage: "doc.on.doc")
                            }
                            .controlSize(.small)
                        }

                        Text(L10n.t("Native command: \(MCPClientRegistrar.shared.executablePath) --mcp · 12 safe tools (ordivo_*)", "Comando nativo: \(MCPClientRegistrar.shared.executablePath) --mcp · 12 herramientas seguras (ordivo_*)"))
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .padding(8)
                }

                // Explicit Rules Manager
                GroupBox(L10n.t("Fixed rules", "Reglas fijas")) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Picker("", selection: $newRuleType) {
                                ForEach(ExplicitRule.RuleMatchType.allCases, id: \.self) { t in
                                    Text(t.localizedName).tag(t)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 145)

                            TextField(L10n.t("e.g., stripe, github.com, pkpass", "Ej: wompi, github.com, pkpass"), text: $newRulePattern)
                                .textFieldStyle(GlassTextFieldStyle())

                            Picker("", selection: $newRuleCategory) {
                                ForEach(appState.categories) { cat in
                                    Text(cat.name).tag(cat.name)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 165)

                            Button(L10n.t("Add rule", "Crear regla")) {
                                appState.addExplicitRule(matchType: newRuleType, pattern: newRulePattern, category: newRuleCategory)
                                newRulePattern = ""
                            }
                            .disabled(newRulePattern.trimmingCharacters(in: .whitespaces).isEmpty)
                        }

                        if appState.explicitRules.isEmpty {
                            Text(L10n.t("No fixed rules yet. You can also create one by checking “Always apply to similar files” on the floating download card.", "Aún no tienes reglas fijas. También puedes crearlas marcando 'Auto-mover similares' en la tarjeta flotante."))
                                .font(.system(size: 12.5))
                                .foregroundColor(.secondary)
                        } else {
                            ForEach(appState.explicitRules) { rule in
                                HStack {
                                    Text(rule.matchType.localizedName)
                                        .font(.system(size: 12.5))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color.accentColor.opacity(0.15), in: Capsule())
                                    Text("\"\(rule.pattern)\"")
                                        .font(.system(size: 13, weight: .semibold, design: .monospaced))
                                    Image(systemName: "arrow.right")
                                        .font(.system(size: 12.5))
                                        .foregroundColor(.secondary)
                                    Text(rule.targetCategory)
                                        .font(.system(size: 13, weight: .medium))
                                    Spacer()
                                    Button {
                                        appState.removeExplicitRule(id: rule.id)
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .foregroundColor(.secondary)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    .padding(8)
                }
            }
            .padding(.bottom, 24)
        }
    }
}

struct StatCard: View {
    let title: String
    let value: String
    @Environment(\.look) private var look

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value).font(.system(size: 30, weight: .bold)).monospacedDigit()
            Text(title).font(.system(size: 13)).foregroundStyle(look.soft).lineLimit(1)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass(radius: 18)
    }
}

// MARK: - Disk and cloud: destination, Google Drive, iCloud, Google Cloud Storage

struct StorageAndCloudView: View {
    @ObservedObject var appState: AppState

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                // External Drive & Destination Card
                GroupBox(L10n.t("Where organized files are stored", "Dónde se guarda lo ordenado")) {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 12) {
                            Image(systemName: appState.isDestinationMounted ? "externaldrive.fill.badge.checkmark" : "externaldrive.badge.exclamationmark")
                                .font(.system(size: 28))
                                .foregroundColor(appState.isDestinationMounted ? .cyan : .orange)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(appState.organizer.destinationVolumeName(rootPath: appState.settings.destinationRootPath))
                                    .font(.system(size: 15, weight: .semibold))
                                Text(appState.settings.destinationRootPath)
                                    .font(.system(size: 13, design: .monospaced))
                                    .foregroundColor(.secondary)
                                Text(appState.isDestinationMounted
                                     ? L10n.t("Connected · Free space: \(appState.destinationFreeSpace)", "Conectado · Espacio libre: \(appState.destinationFreeSpace)")
                                     : L10n.t("Disconnected · Ordivo queues downloads safely until connected.", "Desconectado · Ordivo guardará descargas en cola segura hasta que lo conectes."))
                                    .font(.system(size: 12.5))
                                    .foregroundColor(appState.isDestinationMounted ? .green : .orange)
                            }
                            Spacer()
                            Button(L10n.t("Choose folder…", "Elegir carpeta...")) {
                                pickFolder(current: appState.settings.destinationRootPath) { path in
                                    appState.updateDestinationRoot(path)
                                }
                            }
                            Button(L10n.t("Open in Finder", "Abrir en Finder")) {
                                NSWorkspace.shared.open(URL(fileURLWithPath: appState.settings.destinationRootPath))
                            }
                            .disabled(!appState.isDestinationMounted)
                        }

                        if !appState.stagedItems.isEmpty {
                            Divider()
                            HStack {
                                Image(systemName: "clock.badge.checkmark")
                                    .foregroundColor(.orange)
                                Text(L10n.t("\(appState.stagedItems.count) queued files waiting for external drive.", "\(appState.stagedItems.count) archivos en cola esperando el disco externo."))
                                    .font(.system(size: 13, weight: .medium))
                                Spacer()
                                Button(L10n.t("Transfer to drive now", "Transferir al disco ahora")) {
                                    appState.flushStagedQueueIfPossible()
                                }
                                .buttonStyle(PrimaryPill())
                                .disabled(!appState.isDestinationMounted)
                            }
                        }

                        Divider()

                        Toggle(L10n.t("Launch Ordivo automatically at macOS login", "Iniciar Ordivo automáticamente al encender el Mac"), isOn: Binding(
                            get: { appState.settings.launchAtLogin },
                            set: { appState.setLaunchAtLogin($0) }
                        ))

                        Toggle(L10n.t("If an identical file is already saved, move the duplicate to Trash", "Si un archivo ya está guardado e idéntico, enviar la copia repetida a la Papelera (o a la de Google Drive si viene de ahí)"), isOn: $appState.settings.deduplicateBySHA256)
                            .tint(OrdivoTheme.iris)
                            .onChange(of: appState.settings.deduplicateBySHA256) { _, _ in appState.persist() }
                    }
                    .padding(10)
                }

                // Multi-Destination Redundant Cloud Backup Card (Google Drive + iCloud Drive + Google Cloud Storage simultaneously!)
                GroupBox(L10n.t("Cloud backup (3-2-1)", "Respaldo en la nube")) {
                    VStack(alignment: .leading, spacing: 14) {
                        Text(L10n.t("You can enable multiple destinations at once. Ordivo backs up your archive incrementally to each.", "Puedes activar varios a la vez. Ordivo copia tu disco a cada uno."))
                            .font(.system(size: 12.5))
                            .foregroundColor(.secondary)

                        // Channel 1: Google Drive
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Toggle(isOn: $appState.settings.googleDriveSyncEnabled) {
                                    Label("Google Drive", systemImage: "externaldrive.badge.icloud")
                                        .font(.system(size: 14, weight: .semibold))
                                }
                                .onChange(of: appState.settings.googleDriveSyncEnabled) { _, _ in appState.persistSoon() }
                                Spacer()
                            }
                            if let st = appState.cloudChannelStatus["gdrive"] {
                                Text(st)
                                    .font(.system(size: 12.5)).monospacedDigit()
                                    .foregroundColor(st.hasPrefix("✓") ? .green : (appState.isSyncingCloud ? .cyan : .orange))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            if appState.settings.googleDriveSyncEnabled {
                                HStack {
                                    TextField("Ruta en Google Drive...", text: $appState.settings.googleDriveFolderPath)
                                        .textFieldStyle(GlassTextFieldStyle())
                                        .font(.system(size: 12))
                                        .onChange(of: appState.settings.googleDriveFolderPath) { _, _ in appState.persistSoon() }
                                    Button("Elegir...") {
                                        pickFolder(current: appState.settings.googleDriveFolderPath) { path in
                                            appState.settings.googleDriveFolderPath = path
                                            appState.persist()
                                        }
                                    }
                                    .controlSize(.small)
                                }
                            }
                        }
                        .padding(10)
                        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 9))

                        // Channel 2: iCloud Drive
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Toggle(isOn: $appState.settings.iCloudSyncEnabled) {
                                    Label("iCloud Drive", systemImage: "icloud.fill")
                                        .font(.system(size: 14, weight: .semibold))
                                }
                                .onChange(of: appState.settings.iCloudSyncEnabled) { _, _ in appState.persistSoon() }
                                Spacer()
                            }
                            if let st = appState.cloudChannelStatus["icloud"] {
                                Text(st)
                                    .font(.system(size: 12.5)).monospacedDigit()
                                    .foregroundColor(st.hasPrefix("✓") ? .green : (appState.isSyncingCloud ? .cyan : .orange))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            if appState.settings.iCloudSyncEnabled {
                                HStack {
                                    TextField("Ruta en iCloud Drive...", text: $appState.settings.iCloudFolderPath)
                                        .textFieldStyle(GlassTextFieldStyle())
                                        .font(.system(size: 12))
                                        .onChange(of: appState.settings.iCloudFolderPath) { _, _ in appState.persistSoon() }
                                    Button("Elegir...") {
                                        pickFolder(current: appState.settings.iCloudFolderPath) { path in
                                            appState.settings.iCloudFolderPath = path
                                            appState.persist()
                                        }
                                    }
                                    .controlSize(.small)
                                }

                                Toggle(L10n.t("Save iCloud quota: exclude heavy videos (.mp4/.mov), installers (.dmg/.zip), and Media & Archive", "Ahorro de cuota iCloud: excluir videos pesados (.mp4/.mov), instaladores (.dmg/.zip) y Recursos y Archivo"), isOn: $appState.settings.iCloudExcludeHeavyMedia)
                                    .font(.system(size: 12))
                                    .tint(OrdivoTheme.cyan)
                                    .onChange(of: appState.settings.iCloudExcludeHeavyMedia) { _, _ in appState.persistSoon() }
                            }
                        }
                        .padding(10)
                        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 9))

                        // Channel 3: Google Cloud Storage (rclone or gcloud)
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Toggle(isOn: $appState.settings.gcsSyncEnabled) {
                                    Label("Google Cloud Storage", systemImage: "server.rack")
                                        .font(.system(size: 14, weight: .semibold))
                                }
                                .onChange(of: appState.settings.gcsSyncEnabled) { _, _ in appState.persistSoon() }
                                Spacer()
                            }
                            if let st = appState.cloudChannelStatus["gcs"] {
                                Text(st)
                                    .font(.system(size: 12.5)).monospacedDigit()
                                    .foregroundColor(st.hasPrefix("✓") ? .green : (appState.isSyncingCloud ? .cyan : .orange))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            if appState.settings.gcsSyncEnabled {
                                Toggle("Usar gcloud CLI en lugar de rclone", isOn: $appState.settings.gcsUseGcloudCLI)
                                    .font(.system(size: 12))
                                    .onChange(of: appState.settings.gcsUseGcloudCLI) { _, _ in appState.persistSoon() }

                                if appState.settings.gcsUseGcloudCLI {
                                    TextField("gs://tu-bucket/Organizado", text: $appState.settings.gcsBucketURI)
                                        .textFieldStyle(GlassTextFieldStyle())
                                        .font(.system(size: 12))
                                        .onChange(of: appState.settings.gcsBucketURI) { _, _ in appState.persistSoon() }
                                } else {
                                    TextField("gcs:tu-bucket/Organizado", text: $appState.settings.gcsRcloneRemote)
                                        .textFieldStyle(GlassTextFieldStyle())
                                        .font(.system(size: 12))
                                        .onChange(of: appState.settings.gcsRcloneRemote) { _, _ in appState.persistSoon() }
                                    if !appState.detectedRcloneRemotes.isEmpty {
                                        Text("Remotos rclone detectados: \(appState.detectedRcloneRemotes.joined(separator: ", "))")
                                            .font(.system(size: 12.5))
                                            .foregroundColor(.green)
                                    } else {
                                        Text("rclone está instalado. Conecta tu bucket GCS ejecutando en Terminal: rclone config")
                                            .font(.system(size: 12.5))
                                            .foregroundColor(.secondary)
                                    }
                                }
                            }
                        }
                        .padding(10)
                        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 9))

                        Divider()

                        Toggle(L10n.t("Exclude heavy dev build folders in cloud (node_modules, .next, build, .venv, DerivedData)", "Excluir carpetas pesadas de build en la nube (node_modules, .next, build, .venv, DerivedData)"), isOn: $appState.settings.excludeDevBuildArtifactsOnCloud)
                            .onChange(of: appState.settings.excludeDevBuildArtifactsOnCloud) { _, _ in appState.persistSoon() }

                        Toggle(L10n.t("Automatically back up to active destinations after organizing", "Respaldar automáticamente en todos los destinos activos después de organizar"), isOn: $appState.settings.autoSyncCloudAfterOrganize)
                            .onChange(of: appState.settings.autoSyncCloudAfterOrganize) { _, _ in appState.persistSoon() }
                        Text(L10n.t("Uploads in space-safe batches while keeping \(CloudBackup.Limits().reserve.asFileSize) free on your Mac and evicting uploaded local copies. Asks first if more than \(CloudBackup.Limits().asksAbove.asFileSize) is pending.", "Copia poco a poco y deja siempre \(CloudBackup.Limits().reserve.asFileSize) libres en el Mac: cuando un archivo ya está en la nube, libera su copia local. Si por su cuenta encuentra más de \(CloudBackup.Limits().asksAbove.asFileSize) sin respaldar, te pregunta antes."))
                            .font(.system(size: 12.5)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)

                        HStack(spacing: 12) {
                            if appState.isSyncingCloud {
                                if let fraction = appState.cloudProgress?.fraction {
                                    ProgressView(value: fraction).tint(OrdivoTheme.cyan).frame(maxWidth: 260)
                                } else {
                                    ProgressView().controlSize(.small)
                                }
                                Button(L10n.t("Stop", "Detener")) { appState.stopCloudBackup() }
                                    .buttonStyle(GhostPill())
                                    .disabled(appState.cloudStop.isOn)
                            } else {
                                Button {
                                    Task { await appState.runCloudBackupNow() }
                                } label: {
                                    Label(L10n.t("Back up to \(appState.settings.activeCloudDestinationCount) active destination(s) now", "Respaldar en \(appState.settings.activeCloudDestinationCount) destinos activos ahora"), systemImage: "icloud.and.arrow.up.fill")
                                }
                                .buttonStyle(PrimaryPill())
                                .disabled(!appState.isDestinationMounted || appState.settings.activeCloudDestinationCount == 0)
                            }
                            if !appState.cloudStatusMessage.isEmpty {
                                Text(appState.cloudStatusMessage)
                                    .font(.system(size: 12.5))
                                    .foregroundColor(.secondary)
                            }
                        }

                        if !appState.cloudLogLines.isEmpty {
                            ScrollView {
                                VStack(alignment: .leading, spacing: 2) {
                                    ForEach(Array(appState.cloudLogLines.enumerated()), id: \.offset) { _, line in
                                        Text(line)
                                            .font(.system(size: 12, design: .monospaced))
                                            .foregroundColor(.secondary)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                }
                                .padding(8)
                            }
                            .frame(height: 120)
                            .background(Color.black.opacity(0.2), in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                    .padding(10)
                }

                // Smart Git Repository Cloud Exclusion (Espejo Ligero con REPO_EN_GIT.md)
                GroupBox(L10n.t("Git repositories in cloud", "Repositorios Git en la nube")) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(L10n.t("If a heavy repository already lives on GitHub/GitLab, exclude it from cloud upload: Ordivo keeps its folder and writes a lightweight 1 KB `REPO_EN_GIT.md` manifest with remote, branch, commit, and `git clone` command.", "Si un repositorio pesado ya vive en GitHub/GitLab, exclúyelo del peso de la nube: Ordivo deja su carpeta exacta y una ficha `REPO_EN_GIT.md` (~1 KB) con el remoto, rama, último commit y comando `git clone` para conservar toda tu estructura sin gastar gigas."))
                            .font(.system(size: 12.5))
                            .foregroundColor(.secondary)

                        Toggle(L10n.t("Write lightweight REPO_EN_GIT.md manifest in cloud for excluded repos", "Crear ficha ligera REPO_EN_GIT.md dentro de la nube para cada repo excluido (conserva la estructura de carpetas)"), isOn: $appState.settings.cloudWriteGitManifestStubs)
                            .font(.system(size: 13))
                            .tint(OrdivoTheme.cyan)
                            .onChange(of: appState.settings.cloudWriteGitManifestStubs) { _, _ in appState.persistSoon() }

                        HStack(spacing: 8) {
                            Button {
                                appState.scanGitReposForCloud()
                            } label: {
                                if appState.isScanningGitRepos {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Label(appState.discoveredGitRepos.isEmpty ? L10n.t("Scan Git repos on drive", "Escanear repos Git en Disco Externo") : L10n.t("Rescan Git repos (\(appState.discoveredGitRepos.count))", "Re-escanear repos Git (\(appState.discoveredGitRepos.count))"), systemImage: "arrow.triangle.branch")
                                }
                            }
                            .controlSize(.small)
                            .disabled(appState.isScanningGitRepos || !appState.isDestinationMounted)

                            if !appState.discoveredGitRepos.isEmpty {
                                Button {
                                    appState.excludeHeavyRemoteGitRepos(minMB: 50)
                                } label: {
                                    Label(L10n.t("Exclude heavy remote repos (>50 MB)", "Excluir pesados con GitHub (>50 MB)"), systemImage: "sparkles")
                                }
                                .controlSize(.small)
                                .tint(OrdivoTheme.iris)
                            }

                            Spacer()

                            if !appState.settings.cloudExcludedGitRepoRelativePaths.isEmpty {
                                Text("\(appState.settings.cloudExcludedGitRepoRelativePaths.count) en Espejo Ligero")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundColor(OrdivoTheme.cyan)
                            }
                        }

                        if !appState.discoveredGitRepos.isEmpty {
                            let savedBytes = appState.discoveredGitRepos
                                .filter { appState.isGitRepoExcludedFromCloud($0.relativePath) }
                                .reduce(Int64(0)) { $0 + $1.sizeBytes }
                            if savedBytes > 0 {
                                Text("Ahorro estimado en la nube: \(ByteCountFormatter.string(fromByteCount: savedBytes, countStyle: .file)) (tu copia completa sigue intacta en Disco Externo + GitHub).")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundColor(OrdivoTheme.cyan)
                            }

                            ScrollView {
                                VStack(spacing: 6) {
                                    ForEach(appState.discoveredGitRepos) { repo in
                                        let isExcluded = appState.isGitRepoExcludedFromCloud(repo.relativePath)
                                        HStack(spacing: 10) {
                                            Toggle("", isOn: Binding(
                                                get: { isExcluded },
                                                set: { _ in appState.toggleGitRepoCloudExclusion(repo.relativePath) }
                                            ))
                                            .toggleStyle(DotCheck(showsLabel: false))

                                            VStack(alignment: .leading, spacing: 2) {
                                                HStack(spacing: 6) {
                                                    Text(repo.name)
                                                        .font(.system(size: 13, weight: .semibold))
                                                    Text(repo.branch)
                                                        .font(.system(size: 12, design: .monospaced))
                                                        .padding(.horizontal, 5)
                                                        .padding(.vertical, 1)
                                                        .background(OrdivoTheme.iris.opacity(0.18), in: Capsule())
                                                    if repo.hasRemote {
                                                        Label("Con remoto Git", systemImage: "checkmark.icloud")
                                                            .font(.system(size: 12, weight: .medium))
                                                            .foregroundColor(.green)
                                                    } else {
                                                        Label("Solo local (sin remoto)", systemImage: "exclamationmark.triangle.fill")
                                                            .font(.system(size: 12, weight: .medium))
                                                            .foregroundColor(OrdivoTheme.coral)
                                                    }
                                                }
                                                Text(repo.relativePath)
                                                    .font(.system(size: 12, design: .monospaced))
                                                    .foregroundColor(.secondary)
                                                    .lineLimit(1)
                                                    .truncationMode(.middle)
                                            }
                                            Spacer()
                                            VStack(alignment: .trailing, spacing: 2) {
                                                Text(ByteCountFormatter.string(fromByteCount: repo.sizeBytes, countStyle: .file))
                                                    .font(.system(size: 12, weight: .bold))
                                                    .foregroundColor(isExcluded ? OrdivoTheme.cyan : .primary)
                                                Text(isExcluded ? "Solo ficha 1 KB" : "Subida completa")
                                                    .font(.system(size: 12))
                                                    .foregroundColor(.secondary)
                                            }
                                        }
                                        .padding(8)
                                        .background(
                                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                .fill(isExcluded ? OrdivoTheme.cyan.opacity(0.08) : Color.primary.opacity(0.03))
                                        )
                                    }
                                }
                            }
                            .frame(maxHeight: 260)
                        }
                    }
                    .padding(10)
                }
            }
            .padding(.bottom, 24)
        }
    }

    private func pickFolder(current: String, onSelect: (String) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        if !current.isEmpty {
            panel.directoryURL = URL(fileURLWithPath: current)
        }
        if panel.runModal() == .OK, let url = panel.url {
            onSelect(url.path)
        }
    }
}

// MARK: - Check what is already organized

struct FolderAuditorView: View {
    @ObservedObject var appState: AppState
    @State private var selectedScope: String = "Todos los pilares"
    @State private var showConfirmRelocate: Bool = false
    @Environment(\.look) private var look

    private var selectedFindingsCount: Int {
        appState.auditFindings.filter { $0.isSelected }.count
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: 12) {
                Text(L10n.t("Ordivo reviews already-organized files and flags anything that looks misplaced. Never touches Git repositories.", "Ordivo repasa lo que ya está guardado y te dice si algo parece fuera de lugar. Nunca toca repositorios Git."))
                    .font(.system(size: 14))
                    .foregroundStyle(look.soft)
                Spacer()

                Picker(L10n.t("Scope", "Ámbito"), selection: $selectedScope) {
                    Text(L10n.t("All folders", "Todas las carpetas")).tag("Todos los pilares")
                    ForEach(appState.categories) { cat in
                        Text(cat.name).tag(cat.name)
                    }
                }
                .labelsHidden()
                .frame(width: 175)
                .controlSize(.small)

                Button {
                    appState.runFolderAudit(focusCategory: selectedScope)
                } label: {
                    if appState.isAuditingFolders {
                        ProgressView().controlSize(.small)
                    } else {
                        Text(L10n.t("Audit now", "Revisar ahora"))
                    }
                }
                .disabled(appState.isAuditingFolders || appState.isRelocatingAudit || !appState.isDestinationMounted)

                Button {
                    showConfirmRelocate = true
                } label: {
                    Text(L10n.t("Move \(selectedFindingsCount)", "Mover \(selectedFindingsCount)"))
                }
                .buttonStyle(PrimaryPill())
                .disabled(selectedFindingsCount == 0 || appState.isAuditingFolders || appState.isRelocatingAudit)
            }
            .padding(.bottom, 16)

            if !appState.auditStatusMessage.isEmpty {
                HStack(spacing: 8) {
                    if appState.isAuditingFolders || appState.isRelocatingAudit {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "checkmark.shield.fill")
                            .foregroundColor(OrdivoTheme.cyan)
                    }
                    Text(appState.auditStatusMessage)
                        .font(.system(size: 13, weight: .medium))
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            if appState.isAuditingFolders {
                VStack(spacing: 12) {
                    ProgressView()
                    Text(L10n.t("Evaluating files outside .git repositories without folder bias…", "Evaluando cada archivo fuera de repositorios .git sin sesgo de carpeta..."))
                        .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if appState.auditFindings.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "checklist.checked")
                        .font(.system(size: 44, weight: .light))
                        .foregroundStyle(look.accent)
                    Text(L10n.t("Is everything still in the right place?", "¿Todo sigue en su lugar?"))
                        .font(.system(size: 22, weight: .semibold))
                    Text(L10n.t("Click “Audit now” to inspect misplaced files and suggested folders. Every move can be undone.", "Toca «Revisar ahora». Verás dónde está cada archivo dudoso y dónde estaría mejor, y podrás deshacer cualquier cambio."))
                        .font(.system(size: 12.5))
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 480)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(appState.auditFindings) { finding in
                        HStack(alignment: .top, spacing: 10) {
                            Toggle("", isOn: Binding(
                                get: { appState.auditFindings.first(where: { $0.id == finding.id })?.isSelected ?? false },
                                set: { val in
                                    if let idx = appState.auditFindings.firstIndex(where: { $0.id == finding.id }) {
                                        appState.auditFindings[idx].isSelected = val
                                    }
                                }
                            ))
                            .toggleStyle(DotCheck(showsLabel: false))

                            FileThumbnailView(url: finding.url, size: 32)

                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Text(finding.filename)
                                        .font(.system(size: 14, weight: .semibold))
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    Text("\(Int(finding.confidence * 100))%")
                                        .font(.system(size: 12, weight: .bold))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 1)
                                        .background(OrdivoTheme.coral.opacity(0.2), in: Capsule())
                                        .foregroundColor(OrdivoTheme.coral)
                                    Spacer()
                                    Button {
                                        QuickLookWindowManager.shared.openPreview(for: finding.url)
                                    } label: {
                                        Image(systemName: "eye")
                                            .font(.system(size: 12))
                                    }
                                    .buttonStyle(GhostPill())
                                    .controlSize(.small)
                                    .help(L10n.t("Preview with Quick Look", "Previsualizar con Quick Look"))

                                    Button(L10n.t("✓ Looks right here", "✓ Está bien aquí")) {
                                        appState.confirmAuditFindingIsCorrect(finding.id)
                                    }
                                    .buttonStyle(GhostPill())
                                    .controlSize(.small)
                                    .help(L10n.t("Confirm current location is right and train local ML", "Confirma que está en su lugar correcto y entrena al ML"))
                                }

                                HStack(spacing: 6) {
                                    Text(L10n.t("Current: \(finding.currentRelativePath)", "Actual: \(finding.currentRelativePath)"))
                                        .font(.system(size: 12, design: .monospaced))
                                        .foregroundColor(OrdivoTheme.coral)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }

                                HStack(spacing: 6) {
                                    Text(L10n.t("Suggested:", "Sugerido:"))
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundColor(OrdivoTheme.cyan)
                                    Picker("", selection: Binding(
                                        get: { finding.suggestedCategory },
                                        set: { newCat in
                                            if let idx = appState.auditFindings.firstIndex(where: { $0.id == finding.id }) {
                                                appState.auditFindings[idx].suggestedCategory = newCat
                                                appState.auditFindings[idx].suggestedSubtopic = appState.classifier.predictSubtopic(features: finding.features, inCategory: newCat)
                                            }
                                        }
                                    )) {
                                        ForEach(appState.categories) { c in
                                            Text(c.name).tag(c.name)
                                        }
                                    }
                                    .labelsHidden()
                                    .controlSize(.small)
                                    .frame(maxWidth: 165)

                                    let subs = appState.classifier.subtopics(for: finding.suggestedCategory)
                                    if !subs.isEmpty {
                                        Picker("", selection: Binding(
                                            get: { finding.suggestedSubtopic ?? "" },
                                            set: { newSub in
                                                if let idx = appState.auditFindings.firstIndex(where: { $0.id == finding.id }) {
                                                    appState.auditFindings[idx].suggestedSubtopic = newSub.isEmpty ? nil : newSub
                                                }
                                            }
                                        )) {
                                            Text("General").tag("")
                                            ForEach(subs, id: \.self) { s in
                                                Text(s).tag(s)
                                            }
                                        }
                                        .labelsHidden()
                                        .controlSize(.small)
                                        .frame(maxWidth: 210)
                                    }
                                }

                                Text(L10n.t("Reason: \(finding.reason)", "Motivo: \(finding.reason)"))
                                    .font(.system(size: 12))
                                    .foregroundColor(.secondary)
                            }
                        }
                        .padding(.vertical, 8)
                        .listRowBackground(Color.clear)
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
        .alert(L10n.t("Relocate \(selectedFindingsCount) selected files?", "¿Reubicar \(selectedFindingsCount) archivos seleccionados?"), isPresented: $showConfirmRelocate) {
            Button(L10n.t("Cancel", "Cancelar"), role: .cancel) {}
            Button(L10n.t("Relocate now", "Reubicar ahora")) {
                Task { await appState.relocateSelectedAuditFindings() }
            }
        } message: {
            Text(L10n.t("Each file moves with SHA-256 verification to its suggested folder and is logged in History with Undo.", "Cada archivo se moverá con verificación SHA-256 a su carpeta sugerida y quedará registrado en Historial y Deshacer."))
        }
    }
}
