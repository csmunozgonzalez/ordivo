import Foundation

// PERFIL GENÉRICO: lo que usa la versión para compartir.
// Profiles/Personal.swift, si existe, lo sustituye en tus compilaciones normales.
// Los dos archivos deben ofrecer exactamente los mismos nombres.

enum Profile {
    static let name = "genérico"
}

// MARK: - Categorías y ajustes por defecto (Models.swift)

extension Profile {
    static var categories: [CategoryItem] {
        L10n.isSpanish ? spanishCategories : englishCategories
    }

    private static let englishCategories: [CategoryItem] = [
        CategoryItem(
            name: "Work & Business",
            icon: "building.2.fill",
            colorHex: "FF375F",
            keywords: ["business", "company", "brand", "branding", "logo", "marketing", "sales", "commercial", "proposal", "presentation", "deck", "meeting", "strategy", "plan", "campaign", "social", "product", "negocio", "empresa", "ventas"],
            extensions: ["key", "pptx", "svg", "ai", "psd"],
            subtopics: [
                "Marketing & Brand",
                "Sales & Proposals",
                "Presentations",
                "Company Documents"
            ]
        ),
        CategoryItem(
            name: "Clients",
            icon: "briefcase.fill",
            colorHex: "0A84FF",
            keywords: ["client", "clients", "consulting", "quote", "estimate", "audit", "deliverable", "minutes", "meeting", "survey", "brief", "requirements", "cliente", "consultoria", "cotizacion"],
            extensions: ["docx", "doc", "pages"],
            subtopics: [
                "Proposals & Quotes",
                "Client Contracts",
                "Deliverables",
                "Meetings & Notes"
            ]
        ),
        CategoryItem(
            name: "Engineering & Code",
            icon: "chevron.left.forwardslash.chevron.right",
            colorHex: "5E5CE6",
            keywords: ["repo", "github", "git", "code", "codigo", "dev", "swift", "python", "node", "api", "script", "docker", "server", "deploy", "config", "readme", "sql", "backend", "frontend"],
            extensions: ["json", "py", "swift", "ts", "tsx", "js", "jsx", "html", "css", "yml", "yaml", "sh", "sql", "env", "ipynb", "xcodeproj"],
            subtopics: [
                "Code Projects",
                "Scripts & Automation",
                "Config & Credentials",
                "Technical Docs"
            ]
        ),
        CategoryItem(
            name: "Finance & Legal",
            icon: "banknote.fill",
            colorHex: "30D158",
            keywords: ["invoice", "payment", "receipt", "statement", "bank", "account", "card", "tax", "filing", "budget", "expenses", "income", "contract", "agreement", "nda", "policy", "insurance", "factura", "pago", "comprobante", "recibo", "extracto", "banco", "impuesto", "contrato"],
            extensions: ["xlsx", "xls", "csv", "numbers"],
            subtopics: [
                "Banks & Statements",
                "Payments & Receipts",
                "Invoices & Billing",
                "Taxes",
                "Contracts & Legal",
                "Insurance & Forms",
                "Templates & Budgets"
            ]
        ),
        CategoryItem(
            name: "Personal & Learning",
            icon: "person.crop.circle.fill",
            colorHex: "64D2FF",
            keywords: ["passport", "id", "identity", "license", "signature", "cv", "curriculum", "resume", "portfolio", "travel", "trip", "family", "home", "health", "medical", "book", "epub", "course", "university", "diploma", "certificate", "class", "homework", "reading", "pasaporte", "salud", "libro", "curso"],
            extensions: ["epub", "mobi", "azw3", "cbz"],
            subtopics: [
                "Identity & Documents",
                "Resume & CV",
                "Health",
                "Studies & Courses",
                "Books & Reading",
                "Travel & Photos",
                "Notes & Correspondence",
                "Voice Notes"
            ]
        ),
        CategoryItem(
            name: "Media & Archive",
            icon: "archivebox.fill",
            colorHex: "AC8E68",
            keywords: ["screenshot", "screenrecording", "capture", "recording", "img", "photo", "image", "video", "audio", "music", "wallpaper", "installer", "setup", "dmg", "pkg", "backup", "zip", "captura", "foto", "musica"],
            extensions: ["png", "jpg", "jpeg", "heic", "webp", "avif", "gif", "mp4", "mov", "mp3", "wav", "m4a", "dmg", "pkg", "zip", "tar", "gz", "7z", "rar", "txt", "md"],
            subtopics: [
                "Screenshots",
                "Screen Recordings",
                "Photos",
                "Videos",
                "Music & Audio",
                "Installers",
                "Archives & Backups"
            ]
        )
    ]

    private static let spanishCategories: [CategoryItem] = [
        CategoryItem(
            name: "Trabajo y Negocios",
            icon: "building.2.fill",
            colorHex: "FF375F",
            keywords: ["negocio", "empresa", "marca", "branding", "logo", "marketing", "ventas", "comercial", "propuesta", "presentacion", "reunion", "estrategia", "plan", "campana", "redes", "producto"],
            extensions: ["key", "pptx", "svg", "ai", "psd"],
            subtopics: [
                "Marketing y Marca",
                "Ventas y Propuestas",
                "Presentaciones",
                "Documentos de Empresa"
            ]
        ),
        CategoryItem(
            name: "Clientes",
            icon: "briefcase.fill",
            colorHex: "0A84FF",
            keywords: ["cliente", "clientes", "consultoria", "cotizacion", "diagnostico", "entregable", "acta", "reunion", "encuesta", "brief", "requerimientos"],
            extensions: ["docx", "doc", "pages"],
            subtopics: [
                "Propuestas y Cotizaciones",
                "Contratos de Clientes",
                "Entregables",
                "Actas y Reuniones"
            ]
        ),
        CategoryItem(
            name: "Ingeniería y Código",
            icon: "chevron.left.forwardslash.chevron.right",
            colorHex: "5E5CE6",
            keywords: ["repo", "github", "git", "code", "codigo", "dev", "swift", "python", "node", "api", "script", "docker", "server", "deploy", "config", "readme", "sql", "backend", "frontend"],
            extensions: ["json", "py", "swift", "ts", "tsx", "js", "jsx", "html", "css", "yml", "yaml", "sh", "sql", "env", "ipynb", "xcodeproj"],
            subtopics: [
                "Proyectos de Código",
                "Scripts y Automatizaciones",
                "Configuración y Credenciales",
                "Documentación Técnica"
            ]
        ),
        CategoryItem(
            name: "Finanzas y Legal",
            icon: "banknote.fill",
            colorHex: "30D158",
            keywords: ["factura", "pago", "comprobante", "recibo", "extracto", "banco", "cuenta", "tarjeta", "impuesto", "renta", "retencion", "declaracion", "presupuesto", "gastos", "ingresos", "contrato", "acuerdo", "nda", "confidencialidad", "poliza", "seguro", "invoice", "receipt", "tax"],
            extensions: ["xlsx", "xls", "csv", "numbers"],
            subtopics: [
                "Bancos y Extractos",
                "Pagos y Comprobantes",
                "Facturas y Cuentas de Cobro",
                "Impuestos",
                "Contratos y Legal",
                "Seguros y Trámites",
                "Plantillas y Presupuestos"
            ]
        ),
        CategoryItem(
            name: "Personal y Formación",
            icon: "person.crop.circle.fill",
            colorHex: "64D2FF",
            keywords: ["pasaporte", "cedula", "identidad", "licencia", "firma", "cv", "curriculum", "resume", "portfolio", "viaje", "familia", "casa", "salud", "medico", "libro", "book", "epub", "curso", "universidad", "diploma", "certificado", "clase", "tarea", "lectura"],
            extensions: ["epub", "mobi", "azw3", "cbz"],
            subtopics: [
                "Identidad y Documentos",
                "Hoja de Vida",
                "Salud",
                "Estudios y Cursos",
                "Libros y Lectura",
                "Viajes y Fotos",
                "Notas y Correspondencia",
                "Notas de Voz"
            ]
        ),
        CategoryItem(
            name: "Recursos y Archivo",
            icon: "archivebox.fill",
            colorHex: "AC8E68",
            keywords: ["captura", "screenshot", "screenrecording", "pantalla", "grabacion", "img", "photo", "imagen", "foto", "video", "audio", "musica", "fondo", "wallpaper", "installer", "setup", "dmg", "pkg", "backup", "zip"],
            extensions: ["png", "jpg", "jpeg", "heic", "webp", "avif", "gif", "mp4", "mov", "mp3", "wav", "m4a", "dmg", "pkg", "zip", "tar", "gz", "7z", "rar", "txt", "md"],
            subtopics: [
                "Capturas de Pantalla",
                "Grabaciones de Pantalla",
                "Fotos",
                "Videos",
                "Música y Audio",
                "Instaladores",
                "Comprimidos y Respaldos"
            ]
        )
    ]

    /// Lo que la IA sabe de ti. Se escribe en Ajustes → Inteligencia.
    static let userContext = ""

    static let gcsRcloneRemote = ""
    static let gcsBucketURI = ""
    /// Disco externo preferido como destino si está conectado.
    static let externalDrive: String? = nil
}

// MARK: - Clasificador (HybridClassifier.swift)

extension Profile {
    static let subtopicAliases: [String: [String]] = [:]
    /// Ejemplos para la IA de nombres que el dictado suele oír mal.
    static var voiceNameExamples: String {
        L10n.t(" (e.g. 'or devo'=Ordivo)", " (por ejemplo: 'por divo'=Ordivo)")
    }
    /// Ejemplos para la IA de documentos que mandan sobre la carpeta de origen.
    static var aiDocumentExamples: String {
        L10n.t("(e.g. a diploma, exam, medical prescription, bank statement, or tax filing)", "(ej: un diploma, un examen, una fórmula médica o un documento bancario o de impuestos)")
    }
}

extension HybridClassifier {
    func detectParentPillarHint(parentPath: String) -> (pillarKey: String, label: String)? { nil }

    /// Un tipo de documento reconocido pertenece a Personal o a Finanzas, esté donde esté.
    func detectOwnFileStrongPillar(features: FileFeatures) -> (pillarKey: String, label: String)? {
        guard let type = features.documentType else { return nil }
        switch type {
        case .identityDocument, .diplomaCertificate, .resumeCV, .medicalRecord, .academicWork:
            return ("personal", type.displayName)
        case .paymentReceipt, .cuentaDeCobro, .electronicInvoice, .taxDIAN, .bankStatement,
             .insurancePolicy, .financialTemplate, .contractLegal:
            return ("finanzas", type.displayName)
        }
    }

    func profileSubtopicRoute(features: FileFeatures, candidates: [String], catLower: String, foldedName: String,
                              tokenSet: Set<String>, contentSet: Set<String>, allSemanticText: String) -> String? { nil }

    func profileSkipsSubtopic(features: FileFeatures, foldedSub: String, catLower: String, foldedName: String,
                              tokenSet: Set<String>, allSemanticText: String, isSpreadsheetFile: Bool,
                              isAudioFile: Bool, hasConfirmedSubtopic: Bool) -> Bool { false }

    func profilePriorBoost(features: FileFeatures,
                           pillars: (dev: Bool, business: Bool, client: Bool, finance: Bool, personal: Bool),
                           tokenSet: Set<String>, foldedName: String, foldedParent: String,
                           combinedSearchText: String, score: inout Double, reasons: inout [String]) {
        guard let strong = detectOwnFileStrongPillar(features: features) else { return }
        if (strong.pillarKey == "personal" && pillars.personal) || (strong.pillarKey == "finanzas" && pillars.finance) {
            score += features.documentType != nil ? 22.0 : 14.5
            reasons.insert(L10n.t("Type: \(strong.label)", "Tipo: \(strong.label)"), at: 0)
        }
    }
}

// MARK: - Documentos (DocumentAnalysis.swift)

extension ReviewedTopic {
    var category: String {
        switch self {
        case .client: return L10n.t("Clients", "Clientes")
        case .exogenous, .supplier, .templates, .legal, .payment, .invoice, .insurance, .tax, .bank:
            return L10n.t("Finance & Legal", "Finanzas y Legal")
        case .business: return L10n.t("Work & Business", "Trabajo y Negocios")
        default: return L10n.t("Personal & Learning", "Personal y Formación")
        }
    }
    var path: String {
        switch self {
        case .client: return L10n.t("Proposals & Quotes", "Propuestas y Cotizaciones")
        case .exogenous, .tax: return L10n.t("Taxes", "Impuestos")
        case .supplier, .templates: return L10n.t("Templates & Budgets", "Plantillas y Presupuestos")
        case .legal: return L10n.t("Contracts & Legal", "Contratos y Legal")
        case .payment: return L10n.t("Payments & Receipts", "Pagos y Comprobantes")
        case .invoice: return L10n.t("Invoices & Billing", "Facturas y Cuentas de Cobro")
        case .insurance: return L10n.t("Insurance & Forms", "Seguros y Trámites")
        case .bank: return L10n.t("Banks & Statements", "Bancos y Extractos")
        case .business: return L10n.t("Company Documents", "Documentos de Empresa")
        case .identity: return L10n.t("Identity & Documents", "Identidad y Documentos")
        case .cv: return L10n.t("Resume & CV", "Hoja de Vida")
        case .book: return L10n.t("Books & Reading", "Libros y Lectura")
        case .medical: return L10n.t("Health", "Salud")
        case .notes, .personal: return L10n.t("Notes & Correspondence", "Notas y Correspondencia")
        case .travel: return L10n.t("Travel & Photos", "Viajes y Fotos")
        case .diploma, .course, .finance, .stats, .trade, .management, .economics, .psychology, .university:
            return L10n.t("Studies & Courses", "Estudios y Cursos")
        }
    }
}

extension FileFeatures {
    /// Rutas a mano para una carpeta de documentos sin clasificar. El perfil genérico no tiene.
    var inboxRoute: (category: String, path: String, score: Double, reason: String)? { nil }
}

extension DeepDocumentClue {
    var route: (category: String, path: String, score: Double, reason: String)? {
        let personal = L10n.t("Personal & Learning", "Personal y Formación")
        let finance = L10n.t("Finance & Legal", "Finanzas y Legal")
        let books = L10n.t("Books & Reading", "Libros y Lectura")
        let study = L10n.t("Studies & Courses", "Estudios y Cursos")
        switch self {
        case .publication: return (personal, books, 0.76, L10n.t("Reading · Publication structure & credits", "Lectura · Estructura y créditos de publicación"))
        case .article: return (personal, books, 0.73, L10n.t("Reading · Article with references", "Lectura · Artículo con referencias y datos de publicación"))
        case .uncertainReading: return (personal, books, 0.58, L10n.t("Possible publication · Missing clear credits", "Posible publicación · Faltan créditos concluyentes"))
        case .course: return (personal, study, 0.74, L10n.t("Learning · Course syllabus or prompt", "Formación · Programa o consigna de clase"))
        case .englishLesson: return (personal, study, 0.74, L10n.t("Learning · English exercises", "Formación · Ejercicios de inglés"))
        case .financeExercise: return (personal, study, 0.74, L10n.t("Finance exercise · Prompt & calculations", "Ejercicio financiero · Consigna y cálculos"))
        case .statisticsExercise: return (personal, study, 0.73, L10n.t("Statistics · Prompt & variables", "Estadística · Consigna y variables"))
        case .correspondence: return (personal, L10n.t("Notes & Correspondence", "Notas y Correspondencia"), 0.56, L10n.t("Correspondence · Confirm subject & recipient", "Correspondencia · Confirmar asunto y destinatario"))
        case .medical: return (personal, L10n.t("Health", "Salud"), 0.56, L10n.t("Possible medical record · Confirm owner", "Posible informe clínico · Confirmar titular"))
        case .legal: return (finance, L10n.t("Contracts & Legal", "Contratos y Legal"), 0.57, L10n.t("Legal document · Confirm parties", "Documento jurídico · Confirmar partes"))
        case .tax: return (finance, L10n.t("Taxes", "Impuestos"), 0.56, L10n.t("Tax document · Confirm owner", "Documento tributario · Confirmar titular"))
        case .transaction: return (finance, L10n.t("Payments & Receipts", "Pagos y Comprobantes"), 0.59, L10n.t("Payment receipt · Confirm owner", "Comprobante · Confirmar titular"))
        case .personalBudget: return (finance, L10n.t("Templates & Budgets", "Plantillas y Presupuestos"), 0.56, L10n.t("Household budget · Review destination", "Presupuesto doméstico · Revisar destino"))
        case .namedInitiative, .productCost, .project, .noneFound: return nil
        }
    }

    /// Proyectos propios nombrados en el documento. El perfil genérico no conoce ninguno.
    static func profileClue(words: Set<String>, normalized: String, ext: String) -> Self? { nil }
}

// MARK: - Lectura de archivos (FeatureExtractor.swift)

extension Profile {
    /// Carpetas propias que no dicen nada del archivo (además del usuario de macOS).
    static let ignoredFolderNames: [String] = []
    /// Palabras sueltas que marcan un trabajo académico.
    static let academicTokens: Set<String> = []
    static let excelAcademicPhrases: [String] = [
        "escuela de administracion de empresas", "facultad de ciencias economicas",
        "formulacion y evaluacion de proyectos", "quiz ", " quiz", "taller:", "parcial ",
        "flujo de caja libre", "wacc", "tirm", "caue"
    ]
    static let academicPhrases: [String] = [
        "escuela de administracion de empresas", "facultad de ciencias economicas",
        "trabajo fin de master", "parcial ", "asignatura:", "formulacion y evaluacion de proyectos",
        "quiz ", "taller:", "flujo de caja libre", "wacc", "tirm", "caue"
    ]
}

// MARK: - Nombres, dictado y auditoría (SmartRenamer, VoiceClassifier, FolderAuditorService)

extension Profile {
    /// Siglas que se dejan en mayúsculas en los nombres sugeridos.
    static let acronyms: [String] = []
    /// El nombre del usuario no se usa como palabra descriptiva en nombres sugeridos.
    static let ownerNameTokens: [String] = NSFullUserName()
        .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current).lowercased()
        .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { $0.count >= 3 }
    /// Personas cuyo nombre se añade al nombre sugerido de una fórmula médica.
    static let namingPeople: [String] = []
    /// Empresas propias: un archivo de una no debe estar en la carpeta de otra.
    static let ventures: [String] = []

    /// Nombre sugerido para trabajos de una universidad concreta.
    static func schoolNameWords(contentSet: Set<String>, features: FileFeatures) -> [String]? { nil }

    /// Nombres propios y términos que el dictado debe reconocer.
    static var speechTerms: [String] {
        if L10n.isSpanish {
            return [
                "Ordivo", "PDF", "DIAN", "RUT", "SOAT", "Nequi", "Daviplata", "Bancolombia",
                "Google Drive", "iCloud", "GitHub", "n8n", "MCP", "Ollama"
            ]
        }
        return [
            "Ordivo", "PDF", "Invoice", "Receipt", "Tax", "Contract",
            "Google Drive", "iCloud", "GitHub", "n8n", "MCP", "Ollama"
        ]
    }

    /// Correcciones de lo que el dictado suele oír mal.
    static let speechCorrections: [(pattern: String, replacement: String)] = [
        (#"\b(por divo|gordivo|ordigo|ordibo|or divo|or devo)\b"#, "Ordivo"),
        (#"\b(ene ocho ene|n 8 n|en ocho en|n8n)\b"#, "n8n"),
        (#"\b(dían|dián|la dian)\b"#, "DIAN")
    ]
}

// MARK: - Carpetas de origen en Organizar Existentes (MainWindowView.swift)

extension Profile {
    /// Solo se muestran las que existen en este Mac.
    static func sourcePresets(home: String) -> [(String, String, String)] {
        let cloud = "\(home)/Library/CloudStorage"
        let drive = ((try? FileManager.default.contentsOfDirectory(atPath: cloud)) ?? [])
            .filter { $0.hasPrefix("GoogleDrive-") }.sorted()
            .flatMap { ["\(cloud)/\($0)/My Drive", "\(cloud)/\($0)/Mi unidad"] }
            .first { FileManager.default.fileExists(atPath: $0) }
        return [
            (L10n.t("Downloads", "Descargas"), "arrow.down.circle", "\(home)/Downloads"),
            (L10n.t("iCloud Downloads", "iCloud Descargas"), "icloud", "\(home)/Library/Mobile Documents/com~apple~CloudDocs/Downloads"),
            ("Google Drive", "externaldrive.badge.icloud", drive ?? "\(cloud)/GoogleDrive"),
            (L10n.t("Documents", "Documentos"), "doc.on.doc", "\(home)/Documents"),
            (L10n.t("Desktop", "Escritorio"), "menubar.dock.rectangle", "\(home)/Desktop")
        ]
    }
}
