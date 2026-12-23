import Foundation
import AppKit
import ImageIO
import PDFKit
import UniformTypeIdentifiers
import Vision

final class FeatureExtractor {
    static let shared = FeatureExtractor()

    private let stopWords: Set<String> = [
        "de", "la", "el", "en", "y", "a", "los", "las", "del", "al", "un", "una",
        "por", "para", "con", "sin", "su", "sus", "que", "es", "se", "no", "si",
        "como", "mas", "pero", "este", "esta", "estos", "estas", "ese", "esa",
        "todo", "todos", "toda", "todas", "solo", "puede", "pueden", "hacer",
        "sobre", "entre", "desde", "hasta", "cada", "cual", "cuando", "donde",
        "tiene", "tienen", "partir", "obtiene", "siguientes", "siguiendo", "pasos",
        "unos", "unas", "son", "ser", "fue", "han", "hay", "muy", "tambien",
        "the", "of", "and", "to", "in", "for", "on", "at", "by", "from", "with",
        "copy", "copia", "final", "nuevo", "nueva", "new", "file", "archivo",
        "download", "descarga", "scaled", "preview", "img", "image", "photo",
        "version", "v1", "v2", "v3", "pdf", "png", "jpg", "jpeg", "mp4"
    ]

    private let devMarkerFiles: [(String, String)] = [
        ("package.json", "node_project"),
        (".git", "git_repo"),
        ("Cargo.toml", "rust_project"),
        ("go.mod", "go_project"),
        ("requirements.txt", "python_project"),
        ("pyproject.toml", "python_project"),
        ("Podfile", "ios_project"),
        ("Package.swift", "swift_project"),
        ("pubspec.yaml", "flutter_project"),
        ("Dockerfile", "docker_project"),
        ("docker-compose.yml", "docker_project"),
        ("next.config.js", "nextjs_project"),
        ("next.config.mjs", "nextjs_project"),
        ("next.config.ts", "nextjs_project"),
        ("vite.config.ts", "vite_project"),
        ("vite.config.js", "vite_project"),
        ("tsconfig.json", "typescript_project"),
        ("index.html", "web_project"),
        ("firebase.json", "firebase_project"),
        ("README.md", "code_repo")
    ]

    /// Returns true if the file is an evicted cloud placeholder (e.g. Google Drive streaming / iCloud dataless file)
    static func isCloudDatalessPlaceholder(url: URL) -> Bool {
        var st = stat()
        guard lstat(url.path, &st) == 0 else { return false }
        return st.st_size > 0 && st.st_blocks == 0
    }

    func extract(from url: URL, deepContentScan: Bool = true, allowOCR: Bool = true, allowCloudDownload: Bool = true, metadataOnly: Bool = false) -> FileFeatures {
        let fm = FileManager.default
        var isDirObj: ObjCBool = false
        let exists = fm.fileExists(atPath: url.path, isDirectory: &isDirObj)
        let isDir = exists && isDirObj.boolValue
        let filename = url.lastPathComponent
        let ext = isDir ? "" : url.pathExtension.lowercased()
        let fileSize = Self.itemSize(url: url, isDirectory: isDir)
        let domain = extractWhereFromDomain(url: url)

        let baseName = isDir ? filename : url.deletingPathExtension().lastPathComponent
        let nameTokens = tokenize(baseName)
        let (parentPath, parentTokens) = extractMeaningfulParentContext(for: url)
        let utiGroup = classifyUTIGroup(ext: ext, isDirectory: isDir)

        var devSignals: [String] = []
        var contentTokens: [String] = []
        var rawExtractedText = ""
        var faceCount = 0
        var visionLabels: [String] = []
        var recognizedPeople: [String] = []
        var photoScene: PhotoSceneContext? = nil
        var hasGPSLocation = false

        // Always read document content when filename carries no descriptive words (e.g. 2026-08-03_014.pdf)
        // unless it's an uncached cloud placeholder during a bulk folder listing (read on click / AI pass instead!)
        let isGenericDocumentName = !isDir && nameTokens.isEmpty && ["pdf", "docx", "pptx", "xlsx", "odt", "rtf", "txt", "md"].contains(ext)
        let canReadBytesNow = allowCloudDownload || !Self.isCloudDatalessPlaceholder(url: url)

        if isDir {
            devSignals = inspectDirectory(url: url, nameTokens: nameTokens)
        } else if !metadataOnly && canReadBytesNow && (deepContentScan || isGenericDocumentName) {
            let shouldOCR = allowOCR && (deepContentScan || isGenericDocumentName)
            let (snippetTokens, extraSignals, rawSnippet) = extractFileContentTokens(url: url, ext: ext, fileSize: fileSize, allowPDFOCR: shouldOCR)
            contentTokens = snippetTokens
            devSignals.append(contentsOf: extraSignals)
            rawExtractedText = rawSnippet

            if deepContentScan && utiGroup == "image" && fileSize < 25_000_000 {
                let exif = extractImageEXIFHints(url: url)
                hasGPSLocation = exif.hasGPS

                let visionResult = analyzeImageWithVision(url: url)
                faceCount = visionResult.faceCount
                visionLabels = visionResult.labels
                if !visionResult.ocrTokens.isEmpty {
                    contentTokens.append(contentsOf: visionResult.ocrTokens)
                }
                if !visionResult.rawOCRText.isEmpty {
                    rawExtractedText += " " + visionResult.rawOCRText
                }

                // Match detected faces against user's labeled People profiles (100% local, 0 tokens!)
                if faceCount > 0 {
                    recognizedPeople = FaceRecognitionService.shared.recognizePeopleNames(url: url)
                }

                photoScene = classifyPhotoScene(
                    filename: filename,
                    faceCount: faceCount,
                    labels: visionLabels,
                    ocrText: visionResult.rawOCRText,
                    hasGPS: hasGPSLocation,
                    hasCameraEXIF: exif.hasCamera
                )
            }
        }

        // Extra dev signal from filename patterns
        if filename.hasPrefix("client_secret_") || filename.contains("n8n") || ext == "pkpass" || ext == "cer" {
            devSignals.append("dev_artifact")
        }

        let company = ext == "pdf" ? dianCompany(in: rawExtractedText) : nil
        if let company { contentTokens.insert(contentsOf: tokenize(company), at: 0) }
        let detectedDocType: DocumentType? = isDir ? nil : company != nil ? .taxDIAN : detectDocumentType(
            filename: filename,
            ext: ext,
            rawText: rawExtractedText,
            contentTokens: contentTokens,
            visionLabels: visionLabels
        )

        var features = FileFeatures(
            filename: filename,
            fileExtension: ext,
            isDirectory: isDir,
            fileSize: fileSize,
            sourceDomain: domain,
            tokens: nameTokens,
            contentTokens: Array(contentTokens.prefix(28)),
            devSignals: Array(Set(devSignals)).sorted(),
            utiGroup: utiGroup,
            faceCount: faceCount,
            visionLabels: visionLabels,
            parentPath: parentPath,
            parentTokens: parentTokens,
            documentType: detectedDocType,
            recognizedPeople: recognizedPeople,
            photoScene: photoScene,
            hasGPSLocation: hasGPSLocation
        )
        if features.isDocument && !rawExtractedText.isEmpty {
            features.documentHeading = SmartRenamer.shared.documentHeading(text: rawExtractedText, ext: ext, type: detectedDocType) ?? ""
        }
        if ext == "pdf" && !rawExtractedText.isEmpty {
            features.dianCompany = company ?? ""
            if let company, rawExtractedText.localizedCaseInsensitiveContains("Anticipo SIMPLE") {
                var heading = "\(company.capitalized) DIAN Anticipo SIMPLE"
                let header = String(rawExtractedText.prefix(250))
                if let period = header.range(of: #"(?i)per[ií]odo\s+2\s*0\s*\d\s*\d\s+[1-6]\b"#, options: .regularExpression) {
                    let digits = header[period].filter(\.isNumber)
                    heading += " \(digits.prefix(4)) Periodo \(digits.suffix(1))"
                }
                features.documentHeading = heading
            }
        }
        return features
    }

    // Only read the first taxpayer field, never a company mentioned elsewhere.
    func dianCompany(in text: String) -> String? {
        let header = String(text.prefix(1600)).folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
        guard header.contains("espacio reservado para la dian"),
              let field = header.range(of: #"\b11\.\s*razon\s+social\b"#, options: .regularExpression) else { return nil }
        let value = String(header[field.upperBound...].prefix(150))
        let pattern = #"^\s*(?:12\.\s*cod\.?\s*direccion\s*(?:seccional)?\s*)?([\p{L}\d][\p{L}\d &-]{0,65}?)\s+s\.?\s*a\.?\s*s\.?(?=\s|$)"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)),
              let range = Range(match.range(at: 1), in: value) else { return nil }
        return String(value[range]).trimmingCharacters(in: .whitespaces)
    }

    /// Extracts up to 4 meaningful ancestor folder names (ignoring generic system/cloud root segments)
    /// so files like `01_EMPRESA_ACME/Marketing_Ventas/banner.png` inherit their true project/company context.
    private func extractMeaningfulParentContext(for url: URL) -> (String, [String]) {
        // The user's own folder and disk names say nothing about the file.
        let genericRoots = Set([
            "/", "users", "library", "cloudstorage", "mobile documents",
            "com~apple~clouddocs", "my drive", "mi unidad", "downloads",
            "documents", "desktop", "volumes", "organizado", "respaldo_ordivo",
            "datos", "personal", NSUserName().lowercased()
        ] + Profile.ignoredFolderNames)
        let comps = url.deletingLastPathComponent().pathComponents.filter { comp in
            let low = comp.lowercased()
            if genericRoots.contains(low) { return false }
            if low.hasPrefix("googledrive-") { return false }
            if low.hasPrefix(".") { return false }
            return true
        }
        let meaningful = comps
        let joinedPath = meaningful.joined(separator: "/")
        let tokens = tokenize(meaningful.joined(separator: " "))
        return (joinedPath, tokens)
    }

    func tokenize(_ text: String) -> [String] {
        // Split camelCase before lowercasing
        var spaced = ""
        let chars = Array(text)
        for i in 0..<chars.count {
            let c = chars[i]
            if i > 0 && c.isUppercase && chars[i - 1].isLowercase {
                spaced.append(" ")
            }
            spaced.append(c)
        }

        let folded = spaced
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .lowercased()

        let rawParts = folded.components(separatedBy: CharacterSet.alphanumerics.inverted)
        var out: [String] = []
        var seen: Set<String> = []
        for part in rawParts {
            guard part.count >= 2 else { continue }
            if part.allSatisfy({ $0.isNumber }) { continue }
            if stopWords.contains(part) { continue }
            if !seen.contains(part) {
                seen.insert(part)
                out.append(part)
            }
        }
        return out
    }

    private func inspectDirectory(url: URL, nameTokens: [String]) -> [String] {
        var signals: [String] = []
        guard let children = try? FileManager.default.contentsOfDirectory(atPath: url.path) else {
            return signals
        }
        let childSet = Set(children)
        for (marker, signal) in devMarkerFiles {
            if childSet.contains(marker) {
                signals.append(signal)
            }
        }
        for child in children {
            if child.hasSuffix(".xcodeproj") || child.hasSuffix(".xcworkspace") {
                signals.append("xcode_project")
            }
            if child.hasSuffix(".swift") || child.hasSuffix(".py") || child.hasSuffix(".tsx") || child.hasSuffix(".ts") {
                signals.append("source_code_dir")
            }
            if child.hasSuffix(".cer") || child.hasSuffix(".p12") || child.hasSuffix(".pem") {
                signals.append("cert_dir")
            }
        }
        // Check 1 level deeper for nested git/package.json (common when unzipping GitHub repos)
        if signals.isEmpty && children.count <= 4 {
            for child in children where !child.hasPrefix(".") {
                let subURL = url.appendingPathComponent(child)
                var subIsDir: ObjCBool = false
                if FileManager.default.fileExists(atPath: subURL.path, isDirectory: &subIsDir), subIsDir.boolValue,
                   let subChildren = try? FileManager.default.contentsOfDirectory(atPath: subURL.path) {
                    let subSet = Set(subChildren)
                    for (marker, signal) in devMarkerFiles where subSet.contains(marker) {
                        signals.append(signal)
                    }
                }
            }
        }
        return signals
    }

    func deepClue(_ url: URL, features: FileFeatures) -> DeepDocumentClue? {
        guard !features.tooLargeToRead else { return nil }
        var text = "", pages = 0
        if features.fileExtension == "pdf" {
            guard let pdf = PDFDocument(url: url), !pdf.isLocked, pdf.pageCount > 0 else { return nil }
            pages = pdf.pageCount
            let sample = Set(Array(0..<min(7, pages)) + [pages / 2, pages - 1])
            for index in sample.sorted() {
                text += "\n" + String((pdf.page(at: index)?.string ?? "").prefix(2200))
            }
        } else {
            text = extractFileContentTokens(url: url, ext: features.fileExtension, fileSize: features.fileSize, allowPDFOCR: false).2
        }
        guard text.contains(where: { $0.isLetter }) else { return nil }
        return DeepDocumentClue.analyze(text, pages: pages, ext: features.fileExtension)
    }

    private func extractFileContentTokens(url: URL, ext: String, fileSize: Int64, allowPDFOCR: Bool = true) -> ([String], [String], String) {
        var signals: [String] = []

        // 1. PDF: Native PDFKit text extraction + automatic Apple Vision OCR fallback for scanned/image PDFs!
        if ext == "pdf" && fileSize < 35_000_000 {
            var text = ""
            if let doc = PDFDocument(url: url) {
                let pagesToScan = min(doc.pageCount, 3)
                for i in 0..<pagesToScan {
                    if let pageText = doc.page(at: i)?.string {
                        text.append("\n")
                        text.append(contentsOf: pageText.prefix(2000))
                    }
                }
            }
            let cleanCount = text.filter { $0.isLetter }.count
            if cleanCount < 35 && allowPDFOCR {
                // Scanned/image-only PDF (e.g., diplomas, medical formulas, IDs, Saber Pro scans)
                let ocrText = runVisionOCRForPDF(url: url, maxPages: 2)
                if !ocrText.isEmpty {
                    text.append(" ")
                    text.append(ocrText)
                }
            }
            if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let toks = topFrequentTokens(text, limit: 24)
                return (toks, signals, text)
            }
        }

        if ext == "doc" && fileSize < 25_000_000 {
            let process = Process(), output = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/textutil")
            process.arguments = ["-convert", "txt", "-stdout", "-format", "doc", "-noload", "-nostore", "--", url.path]
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            if (try? process.run()) != nil {
                let bytes = output.fileHandleForReading.readData(ofLength: 65536)
                try? output.fileHandleForReading.close()
                if process.isRunning { process.terminate() }
                process.waitUntilExit()
                let text = String(String(decoding: bytes, as: UTF8.self).prefix(6000))
                return (topFrequentTokens(text, limit: 22), signals, text)
            }
        }

        // 2. Office documents (.docx, .pptx, .xlsx, .odt, .rtf) — 0 tokens, fast local XML/text read
        if ["docx", "pptx", "xlsx", "odt"].contains(ext) && fileSize < 25_000_000 {
            let officeText = extractOfficeXMLText(url: url, ext: ext)
            if !officeText.isEmpty {
                return (topFrequentTokens(officeText, limit: 22), signals, officeText)
            }
        }
        if ext == "rtf" && fileSize < 5_000_000 {
            if let attr = try? NSAttributedString(url: url, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil) {
                let str = String(attr.string.prefix(4000))
                if !str.isEmpty {
                    return (topFrequentTokens(str, limit: 20), signals, str)
                }
            }
        }

        // 3. Plain text / JSON / CSV / HTML / Code files
        let textExts: Set<String> = ["json", "txt", "md", "csv", "html", "htm", "xml", "yaml", "yml", "py", "swift", "js", "ts", "env", "sql", "tex"]
        if textExts.contains(ext) && fileSize < 5_000_000 {
            if let handle = try? FileHandle(forReadingFrom: url) {
                defer { try? handle.close() }
                let data = handle.readData(ofLength: 4096)
                if let str = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) {
                    if ext == "json" && (str.contains("\"nodes\"") && str.contains("\"connections\"")) {
                        signals.append("n8n_workflow")
                    }
                    if ext == "json" && (str.contains("client_secret") || str.contains("auth_uri")) {
                        signals.append("oauth_credentials")
                    }
                    return (topFrequentTokens(str, limit: 18), signals, str)
                }
            }
        }

        return ([], signals, "")
    }

    /// Multi-phrase Colombian/international Document Type recognizer (0 tokens, runs on full PDF/Office/OCR text + filename)
    func detectDocumentType(
        filename: String,
        ext: String,
        rawText: String,
        contentTokens: [String],
        visionLabels: [String]
    ) -> DocumentType? {
        let foldedName = filename.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current).lowercased()
        let foldedText = (foldedName + " " + rawText)
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .lowercased()
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)

        guard foldedText.count >= 6 else { return nil }
        let tokenSet = Set(contentTokens)
        let isSpreadsheet = ["xlsx", "xls", "csv", "numbers", "gsheet"].contains(ext)

        // 0. SPREADSHEET FAST-PATH (.xlsx/.xls/.csv/.numbers):
        // A spreadsheet is NEVER a cédula/pasaporte, comprobante Nequi, extracto bancario, or diploma —
        // it is an Academic Quiz/Exercise, a Financial Template/Model, or DIAN Exógena!
        if isSpreadsheet {
            let excelAcademicPhrases = Profile.excelAcademicPhrases
            if excelAcademicPhrases.contains(where: { foldedText.contains($0) }) || tokenSet.contains("quiz") || !tokenSet.isDisjoint(with: Profile.academicTokens) {
                return .academicWork
            }
            if foldedText.contains("informacion exogena") || foldedName.contains("exogena") || tokenSet.contains("exogena") {
                return .taxDIAN
            }
            let excelFinanceTemplatePhrases = [
                "balance general", "estado de resultados", "analisis vertical", "analisis horizontal",
                "presupuesto de ventas", "presupuesto cif", "presupuesto de materia prima", "presupuesto",
                "punto equilibrio", "punto de equilibrio", "situacion financiera", "situacion proyectada",
                "activo no corriente", "activo corriente", "gastos operacionales", "costo de produccion",
                "materia prima directa", "margen de comercializacion", "plantilla", "sistema contable",
                "ficha de creacion", "colsubsidio", "nomina", "flujo de caja", "indicadores"
            ]
            if excelFinanceTemplatePhrases.contains(where: { foldedText.contains($0) }) {
                return .financialTemplate
            }
            return nil
        }

        // 1. Documento de Identidad (Cédula, Pasaporte, Licencia, Libreta Militar, Tarjeta Profesional)
        let idStrongPhrases = [
            "cedula de ciudadania", "identificacion personal", "registraduria nacional",
            "pasaporte", "passport", "p<col", "licencia de conduccion", "libreta militar",
            "tarjeta profesional", "documento de identidad", "tarjeta de identidad"
        ]
        if idStrongPhrases.contains(where: { foldedText.contains($0) })
            || (foldedText.contains("republica de colombia") && (foldedText.contains("estatura") || foldedText.contains("fecha de expedicion") || foldedText.contains("g.s. rh") || foldedText.contains("gs rh") || foldedText.contains("apellidos")))
            || (foldedName.contains("cedula") || foldedName.contains("pasaporte")) {
            return .identityDocument
        }

        // 2. Cuenta de Cobro (distinct from Factura Electrónica!)
        let cuentaCobroPhrases = [
            "cuenta de cobro", "cuenta_de_cobro", "cuentadecobro",
            "no responsable de iva", "regimen simplificado", "favor consignar a la cuenta"
        ]
        if cuentaCobroPhrases.contains(where: { foldedText.contains($0) })
            || (foldedText.contains("debe a:") && foldedText.contains("por concepto de"))
            || (foldedText.contains("debe a") && foldedText.contains("prestacion de servicios") && foldedText.contains("la suma de")) {
            return .cuentaDeCobro
        }

        // 3. Factura Electrónica / Venta
        let invoicePhrases = [
            "factura electronica", "factura de venta", "representacion grafica de la factura",
            "resolucion de facturacion", "cufe:", "cufe ", "factura no.", "factura n°",
            "facturacion electronica"
        ]
        if invoicePhrases.contains(where: { foldedText.contains($0) })
            || (foldedText.contains("factura") && (foldedText.contains("subtotal") || foldedText.contains("total a pagar") || foldedText.contains("iva"))) {
            return .electronicInvoice
        }

        // 4. Comprobante de Pago / Transacción Bancaria (Nequi, PSE, Daviplata, Bancolombia, Davivienda, Wompi)
        let paymentPhrases = [
            "comprobante de pago", "comprobante de transaccion", "transaccion exitosa",
            "pago exitoso", "transferencia exitosa", "recibo de pago", "comprobante de transferencia",
            "numero de aprobacion", "codigo de aprobacion", "codigo unico de seguimiento",
            "referencia de pago", "soporte de pago", "pago realizado", "envio exitoso",
            "constancia de pago", "comprobante wompi", "wompi", "pago pse", "ach colombia"
        ]
        if paymentPhrases.contains(where: { foldedText.contains($0) })
            || ((foldedText.contains("nequi") || foldedText.contains("daviplata") || foldedText.contains("bancolombia") || foldedText.contains("davivienda") || foldedText.contains("pse"))
                && (foldedText.contains("valor") || foldedText.contains("cuanto") || foldedText.contains("referencia") || foldedText.contains("comprobante") || foldedText.contains("exitosa") || foldedText.contains("aprobada")))
            || (visionLabels.contains(where: { $0.contains("receipt") }) && (foldedText.contains("pago") || foldedText.contains("total"))) {
            return .paymentReceipt
        }

        // 5. Diploma, Certificado Académico/Laboral o Prueba Saber Pro / ICFES (check before DIAN so "estudiante" never hits "dian"!)
        let diplomaEarlyPhrases = [
            "saber pro", "icfes", "puntaje global", "modulos genericos", "acta de grado", "titulo profesional", "confiere el titulo"
        ]
        if diplomaEarlyPhrases.contains(where: { foldedText.contains($0) }) {
            return .diplomaCertificate
        }

        // 6. Documento Tributario DIAN / RUT / Retenciones / Exógena (whole-word 'dian' only — never match 'estudiante'!)
        let dianPhrases = [
            "espacio reservado para la dian", "registro unico tributario", "direccion de impuestos y aduanas",
            "declaracion de renta", "retencion en la fuente", "informacion exogena",
            "certificado de ingresos y retenciones", "formulario 210", "formulario 350",
            "formulario 110", "muisca"
        ]
        if dianPhrases.contains(where: { foldedText.contains($0) })
            || tokenSet.contains("dian") || tokenSet.contains("rut")
            || foldedName.contains("rut_") || foldedName.contains("_rut") || foldedName == "rut.pdf" {
            return .taxDIAN
        }

        // 6. Extracto Bancario / Certificación Bancaria
        let bankPhrases = [
            "certificacion bancaria", "certificado bancario", "extracto bancario",
            "extracto de cuenta", "saldo anterior", "movimientos del periodo",
            "cuenta de ahorros", "cuenta corriente"
        ]
        if bankPhrases.contains(where: { foldedText.contains($0) })
            && (foldedText.contains("banco") || foldedText.contains("davivienda") || foldedText.contains("bancolombia") || foldedText.contains("agrario") || foldedText.contains("bogota") || foldedText.contains("nequi") || foldedText.contains("saldo") || foldedText.contains("certifica")) {
            return .bankStatement
        }

        // 7. Fórmula Médica / Historia Clínica
        let medicalPhrases = [
            "formula medica", "historia clinica", "gastroenterologia", "medical ips",
            "orden medica", "incapacidad medica", "examenes de laboratorio", "resumen de atencion"
        ]
        if medicalPhrases.contains(where: { foldedText.contains($0) })
            || (foldedText.contains("paciente:") && (foldedText.contains("tableta") || foldedText.contains("diagnostico") || foldedText.contains("medicamento") || foldedText.contains("ips") || foldedText.contains("eps"))) {
            return .medicalRecord
        }

        // 8. Diploma, Certificado Académico/Laboral o Prueba Saber Pro / ICFES
        let diplomaPhrases = [
            "saber pro", "icfes", "acta de grado", "titulo profesional", "confiere el titulo",
            "certificado laboral", "certificacion laboral", "certificado de estudios",
            "constancia de estudios", "puntaje global", "modulos genericos"
        ]
        if foldedText.range(of: #"\bdiplomas?\b"#, options: .regularExpression) != nil
            || diplomaPhrases.contains(where: { foldedText.contains($0) })
            || (foldedText.contains("certifica que") && (foldedText.contains("laboro") || foldedText.contains("cargo") || foldedText.contains("curso") || foldedText.contains("aprobo"))) {
            return .diplomaCertificate
        }

        // 9. Hoja de Vida / Currículum Vitae
        let cvPhrases = [
            "hoja de vida", "hoja_de_vida", "curriculum vitae", "perfil profesional",
            "experiencia laboral", "formacion academica", "referencias personales"
        ]
        if cvPhrases.contains(where: { foldedText.contains($0) })
            || (foldedText.contains("numero de cedula") && foldedText.contains("profesion")) {
            return .resumeCV
        }

        // 10. Póliza, Seguro, SOAT o SIMIT
        let policyPhrases = [
            "poliza de seguro", "condicionado general", "soat", "simit",
            "comparendo", "aseguradora", "tomador de la poliza", "certificado de poliza"
        ]
        if policyPhrases.contains(where: { foldedText.contains($0) })
            || foldedName.contains("poliza") || foldedName.contains("policy") {
            return .insurancePolicy
        }

        // 11. Contrato, Acta o Documento Legal
        let legalPhrases = [
            "entre los suscritos", "contrato de prestacion", "contrato laboral",
            "contrato de trabajo", "contrato de arrendamiento", "contrato de cesion",
            "acta de asamblea", "paz y salvo", "acuerdo de confidencialidad",
            "clausula primera", "poder especial", "camara de comercio",
            "certificado de existencia y representacion", "notaria"
        ]
        if legalPhrases.contains(where: { foldedText.contains($0) }) {
            return .contractLegal
        }

        // 12. Trabajo / Quiz / Taller Académico (universidades, quizzes de finanzas/proyectos en Excel)
        let academicPhrases = Profile.academicPhrases
        if academicPhrases.contains(where: { foldedText.contains($0) }) || tokenSet.contains("quiz") || !tokenSet.isDisjoint(with: Profile.academicTokens) {
            return .academicWork
        }

        // 13. Plantilla o Modelo Financiero (Excel / hojas de presupuesto, balance, análisis vertical/horizontal, costos)
        let financialTemplatePhrases = [
            "balance general", "estado de resultados", "analisis vertical", "analisis horizontal",
            "presupuesto de ventas", "presupuesto cif", "presupuesto de materia prima",
            "punto equilibrio", "punto de equilibrio", "situacion financiera", "situacion proyectada",
            "activo no corriente", "activo corriente", "gastos operacionales", "costo de produccion",
            "materia prima directa", "margen de comercializacion", "plantilla financiera", "sistema contable"
        ]
        if financialTemplatePhrases.contains(where: { foldedText.contains($0) }) && (foldedText.contains("plantilla") || foldedText.contains("ejemplo") || foldedText.contains("presupuesto")) {
            return .financialTemplate
        }

        return nil
    }

    /// Thread-safe CoreGraphics PDF page renderer (safe on background threads, no AppKit lock)
    static func renderPDFPageCGImage(url: URL, pageIndex: Int = 1, maxDimension: CGFloat = 1200) -> CGImage? {
        guard let doc = CGPDFDocument(url as CFURL),
              let page = doc.page(at: pageIndex) else { return nil }
        let mediaBox = page.getBoxRect(.mediaBox)
        guard mediaBox.width > 10 && mediaBox.height > 10 else { return nil }
        let scale = min(maxDimension / mediaBox.width, maxDimension / mediaBox.height, 2.0)
        let w = max(1, Int(mediaBox.width * scale))
        let h = max(1, Int(mediaBox.height * scale))
        guard let ctx = CGContext(
            data: nil,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.scaleBy(x: scale, y: scale)
        ctx.translateBy(x: -mediaBox.origin.x, y: -mediaBox.origin.y)
        ctx.drawPDFPage(page)
        return ctx.makeImage()
    }

    /// Renders page 1 of a PDF to a lightweight JPEG for Vision-Language AI models (Ollama VL / Gemini)
    static func renderPDFFirstPageJPEG(url: URL, maxDimension: CGFloat = 768) -> Data? {
        guard let cg = renderPDFPageCGImage(url: url, pageIndex: 1, maxDimension: maxDimension) else { return nil }
        let rep = NSBitmapImageRep(cgImage: cg)
        return rep.representation(using: .jpeg, properties: [.compressionFactor: 0.72])
    }

    /// On-device Apple Vision OCR for scanned / image-only PDFs (0 tokens, Spanish + English)
    private func runVisionOCRForPDF(url: URL, maxPages: Int = 2) -> String {
        guard let doc = CGPDFDocument(url as CFURL) else { return "" }
        let pageTotal = min(doc.numberOfPages, maxPages)
        guard pageTotal > 0 else { return "" }
        var combined: [String] = []
        for idx in 1...pageTotal {
            guard let cg = Self.renderPDFPageCGImage(url: url, pageIndex: idx, maxDimension: 1200) else { continue }
            let req = VNRecognizeTextRequest()
            req.recognitionLevel = .fast
            req.recognitionLanguages = ["es-ES", "en-US"]
            req.usesLanguageCorrection = false
            let handler = VNImageRequestHandler(cgImage: cg, options: [:])
            do {
                try handler.perform([req])
                let pageOCR = (req.results ?? [])
                    .compactMap { $0.topCandidates(1).first?.string }
                    .joined(separator: " ")
                if !pageOCR.isEmpty {
                    combined.append(pageOCR)
                }
                // If page 1 already gave plenty of text, skip page 2 to stay blazing fast
                if pageOCR.count >= 250 { break }
            } catch {
                continue
            }
        }
        return combined.joined(separator: " ")
    }

    /// Extracts plain text from OpenXML/ODF Office files (.docx, .pptx, .xlsx, .odt) using macOS /usr/bin/unzip
    private func extractOfficeXMLText(url: URL, ext: String) -> String {
        var extraSheetNames = ""
        if ext == "xlsx" {
            // Read Excel worksheet tab names first (e.g. "QUIZ", "BALANCE GENERAL", "ANALISIS VERTICAL")!
            let wbProc = Process()
            wbProc.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
            wbProc.arguments = ["-p", url.path, "xl/workbook.xml"]
            let wbPipe = Pipe()
            wbProc.standardOutput = wbPipe
            wbProc.standardError = FileHandle.nullDevice
            if (try? wbProc.run()) != nil {
                let wbData = wbPipe.fileHandleForReading.readData(ofLength: 16_384)
                try? wbPipe.fileHandleForReading.close()
                if wbProc.isRunning { wbProc.terminate() }
                wbProc.waitUntilExit()
                if let wbXML = String(data: wbData, encoding: .utf8),
                   let regex = try? NSRegularExpression(pattern: #"name="([^"]+)""#) {
                    let ns = wbXML as NSString
                    let matches = regex.matches(in: wbXML, range: NSRange(location: 0, length: ns.length))
                    let sheets = matches.prefix(8).map { ns.substring(with: $0.range(at: 1)) }
                    if !sheets.isEmpty {
                        extraSheetNames = sheets.joined(separator: "\n") + "\n"
                    }
                }
            }
        }

        let internalTargets: [String]
        switch ext {
        case "docx": internalTargets = ["word/document.xml"]
        case "pptx": internalTargets = ["ppt/slides/slide1.xml", "ppt/slides/slide2.xml", "ppt/slides/slide3.xml"]
        case "xlsx": internalTargets = ["xl/sharedStrings.xml"]
        case "odt": internalTargets = ["content.xml"]
        default: return ""
        }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        proc.arguments = ["-p", url.path] + internalTargets
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            let data = pipe.fileHandleForReading.readData(ofLength: 65_536)
            try? pipe.fileHandleForReading.close()
            if proc.isRunning {
                proc.terminate()
            }
            proc.waitUntilExit()
            guard !data.isEmpty, let xml = String(data: data, encoding: .utf8) else { return extraSheetNames.trimmingCharacters(in: .whitespacesAndNewlines) }
            // Strip XML tags quickly
            let stripped = xml
                .replacingOccurrences(of: #"</(?:w:p|a:p|si|text:p)>"#, with: "\n", options: .regularExpression)
                .replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: "&amp;", with: "&")
            return String((extraSheetNames + stripped).prefix(6000))
        } catch {
            return extraSheetNames.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    /// Lightweight EXIF check for camera capture & GPS coordinates (0 tokens, reads header only)
    private func extractImageEXIFHints(url: URL) -> (hasGPS: Bool, hasCamera: Bool) {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] else {
            return (false, false)
        }
        let gpsDict = props[kCGImagePropertyGPSDictionary] as? [CFString: Any]
        let hasGPS = (gpsDict?[kCGImagePropertyGPSLatitude] != nil)
        let tiffDict = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        let hasCamera = (tiffDict?[kCGImagePropertyTIFFMake] != nil) || (tiffDict?[kCGImagePropertyTIFFModel] != nil)
        return (hasGPS, hasCamera)
    }

    /// Classifies the visual context of a photo from Apple Vision scenes, faces, OCR density & EXIF
    private func classifyPhotoScene(
        filename: String,
        faceCount: Int,
        labels: [String],
        ocrText: String,
        hasGPS: Bool,
        hasCameraEXIF: Bool
    ) -> PhotoSceneContext? {
        let lowerName = filename.lowercased()
        let joinedLabels = labels.joined(separator: " ")

        if lowerName.contains("captura") || lowerName.contains("screenshot") || lowerName.contains("screen shot") || joinedLabels.contains("screenshot") {
            return .screenshotUI
        }
        // High text density or receipt/document vision label -> photographed document/receipt
        let ocrWordCount = ocrText.split(whereSeparator: { $0.isWhitespace }).count
        if (joinedLabels.contains("receipt") || joinedLabels.contains("document") || joinedLabels.contains("text")) && ocrWordCount >= 14 && faceCount == 0 {
            return .documentReceipt
        }
        if faceCount >= 2 {
            return .groupEvent
        }
        if joinedLabels.contains("food") || joinedLabels.contains("dish") || joinedLabels.contains("meal") || joinedLabels.contains("coffee") || joinedLabels.contains("drink") || joinedLabels.contains("dessert") || joinedLabels.contains("restaurant") || joinedLabels.contains("beverage") {
            return .foodDining
        }
        if joinedLabels.contains("animal") || joinedLabels.contains("dog") || joinedLabels.contains("cat") || joinedLabels.contains("pet") || joinedLabels.contains("canine") || joinedLabels.contains("feline") || joinedLabels.contains("bird") || joinedLabels.contains("horse") {
            return .petAnimal
        }
        if faceCount == 1 {
            return .peoplePortrait
        }
        if joinedLabels.contains("landscape") || joinedLabels.contains("mountain") || joinedLabels.contains("beach") || joinedLabels.contains("ocean") || joinedLabels.contains("sea") || joinedLabels.contains("sky") || joinedLabels.contains("sunset") || joinedLabels.contains("nature") || joinedLabels.contains("forest") || joinedLabels.contains("architecture") || joinedLabels.contains("cityscape") || joinedLabels.contains("landmark") || joinedLabels.contains("outdoor") || (hasGPS && hasCameraEXIF) {
            return .travelLandscape
        }
        if joinedLabels.contains("logo") || joinedLabels.contains("illustration") || joinedLabels.contains("diagram") || joinedLabels.contains("chart") || joinedLabels.contains("graphic") {
            return .productDesign
        }
        if hasCameraEXIF {
            return .travelLandscape
        }
        return nil
    }

    /// On-device Apple Vision Neural Engine analysis (0 tokens): faces + scene tags + OCR text
    private func analyzeImageWithVision(url: URL) -> (faceCount: Int, labels: [String], ocrTokens: [String], rawOCRText: String) {
        guard let cgImage = FaceRecognitionService.loadOrientedCGImage(url: url, maxPixelSize: 1200) else {
            return (0, [], [], "")
        }

        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        let faceRequest = VNDetectFaceRectanglesRequest()
        let classifyRequest = VNClassifyImageRequest()
        let ocrRequest = VNRecognizeTextRequest()
        ocrRequest.recognitionLevel = .fast
        ocrRequest.recognitionLanguages = ["es-ES", "en-US"]
        ocrRequest.usesLanguageCorrection = false

        do {
            try handler.perform([faceRequest, classifyRequest, ocrRequest])
        } catch {
            return (0, [], [], "")
        }

        let faces = faceRequest.results?.count ?? 0

        let labels: [String] = (classifyRequest.results ?? [])
            .filter { $0.confidence >= 0.28 }
            .prefix(8)
            .map { $0.identifier.lowercased() }

        let ocrText = (ocrRequest.results ?? [])
            .compactMap { $0.topCandidates(1).first?.string }
            .joined(separator: " ")
        let ocrTokens = topFrequentTokens(ocrText, limit: 14)

        return (faces, labels, ocrTokens, ocrText)
    }

    private func topFrequentTokens(_ text: String, limit: Int) -> [String] {
        let folded = text
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .lowercased()
        let rawParts = folded.components(separatedBy: CharacterSet.alphanumerics.inverted)
        var counts: [String: Int] = [:]
        for part in rawParts {
            guard part.count >= 3 && part.count <= 28 else { continue }
            if part.allSatisfy({ $0.isNumber }) { continue }
            if stopWords.contains(part) { continue }
            counts[part, default: 0] += 1
        }
        return counts
            .sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
            .prefix(limit)
            .map { $0.key }
    }

    func extractWhereFromDomain(url: URL) -> String? {
        let attrName = "com.apple.metadata:kMDItemWhereFroms"
        let length = getxattr(url.path, attrName, nil, 0, 0, 0)
        guard length > 0 else { return nil }
        var data = Data(count: length)
        let readLen = data.withUnsafeMutableBytes { ptr in
            getxattr(url.path, attrName, ptr.baseAddress, length, 0, 0)
        }
        guard readLen > 0 else { return nil }
        guard let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let urls = plist as? [String] else {
            return nil
        }
        for raw in urls {
            if let parsed = URL(string: raw), var host = parsed.host?.lowercased() {
                if host.hasPrefix("www.") {
                    host = String(host.dropFirst(4))
                }
                if !host.isEmpty {
                    return host
                }
            }
        }
        return nil
    }

    private func classifyUTIGroup(ext: String, isDirectory: Bool) -> String {
        if isDirectory { return "folder" }
        guard !ext.isEmpty else { return "other" }
        if ["png", "jpg", "jpeg", "heic", "webp", "avif", "gif", "svg", "tiff", "bmp"].contains(ext) {
            return "image"
        }
        if ["mp4", "mov", "mkv", "avi", "webm"].contains(ext) {
            return "video"
        }
        if ["mp3", "wav", "m4a", "aac", "flac", "ogg", "opus", "amr", "caf"].contains(ext) {
            return "audio"
        }
        if ["pdf", "docx", "doc", "pages", "rtf", "txt", "md"].contains(ext) {
            return "document"
        }
        if ["xlsx", "xls", "csv", "numbers"].contains(ext) {
            return "spreadsheet"
        }
        if ["epub", "mobi", "azw3"].contains(ext) {
            return "ebook"
        }
        if ["dmg", "pkg", "iso"].contains(ext) {
            return "installer"
        }
        if ["zip", "tar", "gz", "7z", "rar"].contains(ext) {
            return "archive"
        }
        if ["json", "py", "swift", "js", "ts", "tsx", "jsx", "html", "css", "yml", "yaml", "sh", "sql", "pkpass", "cer", "pem"].contains(ext) {
            return "code"
        }
        if let utType = UTType(filenameExtension: ext) {
            if utType.conforms(to: .image) { return "image" }
            if utType.conforms(to: .movie) { return "video" }
            if utType.conforms(to: .audio) { return "audio" }
            if utType.conforms(to: .sourceCode) { return "code" }
            if utType.conforms(to: .archive) { return "archive" }
        }
        return "other"
    }

    static func itemSize(url: URL, isDirectory: Bool) -> Int64 {
        let fm = FileManager.default
        if !isDirectory {
            let attrs = try? fm.attributesOfItem(atPath: url.path)
            return (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        }
        // Fast shallow-bounded size estimate for directories so scanning 230 items stays instant
        guard let enumerator = fm.enumerator(
            at: url,
            includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }
        var total: Int64 = 0
        var count = 0
        for case let fileURL as URL in enumerator {
            count += 1
            if count > 400 { break }
            if let vals = try? fileURL.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
               vals.isRegularFile == true,
               let size = vals.fileSize {
                total += Int64(size)
            }
        }
        return total
    }

    static func humanReadableSize(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }
}
