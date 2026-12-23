import Foundation

struct AuditFinding: Identifiable {
    let id = UUID()
    let url: URL
    let filename: String
    let fileSize: Int64
    let currentCategory: String
    let currentSubtopic: String?
    let currentRelativePath: String
    let features: FileFeatures
    var suggestedCategory: String
    var suggestedSubtopic: String?
    let confidence: Double
    let reason: String
    var isSelected: Bool = true
}

final class FolderAuditorService {
    static let shared = FolderAuditorService()
    private init() {}

    /// Evaluates already-organized files under `organizedRootPath` using ONLY the file's intrinsic identity
    /// (name, extension, PDF/text content, OCR, Apple Vision — ignoring its current folder so there is zero bias).
    /// NEVER enters inside `.git` repositories or build/cache folders.
    func auditOrganizedFolders(
        organizedRootPath: String,
        focusCategory: String? = nil,
        classifier: HybridClassifier
    ) -> [AuditFinding] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: organizedRootPath) else { return [] }
        let rootURL = URL(fileURLWithPath: organizedRootPath, isDirectory: true)

        let skipDirs: Set<String> = [
            ".git", "node_modules", ".next", "dist", "build", ".build", "DerivedData",
            ".venv", "venv", ".venv-cv", ".venv-redes", "__pycache__", "pnpm-store",
            "pnpm-store-backup", ".claude", "Pods", ".Trash"
        ]
        let knownCategoryNames = Set(classifier.categories.map { $0.name })
        let topDirs: [String]
        if let focus = focusCategory, !focus.isEmpty, focus != "Todos los pilares" {
            topDirs = [focus]
        } else {
            topDirs = ((try? fm.contentsOfDirectory(atPath: rootURL.path)) ?? [])
                .filter { !($0.hasPrefix(".")) && knownCategoryNames.contains($0) }
                .sorted()
        }

        var findings: [AuditFinding] = []
        var scannedCount = 0
        let maxAuditScanFiles = 1500

        for catName in topDirs {
            let catURL = rootURL.appendingPathComponent(catName, isDirectory: true)
            guard fm.fileExists(atPath: catURL.path) else { continue }

            func walk(_ dir: URL, relSub: String, depth: Int) {
                guard depth <= 6, scannedCount < maxAuditScanFiles else { return }
                guard let items = try? fm.contentsOfDirectory(
                    at: dir,
                    includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey],
                    options: [.skipsHiddenFiles]
                ) else { return }

                for url in items {
                    if scannedCount >= maxAuditScanFiles { return }
                    let name = url.lastPathComponent
                    if skipDirs.contains(name) || name == "REPO_EN_GIT.md" { continue }
                    guard let vals = try? url.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]) else { continue }
                    if vals.isSymbolicLink == true { continue }

                    if vals.isDirectory == true {
                        // Hard shield: NEVER audit or touch files inside Git repositories
                        if fm.fileExists(atPath: url.appendingPathComponent(".git").path) { continue }
                        let nextSub = relSub.isEmpty ? name : "\(relSub)/\(name)"
                        walk(url, relSub: nextSub, depth: depth + 1)
                    } else if vals.isRegularFile == true {
                        scannedCount += 1
                        let size = Int64(vals.fileSize ?? 0)
                        // Extract file's intrinsic features WITHOUT parentPath bias!
                        var unbiased = FeatureExtractor.shared.extract(from: url, deepContentScan: false)
                        unbiased.parentPath = ""
                        unbiased.parentTokens = []

                        let pred = classifier.predictLocal(features: unbiased)
                        let relDisplay = relSub.isEmpty ? catName : "\(catName)/\(relSub)"

                        // Flag 1: Strong cross-pillar mismatch (intrinsic file identity strongly points elsewhere)
                        let strongPillarMismatch = pred.category != catName && (
                            pred.confidence >= 0.72 ||
                            (pred.reasons.first?.hasPrefix("Identidad del archivo:") == true) ||
                            (pred.reasons.first?.hasPrefix("Empresa propia:") == true) ||
                            (pred.reasons.first?.hasPrefix("Cliente/Consultoría:") == true) ||
                            (pred.reasons.first?.hasPrefix("Finanzas/Legal:") == true) ||
                            (pred.reasons.first?.hasPrefix("Personal/Formación:") == true)
                        )

                        // Flag 2: Same pillar, but clearly wrong company/subtopic (e.g. plantilla inside Bancos, or one company's file inside another)
                        let foldedFile = name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current).lowercased()
                        let foldedRel = relSub.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current).lowercased()
                        let templateInWrongPlace = (foldedFile.contains("plantilla") || foldedFile.contains("borrador") || foldedFile.contains("ejemplo"))
                            && !foldedRel.contains("plantillas")

                        var wrongVentureInsideEmpresas = false
                        if catName == "Empresas" {
                            let ventures = Profile.ventures
                            let currentV = ventures.first { foldedRel.contains($0) }
                            let fileV = ventures.first { foldedFile.contains($0) || foldedFile.contains($0.replacingOccurrences(of: " ", with: "-")) }
                            if let cv = currentV, let fv = fileV, cv != fv {
                                wrongVentureInsideEmpresas = true
                            }
                        }

                        if strongPillarMismatch || templateInWrongPlace || wrongVentureInsideEmpresas {
                            let targetCat = templateInWrongPlace ? "Finanzas y Legal" : pred.category
                            let targetSub = templateInWrongPlace ? "Plantillas y Borradores" : pred.subtopic
                            // Avoid flagging if target equals current location
                            if targetCat == catName && (targetSub ?? "").lowercased() == relSub.lowercased() {
                                continue
                            }
                            let reasonText = templateInWrongPlace
                                ? "Documento tipo plantilla/borrador ubicado fuera de Plantillas y Borradores"
                                : (wrongVentureInsideEmpresas
                                    ? "Nombre de empresa en el archivo no coincide con la carpeta actual"
                                    : (pred.reasons.first ?? "El contenido/nombre apunta a \(targetCat)"))

                            findings.append(AuditFinding(
                                url: url,
                                filename: name,
                                fileSize: size,
                                currentCategory: catName,
                                currentSubtopic: relSub.isEmpty ? nil : relSub,
                                currentRelativePath: relDisplay,
                                features: unbiased,
                                suggestedCategory: targetCat,
                                suggestedSubtopic: targetSub,
                                confidence: templateInWrongPlace ? 0.92 : pred.confidence,
                                reason: reasonText,
                                isSelected: true
                            ))
                        }
                    }
                }
            }

            walk(catURL, relSub: "", depth: 0)
        }

        return findings.sorted { $0.confidence > $1.confidence }
    }
}
