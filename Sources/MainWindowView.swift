import SwiftUI
import AppKit

enum DashboardTab: String, CaseIterable, Identifiable {
    case home = "Inicio"
    case organize = "Organizar"
    case search = "Buscar"
    case people = "Personas"
    case space = "Espacio"
    case history = "Historial"
    case settings = "Ajustes"

    static let main: [DashboardTab] = [.home, .organize, .search, .people, .space, .history]

    var id: String { rawValue }
    var localizedTitle: String {
        switch self {
        case .home: return L10n.t("Home", "Inicio")
        case .organize: return L10n.t("Organize", "Organizar")
        case .search: return L10n.t("Search", "Buscar")
        case .people: return L10n.t("People", "Personas")
        case .space: return L10n.t("Space", "Espacio")
        case .history: return L10n.t("History", "Historial")
        case .settings: return L10n.t("Settings", "Ajustes")
        }
    }
    var icon: String {
        switch self {
        case .home: return "house"
        case .organize: return "folder"
        case .search: return "magnifyingglass"
        case .people: return "person.2"
        case .space: return "internaldrive"
        case .history: return "clock.arrow.circlepath"
        case .settings: return "slider.horizontal.3"
        }
    }
    var look: SectionLook {
        switch self {
        case .home: return .home
        case .organize: return .organize
        case .search: return .search
        case .people: return .people
        case .space: return .space
        case .history: return .history
        case .settings: return .settings
        }
    }
}

struct MainWindowView: View {
    @ObservedObject var appState: AppState
    @StateObject private var fileSearch = FileSearchModel()
    @StateObject private var mover = BatchMover()
    @State private var tab = DashboardTab.home
    @State private var organizeTab = OrganizeTab.all
    @State private var inspectedID: UUID?
    @State private var settingsPage = SettingsPage.structure
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(appState: AppState, tab: DashboardTab = .home) {
        self.appState = appState
        _tab = State(initialValue: tab)
    }

    var body: some View {
        HStack(spacing: 0) {
            Sidebar(appState: appState, tab: $tab)
            ZStack {
                screen
                    .id(tab)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 10)))
                    // This notice stays until it is answered, so it must not cover the buttons of the Home.
                    .padding(.bottom, tab == .home && appState.cloudNotice != nil ? 68 : 0)
                    .animation(.spring(duration: 0.35), value: appState.cloudNotice)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            .overlay(alignment: .bottomLeading) { NoticeStack(appState: appState)
                    .padding(.bottom, tab == .organize && organizeTab == .discard ? 112 : 20)   // above the button that sends to the Trash
                    .padding(.horizontal, 32) }
        }
        .background { SectionBackground(look: tab.look) }
        .overlay {
            if let plan = mover.plan {
                MovePlanPanel(plan: plan, destination: appState.organizer.destinationVolumeName(rootPath: appState.settings.destinationRootPath)) { learn in
                    Task { await mover.move(plan, app: appState, learn: learn, animated: !reduceMotion) }
                } cancel: { mover.plan = nil }
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.97)))
            }
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.38), value: tab)
        .animation(.easeOut(duration: 0.18), value: mover.plan?.id)
        .ignoresSafeArea()
        .environment(\.look, tab.look)
        .tint(tab.look.accent)
        .foregroundStyle(OrdivoTheme.text)
        .preferredColorScheme(.dark)
        .frame(minWidth: 1000, minHeight: 660)
        .background { shortcuts }
        .onAppear {
            if appState.batchItems.isEmpty && !appState.needsSetup && !appState.isScanningBatch {
                appState.scanExistingDownloads()
            }
        }
        .sheet(isPresented: $appState.needsSetup) {
            FirstLaunchView(appState: appState).sheetLook(.home)
        }
        .id(appState.languageVersion)
    }

    @ViewBuilder private var screen: some View {
        switch tab {
        case .home:
            HomeView(appState: appState, mover: mover) {
                mover.forgetOutcome(appState)
                organizeTab = .doubts
                inspectedID = nil
                tab = .organize
            } seeDiscards: {
                mover.forgetOutcome(appState)
                organizeTab = .discard
                tab = .organize
            }
        case .organize:
            OrganizeView(appState: appState, mover: mover, tab: $organizeTab, inspectedID: $inspectedID)
        case .search:
            FileSearchView(appState: appState, model: fileSearch)
        case .people:
            PeopleView(appState: appState) { photo in
                organizeTab = .all
                inspectedID = photo?.id
                tab = .organize
            }
        case .space:
            SpaceView(appState: appState)
        case .history:
            HistoryView(appState: appState)
        case .settings:
            SettingsView(appState: appState, page: $settingsPage) { tab = .organize }
        }
    }

    /// ⌘1 … ⌘6 for the sections, ⌘F to search and ⌘, for the settings, from anywhere.
    private var shortcuts: some View {
        Group {
            ForEach(Array(DashboardTab.main.enumerated()), id: \.element) { index, section in
                Button(section.localizedTitle) { tab = section }.keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
            }
            Button(L10n.t("Search files", "Buscar archivos")) { tab = .search; fileSearch.focusRequest += 1 }.keyboardShortcut("f", modifiers: .command)
            Button(L10n.t("Settings", "Ajustes")) { tab = .settings }.keyboardShortcut(",", modifiers: .command)
            Button(L10n.t("Full Screen", "Pantalla completa")) { NSApp.mainWindow?.toggleFullScreen(nil) }.keyboardShortcut("f", modifiers: [.control, .command])
        }
        .opacity(0)
        .accessibilityHidden(true)
    }
}

// MARK: - Sidebar

private struct Sidebar: View {
    @ObservedObject var appState: AppState
    @Binding var tab: DashboardTab
    @Environment(\.look) private var look

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                if let icon = NSApp.applicationIconImage {
                    Image(nsImage: icon).resizable().frame(width: 28, height: 28)
                }
                Text("Ordivo")
                    .font(.system(size: 19, weight: .semibold))
                    .tracking(-0.3)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 4)
                Menu {
                    ForEach(AppLanguage.allCases) { lang in
                        Button { appState.setLanguage(lang) } label: {
                            if appState.settings.appLanguage == lang {
                                Label(lang.displayName, systemImage: "checkmark")
                            } else {
                                Text(lang.displayName)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "globe").font(.system(size: 10.5, weight: .semibold))
                        Text(appState.settings.appLanguage.shortCode).font(.system(size: 10, weight: .bold, design: .monospaced))
                    }
                    .foregroundStyle(look.soft)
                    .padding(.horizontal, 7).padding(.vertical, 4)
                    .background(Color.white.opacity(0.08), in: Capsule())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help(L10n.t("Language: \(appState.settings.appLanguage.displayName)", "Idioma: \(appState.settings.appLanguage.displayName)"))
            }
            .padding(.horizontal, 6).padding(.bottom, 18)

            ForEach(DashboardTab.main) { SidebarItem(section: $0, isOn: tab == $0, count: count($0), alert: $0 == .organize && !appState.pendingQueue.isEmpty) { section in tab = section } }
            Spacer(minLength: 20)
            SidebarItem(section: .settings, isOn: tab == .settings, count: nil, alert: false) { tab = $0 }
            status
        }
        .padding(.horizontal, 14).padding(.top, 48).padding(.bottom, 20)
        .frame(width: 216)
        .frame(maxHeight: .infinity)
        .background(Color(hex: "050710").opacity(0.34))
        .overlay(alignment: .trailing) { Rectangle().fill(Color.white.opacity(0.06)).frame(width: 1) }
    }

    private func count(_ section: DashboardTab) -> Int? {
        section == .organize && !appState.batchItems.isEmpty ? appState.batchItems.count : nil
    }

    private var status: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { appState.toggleWatcherPaused() } label: {
                HStack(spacing: 8) {
                    Circle().fill(appState.isWatcherPaused ? OrdivoTheme.doubt : Color(hex: "5BE3B0")).frame(width: 7, height: 7)
                    Text(appState.isWatcherPaused ? L10n.t("Watcher paused", "Vigilancia en pausa") : L10n.t("Watching \(watched)", "Vigilando \(watched)")).lineLimit(1)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(appState.isWatcherPaused ? L10n.t("Resume watching downloads", "Volver a vigilar las descargas") : L10n.t("Pause watcher", "Poner en pausa"))
            Text(disk).lineLimit(2).foregroundStyle(appState.isDestinationMounted ? look.soft : OrdivoTheme.doubt)
        }
        .font(.system(size: 13))
        .foregroundStyle(look.soft)
        .padding(.horizontal, 14).padding(.top, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) { Rectangle().fill(OrdivoTheme.hairline).frame(height: 1).padding(.horizontal, 14) }
        .padding(.top, 8)
    }

    private var watched: String {
        let path = appState.settings.watchFolderPath
        return path == FileManager.default.homeDirectoryForCurrentUser.path + "/Downloads" ? L10n.t("Downloads", "Descargas") : FileManager.default.displayName(atPath: path)
    }

    private var disk: String {
        let name = appState.organizer.destinationVolumeName(rootPath: appState.settings.destinationRootPath)
        guard appState.isDestinationMounted else {
            return appState.stagedItems.isEmpty
                ? L10n.t("\(name) disconnected", "\(name) no está conectado")
                : L10n.t("\(name) disconnected · \(appState.stagedItems.count) queued", "\(name) no está conectado. \(appState.stagedItems.count) en cola")
        }
        return L10n.t("\(appState.destinationFreeSpace) free on \(name)", "\(appState.destinationFreeSpace) libres en \(name)")
    }
}

private struct SidebarItem: View {
    let section: DashboardTab
    let isOn: Bool
    let count: Int?
    let alert: Bool
    let select: (DashboardTab) -> Void
    @State private var hovering = false
    @Environment(\.look) private var look

    var body: some View {
        Button { select(section) } label: {
            HStack(spacing: 10) {
                Image(systemName: section.icon).font(.system(size: 16, weight: .medium)).frame(width: 22)
                    .foregroundStyle(isOn ? look.accent : look.soft)
                Text(section.localizedTitle).lineLimit(1).fixedSize()
                Spacer(minLength: 0)
                HStack(spacing: 7) {
                    if alert { Circle().fill(OrdivoTheme.doubt).frame(width: 7, height: 7).help(L10n.t("Downloads waiting for your decision", "Hay descargas que necesitan tu decisión")) }
                    if let count { Text(count.formatted()).font(.system(size: 13, weight: .semibold)).monospacedDigit().foregroundStyle(isOn ? OrdivoTheme.text : look.soft) }
                }
                .fixedSize()
            }
            .font(.system(size: 15, weight: isOn ? .semibold : .medium))
            .foregroundStyle(isOn ? OrdivoTheme.text : look.soft)
            .padding(.horizontal, 12).frame(height: 42)
            .background(Color.white.opacity(isOn ? 0.11 : (hovering ? 0.05 : 0)), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

// MARK: - Notices

/// What Ordivo has to say floats over the screen instead of pushing it down.
private struct NoticeStack: View {
    @ObservedObject var appState: AppState
    @ObservedObject private var voice = VoiceNoteRecorder.shared
    @ObservedObject private var updates = UpdateChecker.shared
    @Environment(\.look) private var look

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let update = updates.notice {
                notice {
                    switch update {
                    case .available(let release):
                        Image(systemName: "arrow.down.circle").foregroundStyle(look.accent)
                        Text(L10n.t("Ordivo \(release.version) is available.", "Ya está disponible Ordivo \(release.version).")).lineLimit(2)
                        Button(L10n.t("View download", "Ver descarga")) { NSWorkspace.shared.open(release.page) }.buttonStyle(PrimaryPill())
                    case .message(let text):
                        Text(text).lineLimit(2)
                    }
                    close { updates.notice = nil }
                }
            }
            if voice.isListening {
                notice {
                    Circle().fill(Color(hex: "FF5A5A")).frame(width: 9, height: 9)
                    Text(voice.liveTranscript.isEmpty ? L10n.t("Listening… tell me what it is and where it goes", "Te escucho. Dime qué es y a dónde va") : "“\(voice.liveTranscript)”").lineLimit(2)
                    Button(L10n.t("Done", "Listo")) { voice.stopAndFinish() }.buttonStyle(PrimaryPill())
                    Button(L10n.t("Cancel", "Cancelar")) { voice.cancelRecording() }.buttonStyle(GhostPill())
                }
            } else if let problem = voice.errorMessage {
                notice {
                    Image(systemName: "mic.slash.fill").foregroundStyle(OrdivoTheme.doubt)
                    Text(problem).lineLimit(3)
                    Button(L10n.t("Speech permission", "Permiso de dictado")) { openPrivacy("Privacy_SpeechRecognition") }.buttonStyle(GhostPill())
                    Button(L10n.t("Mic permission", "Permiso de micrófono")) { openPrivacy("Privacy_Microphone") }.buttonStyle(GhostPill())
                    close { voice.errorMessage = nil }
                }
            }
            if let discard = appState.discardNotice {
                notice {
                    Image(systemName: "trash").foregroundStyle(look.accent)
                    Text(discard.bytes > 0 ? "\(discard.text). \(discard.bytes.asFileSize)" : discard.text).lineLimit(2)
                    if !discard.records.isEmpty {
                        Button(L10n.t("Undo", "Deshacer")) { Task { await appState.undoDiscard(discard.records) } }.buttonStyle(GhostPill(tint: look.accent))
                    }
                    close { appState.discardNotice = nil }
                }
                .task(id: discard.id) {
                    // What the user just asked for leaves by itself; what Ordivo did alone waits to be read.
                    guard !discard.automatic else { return }
                    try? await Task.sleep(for: .seconds(12))
                    if !Task.isCancelled, appState.discardNotice?.id == discard.id { appState.discardNotice = nil }
                }
            }
            if let cloud = appState.cloudNotice {
                notice {
                    Image(systemName: cloud.canStart ? "icloud.and.arrow.up" : "icloud").foregroundStyle(look.accent)
                    Text(cloud.text).lineLimit(4).fixedSize(horizontal: false, vertical: true)
                    if cloud.canStart {
                        Button(L10n.t("Back up", "Respaldar")) { Task { await appState.runCloudBackupNow() } }.buttonStyle(PrimaryPill())
                    }
                    close { appState.cloudNotice = nil }
                }
            }
            if let banner = appState.statusBanner {
                notice {
                    let (icon, text) = Self.reading(banner)
                    if let icon { Image(systemName: icon).foregroundStyle(look.accent) }
                    Text(text).lineLimit(3).textSelection(.enabled)
                    close { appState.statusBanner = nil }
                }
                .task(id: banner) {
                    // Good news leaves by itself; a problem stays until it is read.
                    guard Self.reading(banner).icon != nil else { return }
                    try? await Task.sleep(for: .seconds(8))
                    if !Task.isCancelled, appState.statusBanner == banner { appState.statusBanner = nil }
                }
            }
        }
        .animation(.spring(duration: 0.35), value: appState.statusBanner)
        .animation(.spring(duration: 0.35), value: voice.isListening)
        .animation(.spring(duration: 0.35), value: updates.notice)
        .animation(.spring(duration: 0.35), value: appState.discardNotice)
        .animation(.spring(duration: 0.35), value: appState.cloudNotice)
    }

    /// The messages start with a small sign; here it is drawn like the rest of the icons.
    private static func reading(_ banner: String) -> (icon: String?, text: String) {
        let signs = ["✓": "checkmark", "↩": "arrow.uturn.backward", "📥": "tray.and.arrow.down", "🧼": "sparkles", "🎙": "mic"]
        guard let sign = signs.first(where: { banner.hasPrefix($0.key) }) else { return (nil, banner) }
        return (sign.value, banner.dropFirst().trimmingCharacters(in: .whitespaces))
    }

    private func notice<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 12, content: content)
            .font(.system(size: 13.5, weight: .medium))
            .controlSize(.small)
            .padding(.leading, 20).padding(.trailing, 12).padding(.vertical, 11)
            .frame(minHeight: 48)
            .background {
                RoundedRectangle(cornerRadius: 24, style: .continuous).fill(.ultraThinMaterial)
                RoundedRectangle(cornerRadius: 24, style: .continuous).fill(look.background.opacity(0.66))
                RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Color.white.opacity(0.20), lineWidth: 1)
            }
            .shadow(color: .black.opacity(0.35), radius: 24, y: 10)
            .frame(maxWidth: 760, alignment: .leading)
            .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private func close(_ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).frame(width: 28, height: 28).contentShape(Rectangle()) }
            .buttonStyle(.plain).foregroundStyle(look.soft).accessibilityLabel(L10n.t("Dismiss notice", "Cerrar aviso"))
    }

    private func openPrivacy(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") { NSWorkspace.shared.open(url) }
    }
}
