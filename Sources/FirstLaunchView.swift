import SwiftUI
import AppKit

/// Rules for the folders chosen on first launch.
enum FirstLaunch {
    /// Why these folders cannot be used, or nil when they can.
    static func problem(watch: String, destination: String,
                        ignoredNames: Set<String> = AppState.watcherIgnoredNames) -> String? {
        var isDirectory: ObjCBool = false
        guard !watch.isEmpty, FileManager.default.fileExists(atPath: watch, isDirectory: &isDirectory),
              isDirectory.boolValue else { return L10n.t("The folder Ordivo watches does not exist.", "La carpeta que Ordivo vigila no existe.") }
        guard !destination.trimmingCharacters(in: .whitespaces).isEmpty else { return L10n.t("Choose where to store organized files.", "Elige dónde guardar lo ordenado.") }
        let watched = URL(fileURLWithPath: watch).standardizedFileURL.pathComponents
        let target = URL(fileURLWithPath: destination).standardizedFileURL.pathComponents
        if target == watched { return L10n.t("Organized files cannot be stored in the same folder being watched.", "Lo ordenado no puede guardarse en la misma carpeta que se vigila.") }
        if target.count > watched.count, Array(target.prefix(watched.count)) == watched,
           !ignoredNames.contains(target[watched.count]) {
            return L10n.t(
                "Inside the watched folder, the destination must be named “Organized” or “Ordivo”; otherwise Ordivo would treat it as a new download.",
                "Dentro de la carpeta vigilada, el destino debe llamarse «Organizado» u «Ordivo»; si no, Ordivo lo trataría como una descarga nueva."
            )
        }
        if watched.count > target.count, Array(watched.prefix(target.count)) == target {
            return L10n.t("The watched folder cannot be inside the destination.", "La carpeta vigilada no puede estar dentro del destino.")
        }
        return nil
    }
}

/// Shown once on a fresh install: which folder to watch and where organized files go.
struct FirstLaunchView: View {
    @ObservedObject var appState: AppState
    @State private var watch: String
    @State private var destination: String
    @State private var aboutYou = ""

    init(appState: AppState) {
        self.appState = appState
        _watch = State(initialValue: appState.settings.watchFolderPath)
        _destination = State(initialValue: appState.settings.destinationRootPath)
    }

    private var problem: String? { FirstLaunch.problem(watch: watch, destination: destination) }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(L10n.t("Welcome to Ordivo", "Bienvenido a Ordivo"))
                        .font(.system(size: 26, weight: .bold))
                    Text(L10n.t("Ordivo organizes files arriving in one folder and stores them cleanly in another. Choose both to get started.", "Ordivo ordena los archivos que llegan a una carpeta y los guarda en otra. Antes de empezar, elige las dos."))
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                Menu {
                    ForEach(AppLanguage.allCases) { lang in
                        Button {
                            appState.setLanguage(lang)
                            if destination.hasSuffix("/Organizado") || destination.hasSuffix("/Organized") {
                                let parent = (destination as NSString).deletingLastPathComponent
                                destination = "\(parent)/\(L10n.isSpanish ? "Organizado" : "Organized")"
                            }
                        } label: {
                            if appState.settings.appLanguage == lang {
                                Label(lang.displayName, systemImage: "checkmark")
                            } else {
                                Text(lang.displayName)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "globe")
                        Text(appState.settings.appLanguage.shortCode)
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                    }
                    .padding(.horizontal, 9).padding(.vertical, 5)
                    .background(Color.white.opacity(0.08), in: Capsule())
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
            folderRow(L10n.t("Folder Ordivo watches", "Carpeta que Ordivo vigila"), detail: L10n.t("Usually Downloads.", "Normalmente Descargas."), path: $watch)
            folderRow(L10n.t("Where to save organized files", "Dónde guardar lo ordenado"),
                      detail: L10n.t("Can be on an external drive. You can change this anytime in Settings.", "Puede estar en un disco externo. Podrás cambiarla en Ajustes."), path: $destination)
            VStack(alignment: .leading, spacing: 6) {
                Text(L10n.t("About you (optional)", "Sobre ti (opcional)"))
                    .font(.headline)
                Text(L10n.t("Helps optional AI understand your files: your role, projects, or clients.", "Ayuda a la IA a entender tus archivos: a qué te dedicas, tus proyectos o tus clientes."))
                    .font(.caption)
                    .foregroundColor(.secondary)
                TextEditor(text: $aboutYou)
                    .font(.system(size: 12))
                    .frame(height: 70)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.3)))
            }
            if let problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .foregroundColor(.orange)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button(L10n.t("Get Started", "Empezar")) {
                    appState.completeSetup(watchFolder: watch, destination: destination, aboutYou: aboutYou)
                }
                .buttonStyle(PrimaryPill())
                .keyboardShortcut(.defaultAction)
                .disabled(problem != nil)
            }
        }
        .padding(28)
        .frame(width: 560)
        .interactiveDismissDisabled()
        .id(appState.languageVersion)
    }

    private func folderRow(_ title: String, detail: String, path: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.headline)
            HStack {
                Image(systemName: "folder.fill")
                    .foregroundColor(.accentColor)
                Text(path.wrappedValue)
                    .font(.system(size: 12, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Button(L10n.t("Change…", "Cambiar…")) { choose(path) }.buttonStyle(GhostPill()).controlSize(.small)
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.08)))
            Text(detail)
                .font(.caption)
                .foregroundColor(.secondary)
        }
    }

    private func choose(_ path: Binding<String>) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        var start = URL(fileURLWithPath: path.wrappedValue)
        while !FileManager.default.fileExists(atPath: start.path) && start.pathComponents.count > 1 {
            start.deleteLastPathComponent()
        }
        panel.directoryURL = start
        if panel.runModal() == .OK, let url = panel.url {
            path.wrappedValue = url.path
        }
    }
}
