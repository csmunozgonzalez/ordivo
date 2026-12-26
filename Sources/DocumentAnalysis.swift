import Foundation
import CryptoKit

// An advisory review belongs to one unchanged source file. It never confirms a move.
enum ReviewedTopic: String, Codable {
    case exogenous, supplier, identity, client, book, course, finance, stats, trade, templates, legal, personal, cv, diploma, payment, invoice, insurance, tax, bank, medical, notes, business, psychology, management, economics, university, travel
}

enum ReadingState: String {
    case metadata = "Solo metadatos"
    case cloud = "Pendiente de descarga"
    case reading = "Analizando…"
    case ready = "Contenido leído"
    case cached = "En caché"
    case insufficient = "Texto insuficiente"
    case unavailable = "Lectura fallida"
    case tooLarge = "Supera el límite"
}

extension FileFeatures {
    static let documentExtensions: Set<String> = ["pdf","doc","docx","xlsx","pptx","odt","rtf","txt","md","csv"]
    var isDocument: Bool { !isDirectory && Self.documentExtensions.contains(fileExtension) }
    var hasEvidence: Bool {
        if !isDocument { return true }
        var first: String?
        for token in contentTokens where token.count >= 3 && !["hoja","sheet","documento","archivo","page","pagina","texto","microsoft","word"].contains(token) {
            if let first, token != first { return true }
            first = token
        }
        return false
    }
    var tooLargeToRead: Bool {
        fileSize >= (fileExtension == "pdf" ? 35_000_000 :
            ["doc","docx","pptx","xlsx","odt"].contains(fileExtension) ? 25_000_000 : 5_000_000)
    }
    func nameScore(_ suggestion: String?) -> Double? {
        guard isDocument, hasEvidence, let suggestion else { return nil }
        let words = Set(FeatureExtractor.shared.tokenize((suggestion as NSString).deletingPathExtension))
            .subtracting(["archivo","digital","personal","documento","copia","hoja","sheet","datos","general"])
        guard words.count >= 2 else { return nil }
        let titleWords = Set(FeatureExtractor.shared.tokenize(documentHeading ?? ""))
        if words.isSubset(of: titleWords) { return 0.85 }
        let hits = words.intersection(contentTokens).count
        guard hits >= 2 || (documentType != nil && hits >= 1) else { return nil }
        return min(0.95, 0.4 + 0.55 * Double(hits) / Double(words.count))
    }

    static let readingAuthors: [(name: Set<String>, subject: Set<String>)] = [
        (["walter","riso"], ["amor","amar","afectiva","perdon","pareja","phronesisvirtual"]),
        (["carl","sagan"], ["ciencia","tierra","cosmos","universo","demonios"]),
        (["jacques","lacan"], ["seminarios","seminario","paidos","psicoanalisis"]),
        (["facundo","manes"], ["cerebro","neurociencias"]),
        (["dale","carnegie"], ["publico","hablar","amigos"]),
        (["viktor","frankl"], ["sentido","existencial"]),
        (["jorge","bucay"], ["libros","cuentos","camino"]),
        (["edgar","poe"], ["morgue","cuentos","relatos"]),
        (["jean","piaget"], ["pedagogia","psicologia","cognitivo"]),
        (["sigmund","freud"], ["totem","tabu","psicoanalisis"]),
        (["mario","bunge"], ["ciencia","metodo","filosofia"]),
        (["lind","marchal","wathen"], ["estadistica"]),
        (["kahneman","pensar"], ["rapido","despacio"]),
        (["hawking","universo"], ["agujeros","tiempo","cosmos"])
    ]

    func subtopicScore(_ path: String?) -> Double? {
        guard isDocument, hasEvidence, let path else { return nil }
        if documentType == .taxDIAN, let company = dianCompany, !company.isEmpty, company == path.lowercased() { return 0.92 }
        if let route = inboxRoute, route.path == path { return route.score }
        let tokens = Set(self.tokens + contentTokens)
        let parts = path.split(separator: "/")
        let matches = parts.map { part in
            Set(FeatureExtractor.shared.tokenize(String(part)).filter { $0.count > 3 }).intersection(tokens).count
        }
        let leaf = matches.last ?? 0
        if leaf == 0 { return 0.35 }
        if matches.count > 1 && matches.dropLast().allSatisfy({ $0 == 0 }) { return 0.50 }
        return leaf > 1 ? 0.92 : 0.72
    }
    func safePrediction(_ input: PredictionResult) -> PredictionResult {
        guard isDocument else { return input }
        var p = input
        if !hasEvidence {
            p.confidence = min(p.confidence, tokens.isEmpty ? 0.25 : 0.50)
            p.topCandidates = p.topCandidates.map { .init(category: $0.category, score: min(p.confidence, $0.score)) }
            p.subtopic = nil
            p.reasons.insert("Falta contenido verificable", at: 0)
        }
        if nameScore(p.suggestedFilename) == nil { p.suggestedFilename = nil }
        return p
    }
}

extension BatchTriageItem {
    var requiresReview: Bool {
        if audioReview == nil && url.pathExtension.lowercased() == "ogg" && url.pathComponents.contains("Audios_Voz") { return !userOverridden }
        if let audioReview { return !userOverridden && !audioReview.ready }
        return !userOverridden && features.isDocument && (!features.hasEvidence || prediction.confidence < 0.65 ||
            (features.subtopicScore(selectedSubtopic) ?? 1) < 0.65 || prediction.conflictNote != nil)
    }
    func needsReview(_ threshold: Double) -> Bool {
        !userOverridden && (requiresReview || prediction.confidence < threshold)
    }
    var scoreSummary: String {
        func label(_ score: Double?) -> String { score.map { "\(Int(($0 * 100).rounded())) %" } ?? "—" }
        let category = userOverridden ? "manual" : label(features.hasEvidence ? prediction.confidence : nil)
        let sub = userOverridden ? "manual" : label(features.subtopicScore(selectedSubtopic))
        let name = nameEdited ? "manual" : label(features.nameScore(proposedFilename))
        return "Categoría \(category)  ·  Subcarpeta \(sub)  ·  Nombre \(name)"
    }
}

struct DocumentRead {
    let features: FileFeatures
    let state: ReadingState
}

enum DocumentAnalysis {
    static let batchSize = 10

    // Stratify by format, then spread the sample across the date-sorted filenames.
    static func sample(_ urls: [URL], limit: Int = 50) -> [URL] {
        let groups = Dictionary(grouping: urls, by: { $0.pathExtension.lowercased() })
        let keys = groups.keys.sorted()
        let size = max(0, min(limit, urls.count))
        var counts = Dictionary(uniqueKeysWithValues: keys.map { ($0, 0) })
        for i in 0..<size {
            let remaining = keys.filter { counts[$0]! < groups[$0]!.count }
            let choice = remaining.max { a,b in
                func deficit(_ k: String) -> Int { groups[k]!.count * (i + 1) - counts[k]! * urls.count }
                return deficit(a) < deficit(b)
            }!
            counts[choice]! += 1
        }
        var result: [URL] = []
        for k in keys {
            let items = groups[k]!.sorted { $0.path < $1.path }
            let n = counts[k]!
            for j in 0..<n { result.append(items[(2*j+1)*items.count/(2*n)]) }
        }
        return result.sorted { $0.path < $1.path }
    }

    // File Provider can remount the same account on a different device after a restart.
    // The full path includes the account; keep inode, byte count and nanosecond timestamp.
    static func fingerprint(_ url: URL, legacyDevice: Int64? = nil) -> String? {
        var s = stat()
        guard lstat(url.path, &s) == 0, (s.st_mode & S_IFMT) == S_IFREG else { return nil }
        let cloud = url.path.contains("/Library/CloudStorage/")
        let prefix = cloud && legacyDevice == nil ? "v2|\(url.path)" : "v1|\(url.path)|\(legacyDevice ?? Int64(s.st_dev))"
        let key = "\(prefix)|\(s.st_ino)|\(s.st_size)|\(s.st_mtimespec.tv_sec)|\(s.st_mtimespec.tv_nsec)"
        return SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    // Only accept an exact legacy hash. Never reuse a record by name and size alone.
    private static func legacyData(_ url: URL, root: URL) -> Data? {
        guard url.path.contains("/Library/CloudStorage/") else { return nil }
        var s = stat()
        guard lstat(url.path, &s) == 0 else { return nil }
        let device = Int64(s.st_dev)
        for offset in 0...16 {
            for candidate in (offset == 0 ? [device] : [device - Int64(offset), device + Int64(offset)]) {
                guard let key = fingerprint(url, legacyDevice: candidate) else { return nil }
                let file = root.appendingPathComponent(key)
                if FileManager.default.fileExists(atPath: file.path), let data = try? Data(contentsOf: file) { return data }
            }
        }
        return nil
    }

    static let cache = AppPaths.caches.appendingPathComponent("Ordivo/Documentos", isDirectory: true)

    // Cache extracted features only. Always recompute predictions with current rules and confirmations.
    // An optional local analysis index contains only a signal per fingerprint.
    // Read it only on explicit deep review. Neither folder paths nor scores come from the file.
    static func readDeepIndex(_ url: URL) -> [String: DeepDocumentClue] {
        guard let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              info.isRegularFile == true, info.isSymbolicLink != true, (info.fileSize ?? 0) <= 2_000_000,
              let data = try? Data(contentsOf: url), let values = try? JSONDecoder().decode([String: DeepDocumentClue].self, from: data)
        else { return [:] }
        return values
    }
    private static let localIndex = readDeepIndex(LocalIndex.url("deep-v1.json"))

    // Deep review never replaces a useful cached reading with a failed download.
    static func deepen(_ url: URL, cacheRoot: URL? = cache) -> DocumentRead {
        guard let key = fingerprint(url) else { return read(url, download: false, cacheRoot: cacheRoot) }
        let previous = read(url, download: false, cacheRoot: cacheRoot)
        guard previous.state != .tooLarge, previous.features.deepClue == nil else { return previous }
        let base = previous.features.hasEvidence ? previous : read(url, download: true, cacheRoot: cacheRoot)
        var features = base.features
        guard features.hasEvidence else { return base }
        let indexed = cacheRoot == cache ? localIndex[key] : nil
        guard let clue = indexed ?? FeatureExtractor.shared.deepClue(url, features: features) else { return base }
        guard fingerprint(url) == key else { return read(url, download: false, cacheRoot: cacheRoot) }
        features.deepClue = clue
        if let cacheRoot, let data = try? JSONEncoder().encode(features) {
            try? FileManager.default.createDirectory(at: cacheRoot, withIntermediateDirectories: true)
            try? data.write(to: cacheRoot.appendingPathComponent(key), options: .atomic)
        }
        return DocumentRead(features: features, state: .ready)
    }

    static func reviewedIndex(_ file: URL) -> [String: ReviewedTopic] {
        guard let attrs = try? file.resourceValues(forKeys: [.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey]),
              attrs.isRegularFile == true, attrs.isSymbolicLink != true, (attrs.fileSize ?? 0) < 2_000_000,
              let raw = try? Data(contentsOf: file),
              let values = try? JSONDecoder().decode([String:String].self, from: raw) else { return [:] }
        return values.compactMapValues(ReviewedTopic.init(rawValue:))
    }
    private static let reviews = reviewedIndex(LocalIndex.url("review-v1.json"))

    static func read(_ url: URL, download: Bool, force: Bool = false, cacheRoot: URL? = cache) -> DocumentRead {
        let key = cacheRoot == cache ? fingerprint(url) : nil
        let result = readOriginal(url, download: download, force: force, cacheRoot: cacheRoot)
        guard let key, let topic = reviews[key], result.features.hasEvidence,
              fingerprint(url) == key else { return result }
        var f = result.features
        f.reviewedTopic = topic
        return DocumentRead(features: f, state: result.state)
    }

    private static func readOriginal(_ url: URL, download: Bool, force: Bool, cacheRoot: URL?) -> DocumentRead {
        let extractor = FeatureExtractor.shared
        let metadata = extractor.extract(from: url, deepContentScan: false, allowOCR: false,
                                         allowCloudDownload: false, metadataOnly: true)
        guard let key = fingerprint(url) else { return DocumentRead(features: metadata, state: .unavailable) }
        if metadata.tooLargeToRead { return DocumentRead(features: metadata, state: .tooLarge) }
        let location = cacheRoot?.appendingPathComponent(key)
        if !force, let location, let cacheRoot,
           let data = (try? Data(contentsOf: location)) ?? legacyData(url, root: cacheRoot),
           let found = try? JSONDecoder().decode(FileFeatures.self, from: data), found.hasEvidence,
           !(found.fileExtension == "pdf" && found.dianCompany == nil &&
             (found.documentType == .taxDIAN || found.sourceDomain?.contains("dian.gov.co") == true ||
              found.filename.range(of: #"^\d{10,}"#, options: .regularExpression) != nil)),
           found.filename == metadata.filename, found.fileSize == metadata.fileSize, !download || found.documentHeading != nil {
            guard fingerprint(url) == key else { return DocumentRead(features: metadata, state: .unavailable) }
            if !FileManager.default.fileExists(atPath: location.path) {
                try? data.write(to: location, options: .atomic)
            }
            return DocumentRead(features: found, state: .cached)
        }
        if !download {
            return DocumentRead(features: metadata, state: FeatureExtractor.isCloudDatalessPlaceholder(url: url) ? .cloud : .metadata)
        }
        let features = autoreleasepool { extractor.extract(from: url, deepContentScan: true, allowOCR: true) }
        guard fingerprint(url) == key, !FeatureExtractor.isCloudDatalessPlaceholder(url: url) else {
            return DocumentRead(features: metadata, state: .unavailable)
        }
        guard features.hasEvidence else { return DocumentRead(features: features, state: .insufficient) }
        if let location, let cacheRoot, let data = try? JSONEncoder().encode(features) {
            try? FileManager.default.createDirectory(at: cacheRoot, withIntermediateDirectories: true,
                                                     attributes: [.posixPermissions: 0o700])
            try? data.write(to: location, options: .atomic)
        }
        return DocumentRead(features: features, state: .ready)
    }
}

extension AppSettings {
    var usesLocalModel: Bool {
        guard aiProvider == .ollama, let url = URL(string: ollamaBaseURL),
              ["localhost","127.0.0.1","[::1]","::1"].contains(url.host?.lowercased() ?? ""),
              !ollamaModel.lowercased().contains("cloud") else { return false }
        return true
    }
}

enum BatchSelection {
    case all, none, filtered, ready, confirmed, pending
    case category(String)
    case audioGroup(String)
    case confidence(Double)

    func includes(_ item: BatchTriageItem, visible: Bool) -> Bool {
        switch self {
        case .all: return true
        case .none: return false
        case .category(let name): return item.selectedCategory == name
        case .audioGroup(let group): return item.audioReview?.group == group
        default: guard visible else { return false }
        }
        switch self {
        case .filtered: return true
        case .confirmed: return item.userOverridden
        case .pending: return item.needsReview(0.65)
        case .ready:
            return item.readingState != .reading && !item.needsReview(0.65)
        case .confidence(let threshold):
            guard !item.userOverridden, item.prediction.confidence >= threshold,
                  item.prediction.conflictNote == nil, item.readingState != .reading,
                  item.features.hasEvidence, !item.requiresReview else { return false }
            if item.features.isDocument {
                if let sub = item.selectedSubtopic, (item.features.subtopicScore(sub) ?? 0) < threshold { return false }
                if item.renameEnabled && !item.nameEdited && (item.features.nameScore(item.proposedFilename) ?? 0) < threshold { return false }
            }
            return true
        default: return false
        }
    }
}

// Store only a bounded local signal. Never persist a transcript or a proposed destination.
enum DeepDocumentClue: String, Codable, Hashable {
    case publication, article, course, financeExercise, statisticsExercise, englishLesson
    case correspondence, medical, legal, tax, personalBudget, transaction, uncertainReading
    case project, noneFound, namedInitiative, productCost

    static func analyze(_ text: String, pages: Int, ext: String) -> Self {
        let folded = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "es_CO"))
        let parts = folded.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        let words = Set(parts)
        let normalized = " " + parts.joined(separator: " ") + " "
        func count(_ terms: Set<String>) -> Int { words.intersection(terms).count }
        func phrase(_ terms: [String]) -> Bool { terms.contains { normalized.contains(" " + $0 + " ") } }
        if let clue = profileClue(words: words, normalized: normalized, ext: ext) { return clue }
        guard words.count >= 8 else { return .noneFound }
        if count(["paciente","identificacion","documento","edad","sexo","eps"]) >= 3 &&
            phrase(["historia clinica","fecha de nacimiento","nombre del paciente","resultados de laboratorio","informe de ecocardiograma"]) { return .medical }
        if count(["atentamente","cordialmente","agradezco","cordial","solicito"]) >= 2 &&
            count(["solicitud","senores","atencion","respetuosamente","cedula","asunto","reciban","dirijo"]) >= 1 && pages <= 8 { return .correspondence }
        if count(["transaccion","comprobante","aprobada","aprobado","autorizacion","referencia"]) >= 3 &&
            count(["pago","banco","valor","monto","cuenta"]) >= 2 && pages <= 4 { return .transaction }
        if count(["dian","renta","tributario","tributaria","impuesto","patrimonio","declarante"]) >= 3 &&
            count(["nit","contribuyente","formulario","identificacion","cedula","exentas"]) >= 1 { return .tax }
        if count(["contratante","contratista","clausula","obligaciones","contrato","firmas","estatutos","sociedad","accionistas"]) >= 4 && pages < 45 { return .legal }
        if ext == "xlsx" && count(["gastos","ingresos","deuda","ahorro"]) >= 2 &&
            count(["mama","papa","familiar","celular","mercado","arriendo","hogar","personales"]) >= 2 { return .personalBudget }
        if phrase(["contrato de arrendamiento","contrato de prestacion de servicios","contrato individual de trabajo"]) && count(["contrato","arrendador","arrendatario","contratante","contratista","objeto","obligaciones","clausulas"]) >= 3 { return .legal }
        if phrase(["consulta de informacion reportada","informacion exogena"]) && count(["reportada","terceros","tributaria","impuesto","dian","reportante","renta"]) >= 2 { return .tax }
        let privateForm = count(["cedula","nit","paciente","firmante","factura","expedicion","beneficiario","cuentahabiente","solicitante","remitente"]) > 0
        if ext == "pdf" {
            let credits = count(["isbn","copyright","edicion","editorial","traduccion","impreso","ediciones","publisher","reproduccion","publicacion","edita","imprenta"])
            let structure = count(["indice","prologo","contenido","contenidos","introduccion","capitulo","bibliografia","referencias","epilogo","dedicatoria","agradecimientos","prefacio","apendice"])
            let book = count(["autor","autora","autores","libro","obra","manual","guia","coleccion","portada","editor","coordinacion","lectores"])
            let academic = phrase(["trabajo de grado","presentado por","presentado a","tesis de grado","facultad de ciencias economicas"]) && count(["estudiantes","estudiante","docente","director","tutor","asignatura","universidad"]) >= 2
            if !academic && (!privateForm || (pages >= 50 && credits >= 3)) {
                if pages >= 12 && ((credits >= 3 && (structure > 0 || book > 0)) ||
                    (pages >= 40 && structure >= 2 && credits >= 1 && book >= 1) ||
                    (pages >= 60 && structure >= 3 && book >= 1) ||
                    (pages >= 50 && words.contains("isbn") && credits >= 2)) { return .publication }
                if pages >= 3 && count(["abstract","resumen","keywords","referencias","bibliografia","conclusiones","introduccion"]) >= 2 &&
                    (count(["issn","doi","revista","journal","sciencedirect"]) >= 1 || phrase(["palabras clave","how to cite"])) { return .article }
            }
            if !privateForm && !academic && pages >= 45 && credits + structure + book >= 2 { return .uncertainReading }
        }
        guard !privateForm && pages < 60 else { return .noneFound }
        if (words.contains("aptly") && phrase(["all rights reserved"]) && count(["facebook","usuarios","aula","marketing","social","adopcion"]) > 0) ||
            (words.contains("coursera") && count(["project","spreadsheet","template","calendar","assignment"]) >= 3) ||
            (words.contains("diplomado") && phrase(["community management"]) && count(["apoyo","documento","redes","sociales","modulo"]) >= 2) {
            return .course
        }
        let assignment = count(["calcule","calcular","determine","determinar","halle","hallar","ejercicios","ejercicio","taller","parcial","quiz","resuelva","resolver","suponga","desarrollar","estime","obtenga","construya","encuentre","elabore","realice"])
        let finance = count(["interes","tasa","tasas","amortizacion","prestamo","credito","cuota","capital","anualidad","bonos","rentabilidad","inversionista","acciones","portafolio","dividendos","vencida","cdt","dtf","ibr","uvr","efectiva"])
        let math = count(["probabilidad","distribucion","aleatoria","muestra","poblacion","intervalo","confianza","desviacion","estandar","varianza","hipotesis","regresion","correlacion","frecuencias"])
        let prompt = phrase(["un inversionista","concepto de la tasa","un credito de","las siguientes opciones","tablas de amortizacion","tasa de interes del","un prestamo de"])
        let costing = count(["inventario","produccion","costos","gastos","presupuesto","utilidad","ventas","depreciacion","financiera","inversion","flujo","efectivo","pasivo","financieros"])
        if ext == "xlsx" && count(["quiz","taller","parcial","ejercicio","examen","clase"]) > 0 && costing >= 4 { return .financeExercise }
        if finance >= 4 && (prompt || assignment >= 2 || count(["quiz","taller","parcial","calcule","suponga","halle","ejercicio","ejercicios"]) > 0) &&
            count(["cliente","contrato","extracto","pagare","banco","titular"]) == 0 { return .financeExercise }
        if math >= 4 && assignment > 0 && finance < 3 { return .statisticsExercise }
        if ext == "xlsx" && ((words.contains("solver") && count(["restriccion","restricciones","objetivo","sensibilidad","variables","transportados","transportadas","maximizar","minimizar"]) >= 2) ||
            (words.contains("clase") && count(["muestra","poblaciones","estratos","varianza","proporcion"]) >= 3)) { return .statisticsExercise }
        if phrase(["mercado de capitales","costos y presupuestos","matematica financiera","presupuesto y tributacion"]) &&
            count(["quiz","parcial","docente","asignatura","semestre","universidad","taller"]) >= 2 { return .financeExercise }
        if count(["docente","asignatura","semestre","universidad","facultad","academica"]) >= 3 &&
            count(["asignatura","semestre","docente"]) >= 2 { return .course }
        if phrase(["subject ingles","asignatura ingles","area foreign languages","programa academico general area"]) &&
            count(["topic","weeks","grammar","verbos","english","subject","ingles","vocabulary","students","activity","idiomas"]) >= 3 { return .englishLesson }
        if phrase(["guia pedagogica virtual","guia de aprendizaje","plan de asignatura","programa de asignatura","here starts the lesson"]) &&
            count(["actividad","actividades","escuela","estudiante","estudiantes","universidad","objetivos","lesson","aprendizaje","curso","clase"]) >= 2 { return .course }
        if count(["verbs","verb","adjectives","adverbs","questions","tense","grammar","vocabulary","sentences","pronouns","ingles","verbos","adjetivos"]) >= 2 &&
            count(["write","complete","listen","answer","read","practice","actividad","aprender","ejemplos","ejercicios"]) > 0 { return .englishLesson }
        if count(["asignatura","estudiante","estudiantes","docente","profesor","semestre","facultad","aprendizaje","universidad","academico","evaluacion"]) >= 3 && count(["asignatura","universidad","semestre","facultad","profesor","docente"]) > 0 &&
           (assignment > 0 || phrase(["programa academico","guia de aprendizaje","presentado por","presentado a","objetivos de aprendizaje","plan de estudios","trabajo de grado","codigo de asignatura"])) { return .course }
        return .noneFound
    }
}

// A reviewed batch is an explicit local plan, independent of confidence thresholds.
struct LocalBatchPlan: Codable {
    enum Topic: String, Codable {
        case community, marketing, psychology, household, plans, manual, reporting, positions
        case study, simulation, project, costs, trade, privateFile, cv, reference, quote, schedule, legal
        var category: String {
            switch self {
            case .reporting, .costs, .trade, .household, .legal, .quote: return "Finanzas y Legal"
            case .manual: return "Otros"
            default: return "Personal y Formación"
            }
        }
        var path: String {
            switch self {
            case .positions: return "Perfiles y funciones de cargos"
            case .reporting: return "Informes y análisis financieros"
            case .community: return "Gestión comunitaria y veredal"
            case .marketing: return "Marketing y estrategias comerciales"
            case .psychology: return "Psicología y cuestionarios"
            case .household: return "Presupuestos y finanzas personales"
            case .plans: return "Familia y Hogar/Planos y construcción"
            case .manual: return "Revisión manual"
            case .study: return "Universidad y Cursos"
            case .simulation: return "Universidad y Cursos/Simulación empresarial"
            case .project: return "Ideas y proyectos"
            case .costs: return "Costeos y Proveedores/Modelos de costos"
            case .trade: return "Comercio exterior"
            case .privateFile: return "Archivo Digital Personal"
            case .cv: return "Identidad y Documentos/CV y Portafolio"
            case .reference: return "Libros y Lectura/EPUB y PDF"
            case .quote: return "Costeos y Proveedores/Tarifarios y Proveedores"
            case .schedule: return "Archivo Digital Personal/Agendas y horarios"
            case .legal: return "Contratos y Legal"
            }
        }
    }
    let topic: Topic
    let digest: String
    static let entries: [String: LocalBatchPlan] = {
        let url = LocalIndex.url("batch-v1.json")
        guard let attrs = try? url.resourceValues(forKeys: [.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey]),
              attrs.isRegularFile == true, attrs.isSymbolicLink != true, (attrs.fileSize ?? 0) < 2_000_000,
              let data = try? Data(contentsOf: url),
              let items = try? JSONDecoder().decode([String: LocalBatchPlan].self, from: data) else { return [:] }
        return items
    }()
}

// The offline worker exports only bounded labels, never speech or arbitrary paths.
struct AudioReview: Codable {
    enum Topic: String, Codable {
        case family = "Familia", travel = "Viajes y transporte", shopping = "Compras y pedidos"
        case work = "Trabajo y reuniones", study = "Estudios", money = "Pagos y transferencias"
        case business = "Ventas y clientes", project = "Proyectos digitales", health = "Citas y salud"
        case home = "Hogar", plans = "Planes y encuentros", fitness = "Deporte"
        case thanks = "Agradecimientos", hello = "Saludos", confirmation = "Confirmaciones"
        case bye = "Despedidas", location = "Llegadas y ubicación", call = "Llamadas y mensajes"
        case brief = "Notas breves", unknown = "Tema por revisar", empty = "Sin transcripción"
    }
    let topic: Topic
    let seconds: Int
    let duplicate: Bool
    let strong: Bool
    let digest: String

    var ready: Bool {
        strong && !duplicate && ![.brief,.empty,.unknown,.health].contains(topic)
    }
    var duration: String { String(format: "%02dm%02ds", seconds / 60, seconds % 60) }
    var label: String { "\(duration) · \(topic.rawValue)" + (duplicate ? " · Audio repetido" : ready ? "" : " · Revisar") }
    var group: String {
        if duplicate { return "Repetidos" }
        if ready { return topic.rawValue }
        if [.brief, .unknown, .empty].contains(topic) {
            let band = seconds <= 10 ? "Hasta 10 s" : seconds <= 30 ? "11 a 30 s" : seconds <= 60 ? "31 a 60 s" : "Más de 1 min"
            return "Revisión/" + (topic == .empty ? "Sin transcripción/" : "") + band
        }
        return "Revisión/" + topic.rawValue
    }
    var path: String { "Archivo Digital Personal/Notas de Voz/" + group }
    func apply(to row: inout BatchTriageItem) {
        row.audioReview = self
        row.isSelected = ready
        row.selectedCategory = "Personal y Formación"
        row.selectedSubtopic = path
        row.prediction = PredictionResult(category: row.selectedCategory, subtopic: path,
            confidence: ready ? 0.8 : 0.35, source: .prior, reasons: ["Voz local · " + label],
            topCandidates: [], supportingExamples: 0)
        row.proposedFilename = ready ? "\(topic.rawValue)_\(duration)_\(row.filename)" : nil
        row.renameEnabled = ready
    }
    static func load() -> [String: AudioReview] {
        let offline = LocalIndex.url("audio-v1.json")
        return readIndex(offline).merging(readIndex(VoiceAnalysis.cache)) { _, new in new }
    }
    private static func readIndex(_ url:URL) -> [String:AudioReview] {
        guard let attrs = try? url.resourceValues(forKeys: [.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey]),
              attrs.isRegularFile == true, attrs.isSymbolicLink != true, (attrs.fileSize ?? 0) < 8_000_000,
              let data = try? Data(contentsOf: url),
              let items = try? JSONDecoder().decode([String: AudioReview].self, from: data) else { return [:] }
        return items.filter { $0.value.digest.count == 64 && (0...86400).contains($0.value.seconds) }
    }
}
