import AppKit

/// Ordivo's menu bar. macOS only delivers ⌘A, ⌘C, ⌘V, ⌘X and ⌘Z to text fields through the menu
/// item that owns the shortcut, so without this menu those keys do nothing.
///
/// ⌘F (search) and ⌃⌘F (full screen) belong to MainWindowView: do not reuse them here.
@MainActor
enum MainMenu {
    /// `quit` is sent to `target`; everything else goes to the first responder or the app.
    static func make(quit: Selector, target: AnyObject) -> NSMenu {
        let quitItem = NSMenuItem(title: L10n.t("Quit Ordivo", "Salir de Ordivo"), action: quit, keyEquivalent: "q")
        quitItem.target = target

        let updates = UpdateChecker.shared
        let checkItem = NSMenuItem(title: L10n.t("Check for Updates…", "Buscar actualizaciones…"), action: #selector(UpdateChecker.checkFromMenu), keyEquivalent: "")
        let automaticItem = NSMenuItem(title: L10n.t("Check Once a Day", "Buscar una vez al día"), action: #selector(UpdateChecker.toggleAutomatic), keyEquivalent: "")
        checkItem.target = updates
        automaticItem.target = updates

        let bar = NSMenu()
        add("Ordivo", to: bar, [
            NSMenuItem(title: L10n.t("About Ordivo", "Acerca de Ordivo"), action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: ""),
            checkItem,
            automaticItem,
            .separator(),
            NSMenuItem(title: L10n.t("Hide Ordivo", "Ocultar Ordivo"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h"),
            .separator(),
            quitItem
        ])
        add(L10n.t("Edit", "Edición"), to: bar, [
            // undo: and redo: are answered by the window, and have no Swift declaration to point to.
            NSMenuItem(title: L10n.t("Undo", "Deshacer"), action: Selector(("undo:")), keyEquivalent: "z"),
            NSMenuItem(title: L10n.t("Redo", "Rehacer"), action: Selector(("redo:")), keyEquivalent: "Z"),   // uppercase: ⇧⌘Z
            .separator(),
            NSMenuItem(title: L10n.t("Cut", "Cortar"), action: #selector(NSText.cut(_:)), keyEquivalent: "x"),
            NSMenuItem(title: L10n.t("Copy", "Copiar"), action: #selector(NSText.copy(_:)), keyEquivalent: "c"),
            NSMenuItem(title: L10n.t("Paste", "Pegar"), action: #selector(NSText.paste(_:)), keyEquivalent: "v"),
            NSMenuItem(title: L10n.t("Select All", "Seleccionar todo"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        ])
        add(L10n.t("Window", "Ventana"), to: bar, [
            NSMenuItem(title: L10n.t("Minimize", "Minimizar"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m"),
            NSMenuItem(title: L10n.t("Close", "Cerrar"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        ])
        return bar
    }

    private static func add(_ title: String, to bar: NSMenu, _ items: [NSMenuItem]) {
        let menu = NSMenu(title: title)
        items.forEach(menu.addItem)
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = menu
        bar.addItem(item)
    }
}
