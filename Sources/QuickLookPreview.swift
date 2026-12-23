import SwiftUI
import AppKit
import Quartz
import QuickLookThumbnailing

/// Native embedded macOS QuickLook preview (PDF, images, videos, Office docs, code, audio, etc.)
struct EmbeddedQuickLookView: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> QLPreviewView {
        let view = QLPreviewView(frame: .zero, style: .normal) ?? QLPreviewView()
        view.autostarts = true
        view.shouldCloseWithWindow = false
        view.previewItem = url as NSURL
        return view
    }

    func updateNSView(_ nsView: QLPreviewView, context: Context) {
        if (nsView.previewItem as? URL) != url {
            nsView.previewItem = url as NSURL
        }
    }
}

/// Async native QuickLook thumbnail (shows real PDF first page, image preview, video frame, etc.)
struct FileThumbnailView: View {
    let url: URL
    let size: CGFloat
    @State private var thumbnail: NSImage? = nil

    var body: some View {
        Group {
            if let img = thumbnail {
                Image(nsImage: img)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75)
                    )
            } else {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: size, height: size)
            }
        }
        .task(id: url) {
            thumbnail = await Self.generateThumbnail(for: url, size: size)
        }
    }

    static func generateThumbnail(for url: URL, size: CGFloat) async -> NSImage? {
        let scale = await MainActor.run { NSScreen.main?.backingScaleFactor ?? 2.0 }
        let request = QLThumbnailGenerator.Request(
            fileAt: url,
            size: CGSize(width: size * 2, height: size * 2),
            scale: scale,
            representationTypes: .thumbnail
        )
        return await withCheckedContinuation { continuation in
            QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { rep, _ in
                continuation.resume(returning: rep?.nsImage)
            }
        }
    }
}

/// Standalone floating QuickLook popup window for instant inspection from anywhere in Ordivo
@MainActor
final class QuickLookWindowManager {
    static let shared = QuickLookWindowManager()
    private var previewWindow: NSWindow?

    func openPreview(for url: URL) {
        let view = QuickLookPopupContentView(url: url) { [weak self] in
            self?.previewWindow?.close()
        }
        let hosting = NSHostingController(rootView: view)

        if let existing = previewWindow {
            existing.contentViewController = hosting
            existing.title = "Vista previa · \(url.lastPathComponent)"
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let win = NSWindow(contentViewController: hosting)
        win.title = "Vista previa · \(url.lastPathComponent)"
        win.appearance = NSAppearance(named: .darkAqua)
        win.backgroundColor = NSColor(red: 0.074, green: 0.102, blue: 0.204, alpha: 1)
        win.titlebarAppearsTransparent = true
        win.titleVisibility = .hidden   // the name is already in the header
        win.setContentSize(NSSize(width: 760, height: 600))
        win.styleMask = [.titled, .closable, .resizable, .miniaturizable]
        win.center()
        win.isReleasedWhenClosed = false
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.previewWindow = win
    }
}

struct QuickLookPopupContentView: View {
    let url: URL
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text(url.lastPathComponent)
                    .font(.system(size: 17, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(url.path)
                Spacer()
                Button("Ver en Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }.buttonStyle(GhostPill())
                Button("Abrir") { NSWorkspace.shared.open(url) }.buttonStyle(PrimaryPill()).help("Abrir con su app")
            }
            .controlSize(.small)
            .padding(.horizontal, 20)
            .padding(.top, 4)
            .padding(.bottom, 14)

            FilePreviewBodyView(url: url)
                .background(Color.black.opacity(0.18))
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .padding([.horizontal, .bottom], 14)
        }
        .frame(minWidth: 520, minHeight: 420)
        .background(SectionBackground(look: .home))
        .environment(\.look, .home)
        .foregroundStyle(OrdivoTheme.text)
        .tint(SectionLook.home.accent)
    }
}

/// Smart preview body: uses native QLPreviewView for files, and rich directory summary + contents list for folders
struct FilePreviewBodyView: View {
    let url: URL

    private var isDirectory: Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
    }

    var body: some View {
        if isDirectory {
            DirectoryPreviewView(url: url)
        } else {
            EmbeddedQuickLookView(url: url)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

struct DirectoryPreviewView: View {
    let url: URL
    @State private var childItems: [URL] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                    .resizable()
                    .frame(width: 40, height: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(url.lastPathComponent)
                        .font(.headline)
                        .lineLimit(1)
                    Text("\(childItems.count) elementos en el primer nivel")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)

            Divider()

            if childItems.isEmpty {
                Text("Carpeta vacía")
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(childItems, id: \.self) { child in
                    HStack(spacing: 8) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: child.path))
                            .resizable()
                            .frame(width: 18, height: 18)
                        Text(child.lastPathComponent)
                            .font(.system(size: 12))
                            .lineLimit(1)
                        Spacer()
                        Button {
                            QuickLookWindowManager.shared.openPreview(for: child)
                        } label: {
                            Image(systemName: "eye")
                                .font(.system(size: 11))
                        }
                        .buttonStyle(.plain)
                        .foregroundColor(.secondary)
                    }
                }
                .listStyle(.inset)
            }
        }
        .task(id: url) {
            let items = (try? FileManager.default.contentsOfDirectory(
                at: url,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ))?.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending } ?? []
            childItems = Array(items.prefix(80))
        }
    }
}
