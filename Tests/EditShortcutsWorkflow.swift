import AppKit
import SwiftUI

// The menu bar: ⌘A, ⌘C, ⌘X, ⌘V, ⌘Z and ⇧⌘Z in text fields, secure fields and editors, without taking
// ⌘F or ⌃⌘F from the main window, and ⌘W and ⌘Q closing and quitting as before.
// Nothing is shown or activated, and the clipboard is a private one: the test never takes the
// keyboard or the clipboard from the user.

/// Says which window has the keyboard without showing it, and notes that it was asked to quit.
final class TestApplication: NSApplication {
    var testWindow: NSWindow?
    var quitRequests = 0
    override var keyWindow: NSWindow? { testWindow }
    override var mainWindow: NSWindow? { testWindow }
    override func terminate(_ sender: Any?) { quitRequests += 1 }
}

final class TestWindow: NSWindow {
    var fullScreenToggles = 0
    override func toggleFullScreen(_ sender: Any?) { fullScreenToggles += 1 }
}

extension NSPasteboard {
    static let test = NSPasteboard(name: .init("ordivo-test-\(UUID().uuidString)"))
    @objc class func testGeneral() -> NSPasteboard { test }
}

struct SampleForm: View {
    @State private var name = "Contrato de prueba"
    @State private var secret = ""
    @State private var notes = "Primera línea\nSegunda línea"
    var body: some View {
        VStack {
            TextField("Nombre", text: $name)
            SecureField("Clave", text: $secret)
            TextEditor(text: $notes)
        }
        .padding()
        .frame(width: 420, height: 320)
    }
}

@main
struct EditShortcutsWorkflow {
    @MainActor static var app: TestApplication { TestApplication.shared as! TestApplication }

    @MainActor
    static func event(_ key: String, _ code: UInt16, _ modifiers: NSEvent.ModifierFlags = .command) -> NSEvent {
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: modifiers,
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: app.testWindow?.windowNumber ?? 0,
            context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: code)!
    }

    /// Same order as macOS: the window first, then the menu bar. AppKit skips the first step for a
    /// window that is not on screen, so it is done here.
    @MainActor
    static func press(_ key: String, _ code: UInt16, _ modifiers: NSEvent.ModifierFlags = .command) async {
        let event = event(key, code, modifiers)
        if app.testWindow?.performKeyEquivalent(with: event) != true { app.sendEvent(event) }
        try? await Task.sleep(for: .milliseconds(50))   // each key is its own step to undo
    }

    @MainActor
    static func find<V: NSView>(_ type: V.Type, in view: NSView?, where match: (V) -> Bool = { _ in true }) -> V? {
        guard let view else { return nil }
        if let found = view as? V, match(found) { return found }
        for child in view.subviews { if let found = find(type, in: child, where: match) { return found } }
        return nil
    }

    @MainActor
    static func wait(_ what: String, until done: () -> Bool) async {
        for _ in 0..<200 where !done() { try? await Task.sleep(for: .milliseconds(25)) }
        precondition(done(), what)
    }

    /// Select all, copy, cut, paste, undo and redo over the text being edited.
    @MainActor
    static func checkEditing(_ text: NSTextView, _ what: String) async {
        let original = text.string, all = NSRange(location: 0, length: (original as NSString).length)
        precondition(all.length > 0, what)
        NSPasteboard.test.clearContents()
        text.setSelectedRange(NSRange(location: 0, length: 0))
        await press("a", 0)
        precondition(text.selectedRange() == all, "\(what) ⌘A: \(text.selectedRange())")
        await press("c", 8)
        precondition(NSPasteboard.test.string(forType: .string) == original && text.string == original, "\(what) ⌘C")
        NSPasteboard.test.clearContents()
        await press("x", 7)
        precondition(NSPasteboard.test.string(forType: .string) == original && text.string.isEmpty, "\(what) ⌘X")
        await press("v", 9)
        await press("v", 9)
        precondition(text.string == original + original, "\(what) ⌘V: \(text.string)")
        await press("z", 6)
        precondition(text.string == original, "\(what) ⌘Z: \(text.string)")
        await press("Z", 6, [.command, .shift])
        precondition(text.string == original + original, "\(what) ⇧⌘Z: \(text.string)")
        for _ in 0..<3 { await press("z", 6) }
        precondition(text.string == original, "\(what) ⌘Z hasta el principio: \(text.string)")
    }

    @MainActor
    static func main() async throws {
        _ = TestApplication.shared
        method_exchangeImplementations(
            class_getClassMethod(NSPasteboard.self, #selector(getter: NSPasteboard.general))!,
            class_getClassMethod(NSPasteboard.self, #selector(NSPasteboard.testGeneral))!)
        precondition(NSPasteboard.general.name == NSPasteboard.test.name)
        defer { NSPasteboard.test.releaseGlobally() }

        // 1. Ordivo installs its menu when it starts: in Spanish, and with no shortcut used twice.
        let delegate = OrdivoAppDelegate()
        precondition(app.mainMenu == nil)
        delegate.applicationWillFinishLaunching(Notification(name: NSApplication.willFinishLaunchingNotification))
        let menus = app.mainMenu!.items.compactMap(\.submenu)
        precondition(menus.map(\.title) == ["Ordivo", "Edición", "Ventana"], "\(menus.map(\.title))")
        let shortcuts = menus.flatMap(\.items).filter { !$0.keyEquivalent.isEmpty }
            .map { "\($0.keyEquivalentModifierMask.rawValue) \($0.keyEquivalent)" }
        precondition(Set(shortcuts).count == shortcuts.count, "\(shortcuts)")
        print("OK · menú")

        // 2. A field, a secure field and an editor.
        let form = TestWindow(contentViewController: NSHostingController(rootView: SampleForm()))
        app.testWindow = form
        try? await Task.sleep(for: .milliseconds(300))
        let field = find(NSTextField.self, in: form.contentView) { $0.isEditable && !($0 is NSSecureTextField) }!
        precondition(form.makeFirstResponder(field))
        await checkEditing(field.currentEditor() as! NSTextView, "campo")
        let editor = find(NSTextView.self, in: find(NSScrollView.self, in: form.contentView))!
        precondition(form.makeFirstResponder(editor))
        await checkEditing(editor, "editor")
        let secure = find(NSSecureTextField.self, in: form.contentView)!
        precondition(form.makeFirstResponder(secure))
        NSPasteboard.test.clearContents()
        NSPasteboard.test.setString("clave-sintética", forType: .string)
        await press("v", 9)
        precondition(secure.stringValue == "clave-sintética", "clave ⌘V")
        NSPasteboard.test.clearContents()
        await press("a", 0)
        await press("c", 8)
        precondition(NSPasteboard.test.string(forType: .string) == nil, "una clave no se copia")
        print("OK · campo, clave y editor")

        // 3. Ordivo's own window: ⌘F and ⌃⌘F are still its own, and the search field can be edited.
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        var snapshot = FileOrganizerService.shared.loadSnapshot()   // empty: the tests have their own home
        snapshot.settings.destinationRootPath = root.appendingPathComponent("Organizado").path
        snapshot.settings.watchFolderPath = root.appendingPathComponent("Descargas").path
        let state = AppState(testSnapshot: snapshot, documentCache: nil)
        state.needsSetup = false
        let window = TestWindow(contentViewController: NSHostingController(rootView: MainWindowView(appState: state)))
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.setContentSize(NSSize(width: 1240, height: 740))
        window.isReleasedWhenClosed = false
        window.delegate = delegate
        app.testWindow = window
        try? await Task.sleep(for: .milliseconds(300))
        for modifiers in [NSEvent.ModifierFlags.command, [.command, .control]] {
            precondition(!app.mainMenu!.performKeyEquivalent(with: event("f", 3, modifiers)), "el menú no usa ⌘F ni ⌃⌘F")
        }
        await press("f", 3, [.command, .control])
        precondition(window.fullScreenToggles == 1, "⌃⌘F: \(window.fullScreenToggles)")
        await press("f", 3)
        func search() -> NSTextView? {
            find(NSTextField.self, in: window.contentView) { $0.isEditable }?.currentEditor() as? NSTextView
        }
        await wait("⌘F abre el buscador") { search() != nil }
        search()!.insertText("contrato", replacementRange: NSRange(location: 0, length: 0))
        await checkEditing(search()!, "buscador")
        print("OK · ventana de Ordivo")

        // 4. ⌘W closes the window and leaves Ordivo watching; it does not touch the card of a new
        // download, which has its own button. ⌘Q quits with the same action as the menu bar icon.
        var closed: [NSWindow] = []
        let observer = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: nil) {
            closed.append($0.object as! NSWindow)
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        let card = NonActivatingPanel(contentRect: NSRect(x: 0, y: 0, width: 416, height: 465),
                                      styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
                                      backing: .buffered, defer: false)
        app.testWindow = card
        await press("w", 13)
        precondition(closed.isEmpty, "⌘W en la tarjeta")
        app.testWindow = window
        await press("w", 13)
        precondition(closed == [window], "⌘W: \(closed)")
        precondition(app.quitRequests == 0 && !delegate.applicationShouldTerminateAfterLastWindowClosed(app))
        await press("q", 12)
        precondition(app.quitRequests == 1, "⌘Q: \(app.quitRequests)")
        print("OK · cerrar y salir")
    }
}
