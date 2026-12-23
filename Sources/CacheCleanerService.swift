import Foundation
import AppKit

enum CacheSafetyLevel: String, Codable, CaseIterable {
    case safe = "100% Regenerable"
    case review = "Revisar (>30 días sin uso)"
}

struct CacheCleanupItem: Identifiable, Hashable {
    let id = UUID()
    let name: String
    let subtitle: String
    let path: String
    let sizeBytes: Int64
    let safety: CacheSafetyLevel
    let category: String
    var isSelected: Bool
}

struct DuplicateGroup: Identifiable, Hashable {
    let id: String // SHA-256 hex digest
    let fileSize: Int64
    let keepPath: String
    let duplicatePaths: [String]
    var isSelected: Bool = true

    var wastedBytes: Int64 {
        fileSize * Int64(duplicatePaths.count)
    }

    var filename: String {
        URL(fileURLWithPath: keepPath).lastPathComponent
    }
}

struct GitRepoCloudInfo: Identifiable, Hashable {
    var id: String { relativePath }
    let name: String
    let relativePath: String
    let fullPath: String
    let sizeBytes: Int64
    let remoteURL: String?
    let branch: String
    let lastCommit: String
    let uncommittedCount: Int

    var hasRemote: Bool {
        guard let r = remoteURL?.trimmingCharacters(in: .whitespacesAndNewlines) else { return false }
        return !r.isEmpty
    }
}

final class CacheCleanerService {
    static let shared = CacheCleanerService()

    // Hardcoded safety shield: NEVER suggest or delete anything matching these
    private let protectedNames: Set<String> = [
        ".git", ".env", ".env.local", ".env.production", "Archives", "Keychains", "Documents"
    ]

    private init() {}

    /// Scans safe regenerable dev/package caches on Mac + inside the organized destination root.
    /// Never touches .git, .env, Xcode Archives, source code, or personal documents.
    func scanCaches(organizedRootPath: String) -> [CacheCleanupItem] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        var results: [CacheCleanupItem] = []

        // 1. Standard macOS developer & package-manager caches (100% regenerable)
        let systemCaches: [(name: String, subtitle: String, path: String, category: String)] = [
            ("Xcode DerivedData", "Builds intermedios de Xcode (se regeneran al compilar)", "\(home)/Library/Developer/Xcode/DerivedData", "Xcode / Swift"),
            ("SwiftPM Cache", "Caché de paquetes Swift Package Manager", "\(home)/Library/Caches/org.swift.swiftpm", "Xcode / Swift"),
            ("npm Cache", "Caché global de descargas npm (~/.npm)", "\(home)/.npm", "Node / JS"),
            ("pnpm Store (Mac)", "Almacén local de paquetes pnpm", "\(home)/Library/pnpm/store", "Node / JS"),
            ("Yarn Cache", "Caché local de paquetes Yarn", "\(home)/Library/Caches/Yarn", "Node / JS"),
            ("Homebrew Cache", "Instaladores descargados de Homebrew", "\(home)/Library/Caches/Homebrew", "macOS Dev"),
            ("pip Cache", "Paquetes wheel descargados de Python pip", "\(home)/Library/Caches/pip", "Python"),
            ("uv Cache", "Caché global de Python uv", "\(home)/Library/Caches/uv", "Python"),
            ("CocoaPods Cache", "Caché local de specs y pods", "\(home)/Library/Caches/CocoaPods", "Xcode / Swift"),
        ]

        for entry in systemCaches {
            guard fm.fileExists(atPath: entry.path) else { continue }
            let sz = fastDirectorySizeBytes(entry.path)
            if sz >= 1_000_000 { // >= 1 MB
                results.append(CacheCleanupItem(
                    name: entry.name,
                    subtitle: entry.subtitle,
                    path: entry.path,
                    sizeBytes: sz,
                    safety: .safe,
                    category: entry.category,
                    isSelected: true
                ))
            }
        }

        // 2. Scan inside organizedRootPath for regenerable build/cache artifacts & stale node_modules
        if fm.fileExists(atPath: organizedRootPath) {
            let safeDirNames: Set<String> = [
                ".next", ".turbo", "__pycache__", "DerivedData", "pnpm-store", ".pnpm-store", "pnpm-store-backup"
            ]
            let reviewDirNames: Set<String> = ["node_modules", ".venv", "venv", ".build"]
            let rootURL = URL(fileURLWithPath: organizedRootPath, isDirectory: true)
            let thirtyDaysAgo = Date().addingTimeInterval(-30 * 24 * 3600)

            func walk(_ dir: URL, depth: Int) {
                guard depth <= 7 else { return }
                guard let names = try? fm.contentsOfDirectory(atPath: dir.path) else { return }
                for name in names {
                    if protectedNames.contains(name) { continue }
                    let child = dir.appendingPathComponent(name)
                    var isDir: ObjCBool = false
                    guard fm.fileExists(atPath: child.path, isDirectory: &isDir), isDir.boolValue else { continue }

                    if safeDirNames.contains(name) {
                        let sz = fastDirectorySizeBytes(child.path)
                        if sz >= 2_000_000 { // >= 2 MB
                            let parentName = dir.lastPathComponent
                            results.append(CacheCleanupItem(
                                name: "\(parentName) / \(name)",
                                subtitle: "Caché de build o gestor de paquetes en Disco Externo (100% regenerable)",
                                path: child.path,
                                sizeBytes: sz,
                                safety: .safe,
                                category: "Disco Externo",
                                isSelected: true
                            ))
                        }
                        continue
                    }

                    if reviewDirNames.contains(name) {
                        let sz = fastDirectorySizeBytes(child.path)
                        if sz >= 25_000_000 { // >= 25 MB worth reviewing
                            let modDate = (try? fm.attributesOfItem(atPath: child.path)[.modificationDate] as? Date) ?? Date()
                            let isStale = modDate < thirtyDaysAgo
                            let daysOld = max(0, Int(Date().timeIntervalSince(modDate) / 86400))
                            let parentName = dir.lastPathComponent
                            results.append(CacheCleanupItem(
                                name: "\(parentName) / \(name)",
                                subtitle: isStale
                                    ? "Sin cambios hace \(daysOld) días · regenerable con npm/pnpm install o venv"
                                    : "Proyecto reciente (hace \(daysOld) días) · solo marca si ya no lo compilas hoy",
                                path: child.path,
                                sizeBytes: sz,
                                safety: .review,
                                category: "Dependencias de Proyectos",
                                isSelected: false // Never auto-checked for review items!
                            ))
                        }
                        continue
                    }

                    if name.hasPrefix(".") { continue }
                    walk(child, depth: depth + 1)
                }
            }

            walk(rootURL, depth: 0)
        }

        return results.sorted { a, b in
            if a.safety != b.safety { return a.safety == .safe }
            return a.sizeBytes > b.sizeBytes
        }
    }

    /// Safely moves selected cache items to macOS Trash (reversible!) instead of permanent rm -rf.
    func moveItemsToTrash(_ items: [CacheCleanupItem]) -> (trashedCount: Int, freedBytes: Int64, errors: [String]) {
        let fm = FileManager.default
        var trashed = 0
        var freed: Int64 = 0
        var errors: [String] = []

        for item in items {
            let url = URL(fileURLWithPath: item.path)
            let lastComp = url.lastPathComponent
            if protectedNames.contains(lastComp) {
                errors.append("Protegido por seguridad: \(item.name)")
                continue
            }
            guard fm.fileExists(atPath: item.path) else { continue }
            do {
                try fm.trashItem(at: url, resultingItemURL: nil)
                trashed += 1
                freed += item.sizeBytes
            } catch {
                errors.append("\(item.name): \(error.localizedDescription)")
            }
        }
        return (trashed, freed, errors)
    }

    /// Discovers all Git repositories under the organized root so users can selectively exclude
    /// heavy repos from cloud backup while leaving a lightweight REPO_EN_GIT.md manifest in the cloud.
    func discoverGitRepos(under rootPath: String) -> [GitRepoCloudInfo] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: rootPath) else { return [] }
        let rootURL = URL(fileURLWithPath: rootPath, isDirectory: true)
        let skip: Set<String> = ["node_modules", ".build", "DerivedData", ".venv", "venv", "pnpm-store", "pnpm-store-backup"]
        var found: [GitRepoCloudInfo] = []

        func walk(_ dir: URL, depth: Int) {
            guard depth <= 5 else { return }
            let gitMarker = dir.appendingPathComponent(".git")
            if depth > 0 && fm.fileExists(atPath: gitMarker.path) {
                let rel = dir.path.hasPrefix(rootURL.path + "/")
                    ? String(dir.path.dropFirst(rootURL.path.count + 1))
                    : dir.lastPathComponent
                let sz = fastDirectorySizeBytes(dir.path)
                let remote = runGit(["-C", dir.path, "remote", "get-url", "origin"])
                let branch = runGit(["-C", dir.path, "rev-parse", "--abbrev-ref", "HEAD"]) ?? "main"
                let last = runGit(["-C", dir.path, "log", "-1", "--format=%h %ad %s", "--date=short"]) ?? "Sin commits"
                let statusOut = runGit(["-C", dir.path, "status", "--porcelain"]) ?? ""
                let dirtyCount = statusOut.split(separator: "\n").count

                found.append(GitRepoCloudInfo(
                    name: dir.lastPathComponent,
                    relativePath: rel,
                    fullPath: dir.path,
                    sizeBytes: sz,
                    remoteURL: remote,
                    branch: branch,
                    lastCommit: last,
                    uncommittedCount: dirtyCount
                ))
                return // Don't recurse inside a Git repo
            }

            guard let names = try? fm.contentsOfDirectory(atPath: dir.path) else { return }
            for name in names.sorted() {
                if name.hasPrefix(".") || skip.contains(name) { continue }
                let child = dir.appendingPathComponent(name)
                var isDir: ObjCBool = false
                if fm.fileExists(atPath: child.path, isDirectory: &isDir), isDir.boolValue {
                    walk(child, depth: depth + 1)
                }
            }
        }

        walk(rootURL, depth: 0)
        return found.sorted { $0.sizeBytes > $1.sizeBytes }
    }

    /// Scans organizedRootPath for exact byte-for-byte duplicate files using size pre-grouping + streaming SHA-256.
    /// Automatically skips .git, node_modules, .venv, build caches, and tiny files (< 10 KB).
    func scanExactDuplicates(under rootPath: String) -> [DuplicateGroup] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: rootPath) else { return [] }
        let rootURL = URL(fileURLWithPath: rootPath, isDirectory: true)
        let skipDirs: Set<String> = [
            ".git", "node_modules", ".next", "dist", "build", ".build", "DerivedData",
            ".venv", "venv", ".venv-cv", ".venv-redes", "__pycache__", "pnpm-store",
            "pnpm-store-backup", ".claude", "Pods", ".Trash"
        ]

        // Stage 1: Group regular files >= 10 KB by exact byte size (fast stat only)
        var bySize: [Int64: [URL]] = [:]

        func walk(_ dir: URL, depth: Int) {
            guard depth <= 7 else { return }
            guard let items = try? fm.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey],
                options: [.skipsHiddenFiles]
            ) else { return }

            for url in items {
                let name = url.lastPathComponent
                if skipDirs.contains(name) { continue }
                guard let vals = try? url.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]) else { continue }
                if vals.isSymbolicLink == true { continue }

                if vals.isDirectory == true {
                    // Never scan inside .git repos (codebases can legitimately share boilerplate/assets across repos)
                    if fm.fileExists(atPath: url.appendingPathComponent(".git").path) { continue }
                    walk(url, depth: depth + 1)
                } else if vals.isRegularFile == true {
                    let sz = Int64(vals.fileSize ?? 0)
                    if sz >= 10_240 { // >= 10 KB
                        bySize[sz, default: []].append(url)
                    }
                }
            }
        }

        walk(rootURL, depth: 0)

        // Stage 2: Compute streaming SHA-256 ONLY for same-size candidates
        var groups: [DuplicateGroup] = []
        for (sz, urls) in bySize where urls.count >= 2 {
            var byHash: [String: [URL]] = [:]
            for u in urls {
                if let h = FileOrganizerService.shared.sha256Hex(of: u) {
                    byHash[h, default: []].append(u)
                }
            }
            for (hash, matchingURLs) in byHash where matchingURLs.count >= 2 {
                // Choose cleanest canonical path to KEEP:
                // prefer files WITHOUT " (2)"/" (3)" suffix, and shorter/cleaner paths
                let sorted = matchingURLs.sorted { a, b in
                    let aCopy = a.lastPathComponent.range(of: #" \(\d+\)\."#, options: .regularExpression) != nil
                    let bCopy = b.lastPathComponent.range(of: #" \(\d+\)\."#, options: .regularExpression) != nil
                    if aCopy != bCopy { return !aCopy }
                    if a.path.count != b.path.count { return a.path.count < b.path.count }
                    return a.path < b.path
                }
                let keep = sorted[0].path
                let dups = sorted.dropFirst().map { $0.path }
                groups.append(DuplicateGroup(
                    id: hash,
                    fileSize: sz,
                    keepPath: keep,
                    duplicatePaths: dups,
                    isSelected: true
                ))
            }
        }

        return groups.sorted { $0.wastedBytes > $1.wastedBytes }
    }

    /// Sends only the redundant duplicate copies (NEVER the canonical kept file) to macOS Trash.
    /// The scan may be old: the kept file and each copy are checked again (size and SHA-256) right before.
    func trashRedundantDuplicates(_ groups: [DuplicateGroup], trash: (URL) throws -> Void = { url in
        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
    }) -> (trashedCount: Int, freedBytes: Int64, errors: [String]) {
        let fm = FileManager.default
        var trashed = 0
        var freed: Int64 = 0
        var errors: [String] = []

        for g in groups {
            // Safety guard: the canonical copy must still exist with the scanned content.
            guard isUnchangedCopy(g.keepPath, of: g) else {
                errors.append("Se omitió \(g.filename): el original ya no está en \(g.keepPath) o cambió desde el análisis.")
                continue
            }
            for dupPath in g.duplicatePaths {
                guard dupPath != g.keepPath, fm.fileExists(atPath: dupPath) else { continue }
                guard isUnchangedCopy(dupPath, of: g) else {
                    errors.append("Se omitió \(URL(fileURLWithPath: dupPath).lastPathComponent): cambió desde el análisis.")
                    continue
                }
                do {
                    try trash(URL(fileURLWithPath: dupPath))
                    trashed += 1
                    freed += g.fileSize
                } catch {
                    errors.append("\(URL(fileURLWithPath: dupPath).lastPathComponent): \(error.localizedDescription)")
                }
            }
        }
        return (trashed, freed, errors)
    }

    /// A regular file (not a link) whose size and SHA-256 still match the scanned group.
    private func isUnchangedCopy(_ path: String, of group: DuplicateGroup) -> Bool {
        let url = URL(fileURLWithPath: path)
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              values.isRegularFile == true, values.isSymbolicLink != true,
              Int64(values.fileSize ?? -1) == group.fileSize else { return false }
        return FileOrganizerService.shared.sha256Hex(of: url) == group.id
    }

    func fastDirectorySizeBytes(_ path: String) -> Int64 {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/du")
        proc.arguments = ["-sk", path]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = Pipe()
        do {
            try proc.run()
            proc.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            if let str = String(data: data, encoding: .utf8),
               let firstToken = str.split(whereSeparator: { $0 == "\t" || $0 == " " || $0 == "\n" }).first,
               let kb = Int64(firstToken) {
                return kb * 1024
            }
        } catch {}
        return 0
    }

    private func runGit(_ args: [String]) -> String? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        proc.arguments = args
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = Pipe()
        do {
            try proc.run()
            proc.waitUntilExit()
            guard proc.terminationStatus == 0 else { return nil }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            let out = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return (out?.isEmpty == false) ? out : nil
        } catch {
            return nil
        }
    }
}
