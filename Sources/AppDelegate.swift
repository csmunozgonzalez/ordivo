import SwiftUI
import AppKit

@MainActor
final class OrdivoAppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private var mainWindow: NSWindow?
    private let floatingController = FloatingPanelController()
    private var appState: AppState!

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = MainMenu.make(quit: #selector(quitApp), target: self)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Keep Ordivo accessible both in Menu Bar and when Dashboard window is open
        NSApp.setActivationPolicy(.regular)

        // Force-load fresh AppIcon.icns directly from bundle so Dock & sidebar never show stale macOS icon cache
        if let iconURL = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let freshIcon = NSImage(contentsOf: iconURL) {
            NSApp.applicationIconImage = freshIcon
        }

        let state = AppState()
        self.appState = state
        NSApp.mainMenu = MainMenu.make(quit: #selector(quitApp), target: self)
        state.onLanguageChanged = { [weak self] in
            guard let self else { return }
            NSApp.mainMenu = MainMenu.make(quit: #selector(self.quitApp), target: self)
            self.statusItem?.button?.toolTip = L10n.t("Ordivo Overview", "Resumen de Ordivo")
        }

        state.onShowTriagePanel = { [weak self] item in
            guard let self else { return }
            self.floatingController.showTriage(item: item, appState: self.appState)
        }
        state.onHideTriagePanel = { [weak self] in
            self?.floatingController.closeTriage()
        }
        state.onShowAutoToast = { [weak self] record in
            guard let self else { return }
            self.floatingController.showAutoMoveToast(record: record, appState: self.appState)
        }
        state.onShowDiscardToast = { [weak self] records in
            guard let self else { return }
            self.floatingController.showDiscardToast(records: records, appState: self.appState)
        }

        setupStatusItem()
        openMainWindow()

        NotificationCenter.default.addObserver(
            forName: .ordivoOpenMainWindow,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.openMainWindow()
            }
        }
        UpdateChecker.shared.startAutomaticChecks()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            openMainWindow()
        }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Settings edited in the last moment are saved with a short delay.
        appState?.flushPendingSettingsSave()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // Keep running silently in the menu bar watching Downloads even when main window is closed!
        return false
    }

    private func setupStatusItem() {
        // Keep the status item unchanged while another app is in the foreground.
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let icon = NSImage(systemSymbolName: "sparkles.rectangle.stack", accessibilityDescription: "Ordivo")
        icon?.isTemplate = true
        statusItem.button?.image = icon ?? NSApp.applicationIconImage
        statusItem.button?.imageScaling = .scaleProportionallyDown
        statusItem.button?.toolTip = L10n.t("Ordivo Overview", "Resumen de Ordivo")
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === statusItem.menu else { return }
        menu.removeAllItems()
        let state = appState.isWatcherPaused
            ? L10n.t("Watching paused", "Vigilancia en pausa")
            : L10n.t("Watching active", "Vigilancia activa")
        let header = NSMenuItem(title: "Ordivo · \(state)", action: nil, keyEquivalent: "")
        menu.addItem(header)
        let summary = L10n.t(
            "Pending: \(appState.pendingQueue.count) · Queued: \(appState.stagedItems.count)",
            "Por clasificar: \(appState.pendingQueue.count) · En cola: \(appState.stagedItems.count)"
        )
        menu.addItem(NSMenuItem(title: summary, action: nil, keyEquivalent: ""))

        let volName = appState.organizer.destinationVolumeName(rootPath: appState.settings.destinationRootPath)
        let driveTitle = appState.isDestinationMounted
            ? L10n.t("Drive: \(volName) (\(appState.destinationFreeSpace))", "Disco: \(volName) (\(appState.destinationFreeSpace))")
            : L10n.t("External drive disconnected (\(appState.stagedItems.count) queued)", "Disco externo desconectado (\(appState.stagedItems.count) en cola)")
        let driveItem = NSMenuItem(title: driveTitle, action: nil, keyEquivalent: "")
        driveItem.isEnabled = false
        menu.addItem(driveItem)

        menu.addItem(.separator())

        if let nextPending = appState.pendingQueue.first {
            let showPending = NSMenuItem(
                title: L10n.t("Classify pending: \(nextPending.filename)", "Clasificar pendiente: \(nextPending.filename)"),
                action: #selector(showNextPendingCard),
                keyEquivalent: "p"
            )
            showPending.target = self
            menu.addItem(showPending)
            menu.addItem(.separator())
        }

        let openItem = NSMenuItem(title: L10n.t("Open Ordivo Dashboard", "Abrir panel de Ordivo"), action: #selector(openMainWindow), keyEquivalent: "o")
        openItem.target = self
        menu.addItem(openItem)

        let backupItem = NSMenuItem(title: L10n.t("Back up to cloud now", "Respaldar ahora a la nube"), action: #selector(triggerCloudBackup), keyEquivalent: "b")
        backupItem.target = self
        menu.addItem(backupItem)

        let pauseItem = NSMenuItem(
            title: appState.isWatcherPaused
                ? L10n.t("Resume Downloads watcher", "Reanudar vigilancia de Descargas")
                : L10n.t("Pause Downloads watcher", "Pausar vigilancia de Descargas"),
            action: #selector(togglePause),
            keyEquivalent: ""
        )
        pauseItem.target = self
        menu.addItem(pauseItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: L10n.t("Quit Ordivo", "Salir de Ordivo"), action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
    }

    @objc func openMainWindow() {
        if let win = mainWindow {
            win.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let contentView = MainWindowView(appState: appState)
        let hosting = NSHostingController(rootView: contentView)
        let window = NSWindow(contentViewController: hosting)
        window.title = "Ordivo"
        // Deep colors behind light text in every section: the window is always dark.
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = NSColor(red: 0.074, green: 0.102, blue: 0.204, alpha: 1)
        window.titleVisibility = .hidden
        window.setContentSize(NSSize(width: 1280, height: 820))
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.titlebarAppearsTransparent = true
        window.center()
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.mainWindow = window
    }

    func window(_ window: NSWindow, willUseFullScreenPresentationOptions proposedOptions: NSApplication.PresentationOptions) -> NSApplication.PresentationOptions {
        guard window === mainWindow else { return proposedOptions }
        var options = proposedOptions
        options.subtract([.hideDock, .hideMenuBar])
        options.formUnion([.fullScreen, .autoHideDock, .autoHideMenuBar])
        return options
    }

    @objc private func showNextPendingCard() {
        if let next = appState.pendingQueue.first {
            floatingController.showTriage(item: next, appState: appState)
        }
    }

    @objc private func triggerCloudBackup() {
        openMainWindow()
        Task { await appState.runCloudBackupNow() }
    }

    @objc private func togglePause() {
        appState.toggleWatcherPaused()
    }

    @objc private func quitApp() {
        appState?.persist()
        NSApp.terminate(nil)
    }
}
