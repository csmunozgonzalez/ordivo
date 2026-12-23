import SwiftUI
import AppKit
import Combine

// Non-activating floating glass panel so it never interrupts typing or full-screen focus
final class NonActivatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class FloatingPanelController {
    private var triagePanel: NonActivatingPanel?
    private var toastPanel: NonActivatingPanel?
    private var toastDismissWorkItem: DispatchWorkItem?

    /// Clear space around the glass, for its shadow.
    static let margin: CGFloat = 34

    func showTriage(item: PendingFileItem, appState: AppState) {
        closeTriage()
        triagePanel = float(DownloadCardView(item: item, appState: appState, close: { [weak self] in self?.closeTriage() }),
                            size: NSSize(width: 396, height: 640))
    }

    /// A clear window in the top right corner, over every app and without taking the keyboard.
    /// The card only uses part of it: what is clear lets the clicks through.
    private func float<V: View>(_ view: V, size: NSSize) -> NonActivatingPanel {
        let frame = NSRect(x: 0, y: 0, width: size.width + Self.margin * 2, height: size.height + Self.margin * 2)
        let panel = NonActivatingPanel(contentRect: frame, styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false   // the glass draws its own
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.isMovableByWindowBackground = true
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.contentView = NSHostingView(rootView: view)
        if let visible = NSScreen.main?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: visible.maxX - frame.width + Self.margin - 16, y: visible.maxY - frame.height + Self.margin - 14))
        }
        panel.orderFrontRegardless()
        return panel
    }

    func closeTriage() {
        guard let panel = triagePanel else { return }
        triagePanel = nil
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.16
            panel.animator().alphaValue = 0
        }, completionHandler: {
            panel.orderOut(nil)
        })
    }

    func showAutoMoveToast(record: MoveRecord, appState: AppState) {
        showToast(FloatingToastView(moved: record, onUndo: { [weak self] in
            appState.undoRecord(record)
            self?.closeToast()
        }, onClose: { [weak self] in self?.closeToast() }), seconds: 5)
    }

    /// Ordivo did it alone: it stays longer than the others.
    func showDiscardToast(records: [MoveRecord], appState: AppState) {
        showToast(FloatingToastView(discarded: records, onUndo: { [weak self] in
            Task { await appState.undoDiscard(records.map(\.id)) }
            self?.closeToast()
        }, onClose: { [weak self] in self?.closeToast() }), seconds: 12)
    }

    private func showToast(_ view: FloatingToastView, seconds: Double) {
        toastDismissWorkItem?.cancel()
        toastPanel?.orderOut(nil)
        toastPanel = float(view, size: NSSize(width: 396, height: 64))
        let work = DispatchWorkItem { [weak self] in self?.closeToast() }
        toastDismissWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    func closeToast() {
        toastDismissWorkItem?.cancel()
        guard let panel = toastPanel else { return }
        toastPanel = nil
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.16
            panel.animator().alphaValue = 0
        }, completionHandler: {
            panel.orderOut(nil)
        })
    }
}

extension Notification.Name {
    static let ordivoOpenMainWindow = Notification.Name("com.cristianmunoz.ordivo.openMainWindow")
}
