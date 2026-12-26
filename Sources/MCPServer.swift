import Foundation
import AppKit

/// Native macOS Model Context Protocol (MCP) JSON-RPC 2.0 server over stdio.
/// Invoked via: `<ruta de Ordivo.app>/Contents/MacOS/Ordivo --mcp` (the registrar writes the real path).
/// Compatible with Antigravity, Claude Desktop, Cursor, Codex, and any standard MCP stdio client.
final class OrdivoMCPServer {
    static let liveReloadNotification = Notification.Name("com.cristianmunoz.ordivo.brainDidChangeExternally")

    static func runStdioLoop() {
        // Ensure stdout is unbuffered for line-delimited JSON-RPC MCP transport
        setbuf(stdout, nil)
        let server = OrdivoMCPServer()

        while let line = readLine(strippingNewline: true) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            guard let data = trimmed.data(using: .utf8),
                  let req = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                continue
            }
            if let response = server.handle(request: req) {
                server.writeJSON(response)
            }
        }
    }

    private func writeJSON(_ dict: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: dict, options: []),
              let str = String(data: data, encoding: .utf8) else { return }
        FileHandle.standardOutput.write(Data((str + "\n").utf8))
    }

    private func handle(request: [String: Any]) -> [String: Any]? {
        let id = request["id"]
        let method = request["method"] as? String ?? ""
        let params = request["params"] as? [String: Any] ?? [:]

        // Notifications have no id -> no JSON-RPC response required
        if id == nil {
            return nil
        }

        switch method {
        case "initialize":
            let clientVersion = (params["protocolVersion"] as? String) ?? "2024-11-05"
            return okResponse(id: id!, result: [
                "protocolVersion": clientVersion,
                "capabilities": [
                    "tools": ["listChanged": false]
                ],
                "serverInfo": [
                    "name": "ordivo-mcp",
                    "version": UpdateChecker.currentVersion
                ]
            ])

        case "ping":
            return okResponse(id: id!, result: [:])

        case "tools/list":
            return okResponse(id: id!, result: ["tools": Self.toolDefinitions])

        case "tools/call":
            let toolName = params["name"] as? String ?? ""
            let args = params["arguments"] as? [String: Any] ?? [:]
            let (text, isError) = executeTool(name: toolName, args: args)
            return okResponse(id: id!, result: [
                "content": [
                    ["type": "text", "text": text]
                ],
                "isError": isError
            ])

        default:
            return errorResponse(id: id!, code: -32601, message: "Method not found: \(method)")
        }
    }

    private func okResponse(id: Any, result: Any) -> [String: Any] {
        ["jsonrpc": "2.0", "id": id, "result": result]
    }

    private func errorResponse(id: Any, code: Int, message: String) -> [String: Any] {
        ["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message]]
    }

    private func notifyRunningAppOfBrainChange() {
        DistributedNotificationCenter.default().postNotificationName(
            Self.liveReloadNotification,
            object: nil,
            userInfo: nil,
            deliverImmediately: true
        )
    }

    private func prettyJSON(_ obj: Any) -> String {
        guard JSONSerialization.isValidJSONObject(obj),
              let data = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]),
              let str = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return str
    }

    // MARK: - Tool Execution

    private func executeTool(name: String, args: [String: Any]) -> (String, Bool) {
        let organizer = FileOrganizerService.shared
        // Read-only copy. Every write goes through organizer.updateSnapshot so the open app's changes survive.
        let snapshot = organizer.loadSnapshot()
        let readOnly = snapshot.settings.mcpReadOnlyMode

        let writeTools: Set<String> = [
            "ordivo_create_folder", "ordivo_organize_file",
            "ordivo_unify_duplicates", "ordivo_clean_caches",
            "ordivo_undo_move", "ordivo_sync_cloud"
        ]
        if readOnly && writeTools.contains(name) {
            return ("Ordivo MCP está en Modo Solo Lectura. Desactiva 'Solo lectura' en Ordivo → Ajustes → Inteligencia → Conectar mi IA (MCP) para permitir acciones seguras.", true)
        }

        switch name {
        case "ordivo_get_structure":
            let cats = snapshot.categories.map { c -> [String: Any] in
                ["name": c.name, "subtopics": c.subtopics, "extensions": c.extensions]
            }
            let rules = snapshot.explicitRules.map { r -> [String: Any] in
                [
                    "matchType": r.matchType.rawValue,
                    "pattern": r.pattern,
                    "targetCategory": r.targetCategory,
                    "targetSubtopic": r.targetSubtopic ?? ""
                ]
            }
            return (prettyJSON([
                "destinationRootPath": snapshot.settings.destinationRootPath,
                "categories": cats,
                "explicitRules": rules,
                "userContext": snapshot.settings.userContext
            ]), false)

        case "ordivo_get_status":
            let dest = snapshot.settings.destinationRootPath
            let mounted = organizer.isDestinationAvailable(rootPath: dest)
            let destFree = organizer.availableDiskSpaceString(for: dest) ?? "N/A"
            let macFree = organizer.availableDiskSpaceString(for: "/") ?? "N/A"
            let recentMoves = snapshot.moveHistory.prefix(10).map { m -> [String: Any] in
                [
                    "id": m.id.uuidString,
                    "filename": m.filename,
                    "category": m.category,
                    "subtopic": m.subtopic ?? "",
                    "destinationPath": m.destinationPath,
                    "wasDeduplicated": m.wasDeduplicated,
                    "undone": m.undone
                ]
            }
            return (prettyJSON([
                "destinationRootPath": dest,
                "destinationMounted": mounted,
                "destinationFreeSpace": destFree,
                "macFreeSpace": macFree,
                "totalLearnedSamples": snapshot.samples.count,
                "totalMoveHistory": snapshot.moveHistory.count,
                "stagedCount": snapshot.stagedItems.count,
                "aiProvider": snapshot.settings.aiProvider.rawValue,
                "deduplicateBySHA256": snapshot.settings.deduplicateBySHA256,
                "mcpReadOnlyMode": snapshot.settings.mcpReadOnlyMode,
                "cloud": [
                    "googleDriveEnabled": snapshot.settings.googleDriveSyncEnabled,
                    "iCloudEnabled": snapshot.settings.iCloudSyncEnabled,
                    "iCloudExcludeHeavyMedia": snapshot.settings.iCloudExcludeHeavyMedia,
                    "gcsEnabled": snapshot.settings.gcsSyncEnabled,
                    "excludedGitReposCount": snapshot.settings.cloudExcludedGitRepoRelativePaths.count
                ],
                "recentMoves": recentMoves
            ]), false)

        case "ordivo_scan_folder":
            let folderPath = (args["path"] as? String) ?? snapshot.settings.watchFolderPath
            let maxItems = min(200, max(1, (args["limit"] as? Int) ?? 50))
            let fm = FileManager.default
            guard fm.fileExists(atPath: folderPath) else {
                return ("La carpeta no existe: \(folderPath)", true)
            }
            let classifier = HybridClassifier(
                categories: snapshot.categories,
                samples: snapshot.samples,
                explicitRules: snapshot.explicitRules
            )
            let rootURL = URL(fileURLWithPath: folderPath)
            guard let names = try? fm.contentsOfDirectory(atPath: rootURL.path) else {
                return ("No se pudo leer la carpeta: \(folderPath)", true)
            }
            var items: [[String: Any]] = []
            for name in names.sorted().prefix(maxItems) where !name.hasPrefix(".") {
                let url = rootURL.appendingPathComponent(name)
                let feats = FeatureExtractor.shared.extract(from: url, deepContentScan: false, allowOCR: true, allowCloudDownload: false)
                let pred = classifier.predictLocal(features: feats)
                let rename = SmartRenamer.shared.suggestLocalFilename(
                    url: url, features: feats, category: pred.category, subtopic: pred.subtopic, settings: snapshot.settings
                )
                items.append([
                    "filename": name,
                    "path": url.path,
                    "documentType": feats.documentType?.shortBadge ?? "",
                    "category": pred.category,
                    "subtopic": pred.subtopic ?? "",
                    "confidence": Int(pred.confidence * 100),
                    "reason": pred.reasons.first ?? "",
                    "conflictNote": pred.conflictNote ?? "",
                    "suggestedFilename": rename ?? ""
                ])
            }
            return (prettyJSON(["folder": folderPath, "count": items.count, "items": items]), false)

        case "ordivo_list_git_repos":
            let repos = CacheCleanerService.shared.discoverGitRepos(under: snapshot.settings.destinationRootPath)
            let excludedSet = Set(snapshot.settings.cloudExcludedGitRepoRelativePaths)
            let list = repos.map { r -> [String: Any] in
                [
                    "name": r.name,
                    "relativePath": r.relativePath,
                    "sizeMB": round(Double(r.sizeBytes) / 1_048_576.0 * 10) / 10,
                    "branch": r.branch,
                    "hasRemote": r.hasRemote,
                    "remoteURL": r.remoteURL ?? "",
                    "uncommittedChanges": r.uncommittedCount,
                    "excludedFromCloud": excludedSet.contains(r.relativePath)
                ]
            }
            return (prettyJSON(["count": list.count, "repos": list]), false)

        case "ordivo_scan_caches":
            let caches = CacheCleanerService.shared.scanCaches(organizedRootPath: snapshot.settings.destinationRootPath)
            let list = caches.map { c -> [String: Any] in
                [
                    "name": c.name,
                    "category": c.category,
                    "safety": c.safety.rawValue,
                    "sizeMB": round(Double(c.sizeBytes) / 1_048_576.0 * 10) / 10,
                    "path": c.path
                ]
            }
            let totalMB = round(Double(caches.reduce(0) { $0 + $1.sizeBytes }) / 1_048_576.0 * 10) / 10
            return (prettyJSON(["count": list.count, "totalRecoverableMB": totalMB, "items": list]), false)

        case "ordivo_find_duplicates":
            let groups = CacheCleanerService.shared.scanExactDuplicates(under: snapshot.settings.destinationRootPath)
            let list = groups.prefix(50).map { g -> [String: Any] in
                [
                    "sha256": g.id,
                    "filename": g.filename,
                    "keepPath": g.keepPath,
                    "duplicatePaths": g.duplicatePaths,
                    "wastedKB": g.wastedBytes / 1024
                ]
            }
            let totalMB = round(Double(groups.reduce(0) { $0 + $1.wastedBytes }) / 1_048_576.0 * 10) / 10
            return (prettyJSON(["groupsCount": groups.count, "totalWastedMB": totalMB, "groups": list]), false)

        case "ordivo_create_folder":
            guard let category = args["category"] as? String, !category.isEmpty,
                  let subtopic = args["subtopic"] as? String, !subtopic.isEmpty else {
                return ("Parámetros requeridos: category y subtopic.", true)
            }
            let parts = subtopic.split(separator: "/").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            guard !parts.isEmpty, !parts.contains(where: FileOrganizerService.isDotsOnly) else {
                return ("Subcarpeta no válida: \(subtopic). Usa nombres, sin «.» ni «..».", true)
            }
            let cleanSub = parts.joined(separator: "/")
            guard let catName = snapshot.categories.first(where: { $0.name.lowercased() == category.lowercased() })?.name else {
                return ("Categoría no encontrada: \(category). Usa ordivo_get_structure para ver los pilares exactos.", true)
            }
            do {
                let dirURL = try organizer.destinationFolder(
                    root: URL(fileURLWithPath: snapshot.settings.destinationRootPath, isDirectory: true),
                    category: catName, subtopic: cleanSub)
                try organizer.updateSnapshot { latest in
                    guard let idx = latest.categories.firstIndex(where: { $0.name == catName }) else { return }
                    if !latest.categories[idx].subtopics.contains(cleanSub) {
                        latest.categories[idx].subtopics.append(cleanSub)
                    }
                }
                try? FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
                notifyRunningAppOfBrainChange()
                return (prettyJSON(["created": true, "category": catName, "subtopic": cleanSub, "diskPath": dirURL.path]), false)
            } catch {
                return ("No se pudo crear la subcarpeta: \(error.localizedDescription)", true)
            }

        case "ordivo_organize_file":
            guard let sourcePath = args["sourcePath"] as? String, !sourcePath.isEmpty else {
                return ("Parámetro requerido: sourcePath.", true)
            }
            let sourceURL = URL(fileURLWithPath: sourcePath)
            guard FileManager.default.fileExists(atPath: sourceURL.path) else {
                return ("El archivo no existe: \(sourcePath)", true)
            }
            guard Self.isAllowedSource(sourceURL, settings: snapshot.settings) else {
                return ("Ruta no permitida: \(sourcePath). Ordivo MCP solo organiza archivos de Descargas, Escritorio, Documentos, iCloud Drive o Google Drive, fuera de carpetas ocultas.", true)
            }
            let dryRun = (args["dryRun"] as? Bool) ?? false
            let classifier = HybridClassifier(
                categories: snapshot.categories,
                samples: snapshot.samples,
                explicitRules: snapshot.explicitRules
            )
            let feats = FeatureExtractor.shared.extract(from: sourceURL, deepContentScan: true)
            let pred = classifier.predictLocal(features: feats)
            let chosenCat = (args["category"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? pred.category
            let chosenSub = (args["subtopic"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? pred.subtopic
            let chosenName = (args["newFilename"] as? String).flatMap { $0.isEmpty ? nil : $0 }

            if dryRun {
                return (prettyJSON([
                    "dryRun": true,
                    "sourcePath": sourcePath,
                    "predictedCategory": chosenCat,
                    "predictedSubtopic": chosenSub ?? "",
                    "confidence": Int(pred.confidence * 100),
                    "conflictNote": pred.conflictNote ?? ""
                ]), false)
            }

            do {
                let (record, maybeStaged) = try organizer.organizeItem(
                    sourceURL: sourceURL,
                    category: chosenCat,
                    subtopic: chosenSub,
                    newFilename: chosenName,
                    destinationRootPath: snapshot.settings.destinationRootPath,
                    wasAutoMoved: false,
                    deduplicateBySHA256: snapshot.settings.deduplicateBySHA256
                )
                do {
                    try organizer.updateSnapshot { latest in
                        latest.moveHistory.insert(record, at: 0)
                        if latest.moveHistory.count > MoveRecord.historyLimit {
                            latest.moveHistory = Array(latest.moveHistory.prefix(MoveRecord.historyLimit))
                        }
                        if let s = maybeStaged { latest.stagedItems.append(s) }
                    }
                } catch {
                    return ("El archivo se movió a \(record.destinationPath), pero no quedó en el historial: \(error.localizedDescription)", true)
                }
                notifyRunningAppOfBrainChange()
                return (prettyJSON([
                    "success": true,
                    "moveId": record.id.uuidString,
                    "destinationPath": record.destinationPath,
                    "wasDeduplicated": record.wasDeduplicated,
                    "wasStaged": record.wasStaged
                ]), false)
            } catch {
                return ("Error al organizar archivo: \(error.localizedDescription)", true)
            }

        case "ordivo_unify_duplicates":
            let dryRun = (args["dryRun"] as? Bool) ?? true
            let groups = CacheCleanerService.shared.scanExactDuplicates(under: snapshot.settings.destinationRootPath)
            if dryRun {
                let wasteMB = round(Double(groups.reduce(0) { $0 + $1.wastedBytes }) / 1_048_576.0 * 10) / 10
                return (prettyJSON(["dryRun": true, "groups": groups.count, "recoverableMB": wasteMB]), false)
            }
            let res = CacheCleanerService.shared.trashRedundantDuplicates(groups)
            return (prettyJSON([
                "trashedCount": res.trashedCount,
                "freedMB": round(Double(res.freedBytes) / 1_048_576.0 * 10) / 10,
                "errors": res.errors
            ]), false)

        case "ordivo_clean_caches":
            let dryRun = (args["dryRun"] as? Bool) ?? true
            let caches = CacheCleanerService.shared.scanCaches(organizedRootPath: snapshot.settings.destinationRootPath)
            let safeOnly = caches.filter { $0.safety == .safe }
            if dryRun {
                let mb = round(Double(safeOnly.reduce(0) { $0 + $1.sizeBytes }) / 1_048_576.0 * 10) / 10
                return (prettyJSON(["dryRun": true, "safeItems": safeOnly.count, "recoverableMB": mb]), false)
            }
            let res = CacheCleanerService.shared.moveItemsToTrash(safeOnly)
            return (prettyJSON([
                "trashedCount": res.trashedCount,
                "freedMB": round(Double(res.freedBytes) / 1_048_576.0 * 10) / 10,
                "errors": res.errors
            ]), false)

        case "ordivo_undo_move":
            guard let moveId = args["moveId"] as? String,
                  let idx = snapshot.moveHistory.firstIndex(where: { $0.id.uuidString.lowercased() == moveId.lowercased() }) else {
                return ("No se encontró el movimiento con ID: \(args["moveId"] ?? "")", true)
            }
            let rec = snapshot.moveHistory[idx]
            guard !rec.undone else {
                return ("Ese movimiento ya se deshizo.", true)
            }
            do {
                let restored = try organizer.undoMove(rec)
                do {
                    try organizer.updateSnapshot { latest in
                        if let i = latest.moveHistory.firstIndex(where: { $0.id == rec.id }) {
                            latest.moveHistory[i].undone = true
                        }
                        latest.totalUndos += 1
                    }
                } catch {
                    return ("El archivo volvió a \(restored.path), pero el historial no se actualizó: \(error.localizedDescription)", true)
                }
                notifyRunningAppOfBrainChange()
                var result: [String: Any] = ["undone": true, "restoredPath": restored.path]
                if rec.wasDeduplicated, let service = rec.originalInCloudTrash {
                    result["note"] = "Se restauró una copia idéntica nueva; el original sigue en la papelera de \(service)."
                }
                return (prettyJSON(result), false)
            } catch {
                return ("No se pudo deshacer: \(error.localizedDescription)", true)
            }

        case "ordivo_sync_cloud":
            let sem = DispatchSemaphore(value: 0)
            var outcome: (Bool, String) = (false, "No ejecutado")
            Task {
                let result = await organizer.runMultiCloudBackup(settings: snapshot.settings)
                outcome = (result.success, result.summary)
                sem.signal()
            }
            sem.wait()
            return (prettyJSON(["success": outcome.0, "summary": outcome.1]), !outcome.0)

        default:
            return ("Herramienta desconocida: \(name)", true)
        }
    }

    /// Folders an MCP client may organize from: the watched folder, Downloads, Desktop, Documents,
    /// iCloud Drive and cloud drives (Google Drive and others). Hidden folders such as ~/.ssh stay out.
    static func isAllowedSource(_ url: URL, settings: AppSettings,
                                home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Bool {
        let tooBroad = Set(["/", home.standardizedFileURL.resolvingSymlinksInPath().path])
        let watched = settings.watchFolderPath.hasPrefix("/") ? [URL(fileURLWithPath: settings.watchFolderPath)] : []
        let roots = (watched + [
            home.appendingPathComponent("Downloads"),
            home.appendingPathComponent("Desktop"),
            home.appendingPathComponent("Documents"),
            home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs"),
            home.appendingPathComponent("Library/CloudStorage")
        ]).map { $0.standardizedFileURL.resolvingSymlinksInPath() }.filter { !tooBroad.contains($0.path) }
        // Resolve links so a shortcut inside Downloads cannot reach a private folder.
        let file = url.standardizedFileURL.resolvingSymlinksInPath()
        return roots.contains { root in
            guard FileOrganizerService.isInside(file, root: root) else { return false }
            let relative = file.path.dropFirst(root.path.count).split(separator: "/")
            return !relative.contains { $0.hasPrefix(".") }
        }
    }

    // MARK: - MCP Tool Schemas

    static let toolDefinitions: [[String: Any]] = [
        [
            "name": "ordivo_get_structure",
            "description": "Devuelve los pilares, subcarpetas, reglas fijas y el contexto personal configurados en Ordivo.",
            "inputSchema": ["type": "object", "properties": [:]]
        ],
        [
            "name": "ordivo_get_status",
            "description": "Devuelve espacio libre en Mac y Disco Externo, estado de nubes, estadísticas ML y últimos 10 movimientos.",
            "inputSchema": ["type": "object", "properties": [:]]
        ],
        [
            "name": "ordivo_scan_folder",
            "description": "Analiza una carpeta y devuelve las categorías sugeridas por Ordivo, confianza, nombres limpios y posibles conflictos.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "path": ["type": "string", "description": "Ruta absoluta a escanear (por defecto Descargas)."],
                    "limit": ["type": "integer", "description": "Máximo de archivos a listar (1-200, por defecto 50)."]
                ]
            ]
        ],
        [
            "name": "ordivo_list_git_repos",
            "description": "Lista los repositorios Git en el disco organizado con su tamaño, rama, remoto GitHub y estado de Espejo Ligero.",
            "inputSchema": ["type": "object", "properties": [:]]
        ],
        [
            "name": "ordivo_scan_caches",
            "description": "Escanea cachés regenerables (Xcode DerivedData, pnpm, npm, SwiftPM, pip, .next) sin borrar nada.",
            "inputSchema": ["type": "object", "properties": [:]]
        ],
        [
            "name": "ordivo_find_duplicates",
            "description": "Encuentra archivos 100% idénticos por huella SHA-256 fuera de repositorios Git.",
            "inputSchema": ["type": "object", "properties": [:]]
        ],
        [
            "name": "ordivo_create_folder",
            "description": "Crea una nueva subcarpeta en la estructura de Ordivo, en el disco y refresca la app en vivo.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "category": ["type": "string", "description": "Nombre exacto del pilar (ej: Empresas, Finanzas y Legal)."],
                    "subtopic": ["type": "string", "description": "Ruta de subcarpeta (ej: Plantillas y Borradores)."]
                ],
                "required": ["category", "subtopic"]
            ]
        ],
        [
            "name": "ordivo_organize_file",
            "description": "Organiza, renombra y mueve un archivo con verificación SHA-256 y deduplicación automática.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "sourcePath": ["type": "string", "description": "Ruta absoluta del archivo a organizar."],
                    "category": ["type": "string", "description": "Pilar destino opcional (si se omite, Ordivo predice)."],
                    "subtopic": ["type": "string", "description": "Subcarpeta destino opcional."],
                    "newFilename": ["type": "string", "description": "Nuevo nombre limpio opcional."],
                    "dryRun": ["type": "boolean", "description": "Si es true, simula sin mover el archivo."]
                ],
                "required": ["sourcePath"]
            ]
        ],
        [
            "name": "ordivo_unify_duplicates",
            "description": "Envía a la Papelera de macOS las copias 100% idénticas (SHA-256) conservando siempre el archivo principal.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "dryRun": ["type": "boolean", "description": "Por defecto true (solo simula). Pasa false para enviar copias a Papelera."]
                ]
            ]
        ],
        [
            "name": "ordivo_clean_caches",
            "description": "Envía los cachés Zona Verde (100% regenerables) a la Papelera de macOS.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "dryRun": ["type": "boolean", "description": "Por defecto true (solo simula). Pasa false para enviar a Papelera."]
                ]
            ]
        ],
        [
            "name": "ordivo_undo_move",
            "description": "Deshace un movimiento previo por su moveId restaurando el archivo a su ubicación original.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "moveId": ["type": "string", "description": "UUID del movimiento en moveHistory."]
                ],
                "required": ["moveId"]
            ]
        ],
        [
            "name": "ordivo_sync_cloud",
            "description": "Copia lo que falte a los destinos de nube activos, poco a poco y sin llenar el Mac, respetando exclusiones y fichas REPO_EN_GIT.md. Puede tardar horas si falta mucho.",
            "inputSchema": ["type": "object", "properties": [:]]
        ]
    ]
}

// MARK: - 1-Click MCP Client Auto-Registrar (Claude Desktop, Antigravity, Cursor)

enum MCPClientApp: String, CaseIterable, Identifiable {
    case antigravity = "Antigravity"
    case claudeDesktop = "Claude Desktop"
    case cursor = "Cursor"

    var id: String { rawValue }

    var configPath: String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        switch self {
        case .antigravity:
            return "\(home)/.gemini/antigravity/mcp_config.json"
        case .claudeDesktop:
            return "\(home)/Library/Application Support/Claude/claude_desktop_config.json"
        case .cursor:
            return "\(home)/.cursor/mcp.json"
        }
    }

    var icon: String {
        switch self {
        case .antigravity: return "sparkles"
        case .claudeDesktop: return "bubble.left.and.text.bubble.right.fill"
        case .cursor: return "chevron.left.forwardslash.chevron.right"
        }
    }
}

final class MCPClientRegistrar {
    static let shared = MCPClientRegistrar()
    private init() {}

    var executablePath: String {
        Bundle.main.executablePath ?? URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL.path
    }

    var snippetJSON: String {
        """
        {
          "mcpServers": {
            "ordivo": {
              "command": "\(executablePath)",
              "args": ["--mcp"]
            }
          }
        }
        """
    }

    func isRegistered(in client: MCPClientApp) -> Bool {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: client.configPath)),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let servers = root["mcpServers"] as? [String: Any] else {
            return false
        }
        return servers["ordivo"] != nil
    }

    func setRegistered(_ enable: Bool, in client: MCPClientApp) -> (Bool, String) {
        let fm = FileManager.default
        let url = URL(fileURLWithPath: client.configPath)
        let dir = url.deletingLastPathComponent()
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)

        var root: [String: Any] = [:]
        if fm.fileExists(atPath: url.path) {
            // Keep safety backup before modifying any external client config!
            let backup = URL(fileURLWithPath: url.path + ".ordivo.bak")
            try? fm.removeItem(at: backup)
            try? fm.copyItem(at: url, to: backup)
            if let data = try? Data(contentsOf: url),
               let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                root = parsed
            }
        }

        var servers = (root["mcpServers"] as? [String: Any]) ?? [:]
        if enable {
            servers["ordivo"] = [
                "command": executablePath,
                "args": ["--mcp"]
            ]
        } else {
            servers.removeValue(forKey: "ordivo")
        }
        root["mcpServers"] = servers

        do {
            let outData = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
            try outData.write(to: url, options: .atomic)
            return (true, enable
                ? "✓ Ordivo MCP conectado en \(client.rawValue). Reinicia \(client.rawValue) para ver las 12 herramientas."
                : "✓ Ordivo MCP desconectado de \(client.rawValue).")
        } catch {
            return (false, "No se pudo actualizar \(client.rawValue): \(error.localizedDescription)")
        }
    }
}
