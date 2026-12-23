import Foundation

enum RenameStyle: String, Codable, CaseIterable {
    case dateUnderscore = "Fecha + Descripción (2026-10-02_Nombre.ext)"
    case cleanUnderscore = "Solo Descripción (Nombre_Limpio.ext)"
    case dateSpaces = "Fecha + Espacios (2026-10-02 - Nombre.ext)"

    var localizedName: String {
        switch self {
        case .dateUnderscore: return L10n.t("Date + Description (2026-10-02_Name.ext)", "Fecha + Descripción (2026-10-02_Nombre.ext)")
        case .cleanUnderscore: return L10n.t("Description Only (Clean_Name.ext)", "Solo Descripción (Nombre_Limpio.ext)")
        case .dateSpaces: return L10n.t("Date + Spaces (2026-10-02 - Name.ext)", "Fecha + Espacios (2026-10-02 - Nombre.ext)")
        }
    }
}

final class SmartRenamer {
    static let shared = SmartRenamer()

    /// Extensions that must NEVER be auto-renamed because code, scripts, credentials, or installers rely on exact names
    private let protectedExtensions: Set<String> = [
        "json", "pkpass", "cer", "pem", "p12", "key", "env", "plist",
        "py", "swift", "ts", "tsx", "js", "jsx", "html", "htm", "css", "scss",
        "yml", "yaml", "toml", "sh", "zsh", "bash", "sql", "xml",
        "dmg", "pkg", "iso", "app", "xcodeproj", "xcworkspace", "lock", "md"
    ]

    private let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()

    /// Returns true if the file type is safe to auto-rename (never directories, never code/dev artifacts)
    func isSafeToAutoRename(features: FileFeatures) -> Bool {
        if features.isDirectory { return false }
        if !features.devSignals.isEmpty { return false }
        let ext = features.fileExtension.lowercased()
        if protectedExtensions.contains(ext) { return false }
        let lower = features.filename.lowercased()
        if lower.hasPrefix("client_secret_") || lower.hasPrefix("package") || lower.hasPrefix("tsconfig") {
            return false
        }
        return true
    }

    /// Detects cryptic, numeric, hash, camera, or messy screenshot filenames
    func isMessyOrGenericFilename(_ filename: String) -> Bool {
        let base = (filename as NSString).deletingPathExtension
        let trimmed = base.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        let lower = trimmed.lowercased()

        // 1. Mostly digits, punctuation, or hex hashes (e.g., 141144482804, 6302c43a56fb2146, 17379631-2026-08-30-03_30)
        let alnum = trimmed.filter { $0.isLetter || $0.isNumber }
        if !alnum.isEmpty {
            let digitsCount = alnum.filter { $0.isNumber }.count
            if Double(digitsCount) / Double(alnum.count) >= 0.60 {
                return true
            }
            let hexSet = CharacterSet(charactersIn: "0123456789abcdefABCDEF")
            if alnum.count >= 10 && alnum.unicodeScalars.allSatisfy({ hexSet.contains($0) }) {
                return true
            }
        }

        // 2. Known generic camera / screenshot / chat prefixes
        let genericPrefixes = [
            "img_", "img-", "photo-", "photo_", "captura", "screenshot", "screenrecording",
            "screen recording", "screen shot", "imagen_", "images", "image_", "whatsapp",
            "dsc_", "dsc0", "pxl_", "vid_", "video_", "text-", "tiktok", "document",
            "scan", "untitled", "sin titulo", "sin título", "d:\\", "c:\\"
        ]
        for pref in genericPrefixes {
            if lower.hasPrefix(pref) { return true }
        }

        // 3. Duplicate suffixes or messy noise
        if lower.contains("(1)") || lower.contains("(2)") || lower.contains("removebg-preview") || lower.contains("scaled") || trimmed.count > 56 {
            return true
        }

        return false
    }

    /// Generates an instant 0-token clean suggested filename based on local metadata, PDF/OCR text, and Apple Vision
    func suggestLocalFilename(
        url: URL,
        features: FileFeatures,
        category: String,
        subtopic: String?,
        settings: AppSettings
    ) -> String? {
        guard settings.smartRenameEnabled else { return nil }
        guard features.hasEvidence, isSafeToAutoRename(features: features) else { return nil }
        if settings.renameOnlyMessyNames && !isMessyOrGenericFilename(features.filename) {
            return nil
        }

        let dateStr = extractFileDateString(url: url, filename: features.filename)
        if features.isDocument && (features.tokens.isEmpty || isMessyOrGenericFilename(features.filename)) {
            guard let heading = features.documentHeading, !heading.isEmpty else { return nil }
            let title = heading.folding(options: [.diacriticInsensitive], locale: .current)
                .components(separatedBy: CharacterSet.alphanumerics.inverted)
                .filter { !$0.isEmpty }
                .map { word in
                    word == word.uppercased() && (["SIMPLE","DIAN","DOFA","CBOT","TFM","PNL"] + Profile.acronyms).contains(word) ? word : word.capitalized
                }
            guard title.count >= 2 else { return nil }
            let separator = settings.renameStyle == .dateSpaces ? " " : "_"
            let prefix = settings.renameStyle == .cleanUnderscore ? "" : dateStr + (settings.renameStyle == .dateSpaces ? " - " : "_")
            let candidate = prefix + title.joined(separator: separator) + "." + url.pathExtension
            guard features.nameScore(candidate) != nil, candidate != features.filename else { return nil }
            return candidate
        }
        let description = buildLocalDescription(features: features, category: category, subtopic: subtopic)
        guard !description.isEmpty else { return nil }

        let candidate = formatFilename(
            dateString: dateStr,
            description: description,
            fileExtension: features.fileExtension,
            style: settings.renameStyle
        )
        if features.isDocument && features.nameScore(candidate) == nil { return nil }
        return candidate == features.filename ? nil : candidate
    }

    /// Formats a clean filename using an AI/Ollama-suggested short description while guaranteeing accurate date + extension
    func formatFromAISuggestion(
        rawDescription: String,
        url: URL,
        features: FileFeatures,
        style: RenameStyle
    ) -> String? {
        // Strip extension if AI accidentally included one
        var clean = rawDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        if !features.fileExtension.isEmpty && clean.lowercased().hasSuffix(".\(features.fileExtension.lowercased())") {
            clean = String(clean.dropLast(features.fileExtension.count + 1))
        }
        // Strip leading YYYY-MM-DD if AI included a date (we prepend the true file date cleanly)
        if let range = clean.range(of: #"^\d{4}[-_]\d{2}[-_]\d{2}[\s_-]*"#, options: .regularExpression) {
            clean.removeSubrange(range)
        }

        let words = sanitizeDescriptionWords(clean, maxWords: 5)
        guard !words.isEmpty else { return nil }

        let dateStr = extractFileDateString(url: url, filename: features.filename)
        return formatFilename(
            dateString: dateStr,
            description: words.joined(separator: " "),
            fileExtension: features.fileExtension,
            style: style
        )
    }

    func formatFilename(
        dateString: String,
        description: String,
        fileExtension: String,
        style: RenameStyle
    ) -> String {
        let words = sanitizeDescriptionWords(description, maxWords: 9)
        let safeWords = words.isEmpty ? ["Archivo"] : words
        let extPart = fileExtension.isEmpty ? "" : ".\(fileExtension.lowercased())"

        let base: String
        switch style {
        case .dateUnderscore:
            base = "\(dateString)_\(safeWords.joined(separator: "_"))"
        case .cleanUnderscore:
            base = safeWords.joined(separator: "_")
        case .dateSpaces:
            base = "\(dateString) - \(safeWords.joined(separator: " "))"
        }

        let clipped = String(base.prefix(64)).trimmingCharacters(in: CharacterSet(charactersIn: " _-"))
        return "\(clipped)\(extPart)"
    }

    func sanitizeCustomFilename(_ raw: String, originalExtension: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let invalid = CharacterSet(charactersIn: "/:\\?%*|\"<>")
        var cleaned = trimmed.components(separatedBy: invalid).joined(separator: "_")
        if !originalExtension.isEmpty {
            let currentExt = (cleaned as NSString).pathExtension.lowercased()
            if currentExt.isEmpty {
                cleaned += ".\(originalExtension.lowercased())"
            }
        }
        return cleaned
    }

    private func buildLocalDescription(features: FileFeatures, category: String, subtopic: String?) -> String {
        // 1. If original filename already has useful non-generic words, clean them up!
        let genericNoise: Set<String> = [
            "img", "photo", "captura", "pantalla", "screenshot", "screenrecording", "imagen",
            "images", "image", "scaled", "removebg", "preview", "whatsapp", "copy", "copia",
            "file", "archivo", "download", "descarga", "document", "text", "area", "trabajo", "mail"
        ]
        let usefulNameTokens = features.tokens.filter { tok in
            tok.count >= 3 && !genericNoise.contains(tok) && !tok.allSatisfy({ $0.isNumber })
        }

        var chosen: [String] = []
        if usefulNameTokens.count >= 2 && !isMessyHexOrRandom(usefulNameTokens.first ?? "") {
            chosen = Array(usefulNameTokens.prefix(4))
        } else {
            // 2. Build description from DocumentType + PDF / Office / Apple Vision OCR extracted text tokens
            let contentSet = Set(features.contentTokens)
            if let dt = features.documentType {
                switch dt {
                case .identityDocument:
                    if contentSet.contains("pasaporte") { chosen = ["Pasaporte", "Identidad"] }
                    else if contentSet.contains("licencia") { chosen = ["Licencia", "Conduccion"] }
                    else { chosen = ["Cedula", "Ciudadania"] }
                case .paymentReceipt:
                    chosen = ["Comprobante", "Pago"]
                    for bank in ["nequi", "daviplata", "wompi", "bancolombia", "davivienda", "pse", "agrario"] where contentSet.contains(bank) {
                        chosen.append(bank.capitalized)
                        break
                    }
                case .cuentaDeCobro:
                    chosen = ["Cuenta", "de", "Cobro"]
                    let extra = features.contentTokens.filter { !["cuenta", "cobro", "concepto", "debe", "valor", "pesos", "favor"].contains($0) && $0.count >= 4 }
                    chosen.append(contentsOf: extra.prefix(2))
                case .electronicInvoice:
                    chosen = ["Factura", "Electronica"]
                    let extra = features.contentTokens.filter { !["factura", "electronica", "venta", "total", "subtotal", "cufe", "dian"].contains($0) && $0.count >= 4 }
                    chosen.append(contentsOf: extra.prefix(2))
                case .taxDIAN:
                    if contentSet.contains("rut") || contentSet.contains("tributario") { chosen = ["RUT", "DIAN"] }
                    else if contentSet.contains("exogena") { chosen = ["Exogena", "DIAN"] }
                    else if contentSet.contains("retencion") { chosen = ["Retencion", "DIAN"] }
                    else { chosen = ["Declaracion", "DIAN"] }
                case .bankStatement:
                    if contentSet.contains("certificacion") || contentSet.contains("certifica") { chosen = ["Certificado", "Bancario"] }
                    else { chosen = ["Extracto", "Bancario"] }
                    for bank in ["davivienda", "bancolombia", "agrario", "nequi", "bogota"] where contentSet.contains(bank) {
                        chosen.append(bank.capitalized)
                        break
                    }
                case .contractLegal:
                    if contentSet.contains("acta") { chosen = ["Acta", "Legal"] }
                    else if contentSet.contains("camara") { chosen = ["Camara", "Comercio"] }
                    else { chosen = ["Contrato", "Legal"] }
                case .insurancePolicy:
                    if contentSet.contains("soat") { chosen = ["Poliza", "SOAT"] }
                    else if contentSet.contains("simit") { chosen = ["Tramite", "SIMIT"] }
                    else { chosen = ["Poliza", "Seguro"] }
                case .resumeCV:
                    chosen = ["Hoja", "de", "Vida"]
                case .medicalRecord:
                    chosen = ["Formula", "Medica"]
                    if contentSet.contains("gastroenterologia") { chosen.append("Gastroenterologia") }
                    for person in Profile.namingPeople where contentSet.contains(person.lowercased()) { chosen.append(person) }
                case .diplomaCertificate:
                    if contentSet.contains("icfes") || (contentSet.contains("puntaje") && (contentSet.contains("examen") || contentSet.contains("modulos") || contentSet.contains("genericos"))) {
                        chosen = ["Resultados", "Prueba", "Saber", "Pro"]
                    } else if contentSet.contains("laboral") {
                        chosen = ["Certificado", "Laboral"]
                    } else {
                        chosen = ["Diploma", "Certificado"]
                    }
                case .academicWork:
                    if contentSet.contains("quiz") {
                        chosen = ["Quiz"]
                        if contentSet.contains("proyectos") || contentSet.contains("wacc") || contentSet.contains("vpn") {
                            chosen.append(contentsOf: ["Evaluacion", "Proyectos"])
                        } else if contentSet.contains("presupuesto") || contentSet.contains("tributacion") {
                            chosen.append(contentsOf: ["Presupuesto", "Tributacion"])
                        } else if contentSet.contains("produccion") || contentSet.contains("materia") || contentSet.contains("costos") || contentSet.contains("costo") {
                            chosen.append(contentsOf: ["Costos", "Produccion"])
                        } else {
                            let extra = features.contentTokens.filter { !(["quiz", "hoja", "codigo"] + Profile.ownerNameTokens).contains($0) && $0.count >= 4 }
                            chosen.append(contentsOf: extra.prefix(3))
                        }
                    }
                case .financialTemplate:
                    chosen = ["Plantilla"]
                    if contentSet.contains("vertical") || contentSet.contains("horizontal") || contentSet.contains("indicadores") {
                        chosen.append(contentsOf: ["Analisis", "Financiero"])
                    } else if contentSet.contains("balance") {
                        chosen.append(contentsOf: ["Balance", "General"])
                    } else if contentSet.contains("presupuesto") || contentSet.contains("ventas") {
                        chosen.append(contentsOf: ["Presupuesto", "Financiero"])
                    } else if contentSet.contains("produccion") || contentSet.contains("materia") || contentSet.contains("costos") {
                        chosen.append(contentsOf: ["Costos", "Produccion"])
                    } else {
                        chosen.append(contentsOf: ["Finanzas", "Excel"])
                    }
                }
            }
            if chosen.isEmpty && (contentSet.contains("icfes") || (contentSet.contains("puntaje") && (contentSet.contains("examen") || contentSet.contains("modulos") || contentSet.contains("genericos")))) {
                chosen = ["Resultados", "Prueba", "Saber", "Pro"]
            } else if chosen.isEmpty && (contentSet.contains("paciente") || contentSet.contains("gastroenterologia") || contentSet.contains("medicamento") || contentSet.contains("tableta")) {
                chosen = ["Formula", "Medica"]
                if contentSet.contains("gastroenterologia") { chosen.append("Gastroenterologia") }
                for person in Profile.namingPeople where contentSet.contains(person.lowercased()) { chosen.append(person) }
            } else if chosen.isEmpty, let school = Profile.schoolNameWords(contentSet: contentSet, features: features) {
                chosen = school
            } else if chosen.isEmpty && (contentSet.contains("diploma") || contentSet.contains("grado")) {
                chosen = ["Diploma", "Academico"]
            } else if chosen.isEmpty && (contentSet.contains("mercadotecnia") || contentSet.contains("especializacion")) {
                chosen = ["Especializacion", "Mercadotecnia"]
                let extra = features.contentTokens.filter { !["especializacion", "mercadotecnia"].contains($0) && $0.count >= 4 }
                chosen.append(contentsOf: extra.prefix(2))
            } else if chosen.isEmpty {
                let usefulContent = features.contentTokens.filter { tok in
                    tok.count >= 4 && !genericNoise.contains(tok) && !isMessyHexOrRandom(tok)
                }
                if usefulContent.count >= 2 {
                    chosen = Array(usefulContent.prefix(4))
                }
            }
            if chosen.isEmpty {
                if features.utiGroup == "image" {
                    // 3. Recognized People + Apple Vision visual context for photos / screenshots
                    if !features.recognizedPeople.isEmpty {
                        chosen.append("Foto")
                        chosen.append(contentsOf: features.recognizedPeople.prefix(2))
                        if let scene = features.photoScene {
                            switch scene {
                            case .travelLandscape: chosen.append("Viaje")
                            case .foodDining: chosen.append("Comida")
                            case .groupEvent: chosen.append("Grupo")
                            case .petAnimal: chosen.append("Mascota")
                            default: break
                            }
                        }
                    } else if let scene = features.photoScene {
                        switch scene {
                        case .screenshotUI: chosen.append("Captura")
                        case .travelLandscape: chosen.append(contentsOf: ["Foto", "Viaje", "Paisaje"])
                        case .foodDining: chosen.append(contentsOf: ["Foto", "Comida"])
                        case .petAnimal: chosen.append(contentsOf: ["Foto", "Mascota"])
                        case .groupEvent: chosen.append(contentsOf: ["Foto", "Grupo"])
                        case .peoplePortrait: chosen.append(contentsOf: ["Foto", "Retrato"])
                        case .documentReceipt: chosen.append(contentsOf: ["Foto", "Documento"])
                        case .productDesign: chosen.append(contentsOf: ["Diseno", "Imagen"])
                        }
                    } else if features.filename.lowercased().contains("captura") || features.filename.lowercased().contains("screenshot") {
                        chosen.append("Captura")
                    } else if features.faceCount == 1 {
                        chosen.append(contentsOf: ["Foto", "Retrato"])
                    } else if features.faceCount > 1 {
                        chosen.append(contentsOf: ["Foto", "Grupo"])
                    } else {
                        chosen.append("Imagen")
                    }
                    if chosen.count <= 2 {
                        if let sub = subtopic?.split(separator: "/").last {
                            chosen.append(contentsOf: sanitizeDescriptionWords(String(sub), maxWords: 2))
                        } else if let vis = features.visionLabels.first {
                            chosen.append(translateVisionTag(vis))
                        }
                    }
                } else if features.utiGroup == "audio" {
                    let isVoiceNote = ["ogg", "opus", "amr", "caf"].contains(features.fileExtension)
                        || features.parentPath.lowercased().contains("audios_voz")
                        || features.filename.lowercased().hasPrefix("ptt")
                    if isVoiceNote {
                        chosen = ["Nota", "Voz"]
                        // Preserve trailing sequence number (e.g. _084 in 2026-08-03_084.ogg) so thousands of voice notes never collide!
                        let stem = (features.filename as NSString).deletingPathExtension
                        if let range = stem.range(of: #"_(\d{2,5})$"#, options: .regularExpression) {
                            let num = String(stem[range]).trimmingCharacters(in: CharacterSet(charactersIn: "_"))
                            chosen.append(num)
                        }
                    } else {
                        chosen = ["Audio"]
                        if let sub = subtopic?.split(separator: "/").last {
                            chosen.append(contentsOf: sanitizeDescriptionWords(String(sub), maxWords: 2))
                        }
                    }
                } else if features.utiGroup == "video" {
                    if features.filename.lowercased().contains("screenrecording") {
                        chosen.append(contentsOf: ["Grabacion", "Pantalla"])
                    } else {
                        chosen.append("Video")
                    }
                    if let sub = subtopic?.split(separator: "/").last {
                        chosen.append(contentsOf: sanitizeDescriptionWords(String(sub), maxWords: 2))
                    }
                } else {
                    // 4. Fallback using Subtopic or Category + Source Domain
                    if let sub = subtopic?.split(separator: "/").last {
                        chosen.append(contentsOf: sanitizeDescriptionWords(String(sub), maxWords: 3))
                    } else {
                        chosen.append(contentsOf: sanitizeDescriptionWords(category, maxWords: 2))
                    }
                    if let dom = features.sourceDomain?.split(separator: ".").first {
                        let domStr = String(dom)
                        if domStr.count >= 3 { chosen.append(domStr) }
                    }
                }
            }
        }

        return sanitizeDescriptionWords(chosen.joined(separator: " "), maxWords: 5).joined(separator: " ")
    }

    private func translateVisionTag(_ tag: String) -> String {
        let map: [String: String] = [
            "document": "Documento",
            "receipt": "Comprobante",
            "screenshot": "Captura",
            "text": "Texto",
            "people": "Personas",
            "portrait": "Retrato",
            "food": "Comida",
            "coffee": "Cafe",
            "building": "Edificio",
            "architecture": "Arquitectura",
            "diagram": "Diagrama",
            "chart": "Grafico",
            "logo": "Logo",
            "electronics": "Dispositivo",
            "outdoor": "Exterior",
            "indoor": "Interior"
        ]
        for (k, v) in map where tag.contains(k) {
            return v
        }
        return tag.replacingOccurrences(of: "_", with: " ").capitalized
    }

    private func isMessyHexOrRandom(_ token: String) -> Bool {
        if token.count >= 12 {
            let hexSet = CharacterSet(charactersIn: "0123456789abcdef")
            if token.unicodeScalars.allSatisfy({ hexSet.contains($0) }) { return true }
        }
        return false
    }

    private func sanitizeDescriptionWords(_ text: String, maxWords: Int) -> [String] {
        let folded = text.folding(options: [.diacriticInsensitive], locale: .current)
        let parts = folded.components(separatedBy: CharacterSet.alphanumerics.inverted)
        var out: [String] = []
        var seen: Set<String> = []
        for p in parts {
            guard p.count >= 2 else { continue }
            let low = p.lowercased()
            guard !seen.contains(low) else { continue }
            seen.insert(low)
            let titled = low.prefix(1).uppercased() + low.dropFirst()
            out.append(titled)
            if out.count >= maxWords { break }
        }
        return out
    }

    private func extractFileDateString(url: URL, filename: String) -> String {
        // Check if filename already contains a YYYY-MM-DD date
        if let range = filename.range(of: #"20\d{2}-\d{2}-\d{2}"#, options: .regularExpression) {
            return String(filename[range])
        }
        if let vals = try? url.resourceValues(forKeys: [.contentModificationDateKey, .creationDateKey]),
           let date = vals.contentModificationDate ?? vals.creationDate {
            return dateFormatter.string(from: date)
        }
        return dateFormatter.string(from: Date())
    }
}

// Preserve the reading order of titles. The frequency list is useful for classification,
// but it cannot reconstruct a document heading.
extension SmartRenamer {
    func documentHeading(text: String, ext: String, type: DocumentType?) -> String? {
        guard !text.isEmpty else { return nil }
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        if type == .taxDIAN && folded.contains("dian") {
            if (folded.contains("declaracion") || folded.contains("impuesto")) && folded.contains("renta") { return "Declaracion de Renta DIAN" }
            if folded.contains("registro unico tributario") { return "Registro Unico Tributario DIAN" }
        }
        if ext == "xlsx" {
            if folded.contains("ingresos") && folded.contains("gastos") && folded.contains("planeado") {
                let base = folded.contains("presupuesto familiar") ? "Presupuesto Familiar" : "Presupuesto de Ingresos y Gastos"
                if let year = folded.prefix(180).range(of: #"\b20\d\d\b"#, options: .regularExpression) {
                    return base + " " + String(folded[year])
                }
                return base
            }
            if folded.contains("productos") && folded.contains("precio") && folded.contains("gramo") {
                return "Precios de Productos por Gramo"
            }
            if folded.contains("portafolio") && folded.contains("markowitz") { return "Portafolio de Inversion Markowitz" }
            if folded.contains("presupuesto de produccion") && folded.contains("ventas") { return "Presupuesto de Produccion y Ventas" }
            if folded.contains("horario") && folded.contains("turnos") { return "Horario de Turnos" }
        }
        if folded.contains("identificacion") && folded.contains("firma") && folded.contains("nombre") && ext == "docx" { return "Listado de Firmas" }
        if folded.contains("contratos") && folded.contains("futuros") && folded.contains("cbot") { return "Contratos de Futuros CBOT" }
        if folded.contains("sistemas de informacion") && folded.contains("negocio") { return "Sistemas de Informacion y Estrategia de Negocio" }
        if folded.contains("bootcamp") && folded.contains("inteligencia") && folded.contains("artificial") { return "Bootcamp de Inteligencia Artificial" }
        if folded.contains("proyecto ") && folded.contains("resumen ejecutivo"), let first = text.split(separator: "\n").first,
           first.lowercased().hasPrefix("proyecto "), first.count <= 80 { return String(first) }
        if folded.contains("modal verbs") && folded.contains("ingles") { return "Guia de Ingles Modal Verbs" }
        if folded.contains("minuta de reunion") && folded.contains("plan de marketing") { return "Minuta del Plan de Marketing" }
        if folded.contains("matriz dofa") && folded.contains("gerencia empresarial") { return "Matriz DOFA de Gerencia Empresarial" }
        if folded.contains("criminal records") && folded.contains("national police") { return "Consulta de Antecedentes Policiales" }
        if folded.contains("matriz") && folded.contains("ideas de negocio") { return "Matriz de Ideas de Negocio" }

        let rawLines = text.components(separatedBy: .newlines).map {
            $0.replacingOccurrences(of: "\u{fffc}", with: " ")
              .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
              .trimmingCharacters(in: .whitespacesAndNewlines)
        }.filter { !$0.isEmpty }
        var lines: [String] = []
        for original in rawLines.prefix(16) {
            var line = original
            if line.count >= 8 && line.count.isMultiple(of: 2) &&
                line.prefix(line.count/2) == line.suffix(line.count/2) { line = String(line.prefix(line.count/2)) }
            if line.range(of: #"^(?:(.)\1\1|\s)+$"#, options: .regularExpression) != nil {
                line = line.replacingOccurrences(of: #"(.)\1\1"#, with: "$1", options: .regularExpression)
            }
            if let last = lines.last, last.uppercased() == last, line.uppercased() == line,
               last.count + line.count < 68, last.contains(where: \.isLetter), line.contains(where: \.isLetter),
               !last.contains("."), !line.contains("."), !last.contains("EDICIÓN"), !last.contains("CAPITULO"),
               (last.split(separator: " ").count < 3 || line.hasPrefix("DE ") || line.hasPrefix("EN ") ||
                line.hasPrefix("Y ") || last.hasSuffix(" DE") || line.hasPrefix("PARA ") || line.hasPrefix("NIÑOS ")) {
                lines[lines.count-1] += " " + line
            } else { lines.append(line) }
        }
        var candidates: [(String, Int)] = []
        for (i,line) in lines.prefix(9).enumerated() {
            let lower = line.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            if lower == "nombre cedula firma" || lower.hasPrefix("por ") || lower.hasPrefix("con un ") || lower.hasPrefix("sira grupo") ||
               line.range(of: #"\b[A-Z]\."#, options: .regularExpression) != nil { continue }
            if line.count > 85 || line.contains("@") || line.contains("/") || line.contains("=") ||
               line.range(of: #"\d{5}|[a-fA-F0-9]{7}|(.)\1\1|[.!?]$"#, options: .regularExpression) != nil ||
               ["http","www.","microsoft","editorial","isbn","edicion","version","derechos","reproductor","pagina ",
                "nombre:","codigo:","telefono","autor:","profesor","presentado","presentan","anexo ","introduccion",
                "capitulo ","semestre","nombres","how to insert","lectura complementaria","ingrese","resultado:",
                "introducir","objetivos:","datos de entrada","derechos reservados"].contains(where: { lower.contains($0) }) { continue }
            let words = line.split(separator: " ")
            guard words.count <= 11 else { continue }
            let substantive = FeatureExtractor.shared.tokenize(line).filter { $0.count >= 3 }
            guard substantive.count >= 2 else { continue }
            let caps = line == line.uppercased() && line != line.lowercased()
            let titleCase = words.allSatisfy { $0.first?.isUppercase == true || $0.count < 3 }
            let titleCue = ["guia ", "proyecto ", "estrategia ", "calculo ", "diagnostico ", "matriz ", "manual ", "diccionario ",
                            "informe ", "presupuesto ", "plan ", "curso ", "diplomado ", "cuestionario ", "analisis "].contains(where: lower.hasPrefix)
            if !caps && !titleCue && (titleCase || i > 1 || words.count > 7 || line.first?.isLowercase == true) { continue }
            if !caps && !titleCue && ext != "pdf" { continue }
            if lower.hasSuffix(" de") || lower.hasSuffix(" en") || lower.hasSuffix(" y") || lower.hasSuffix(" la") { continue }
            candidates.append((line, (titleCue ? 16 : 0) + (caps ? 7 : 0) + min(5,substantive.count) - i))
        }
        return candidates.max { $0.1 < $1.1 }?.0
    }
}
