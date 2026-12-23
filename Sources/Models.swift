import Foundation

struct CategoryItem: Identifiable, Codable, Hashable {
    var id: String { name }
    var name: String
    var icon: String
    var colorHex: String
    var keywords: [String]
    var extensions: [String]
    var subtopics: [String]

    init(
        name: String,
        icon: String,
        colorHex: String,
        keywords: [String],
        extensions: [String],
        subtopics: [String] = []
    ) {
        self.name = name
        self.icon = icon
        self.colorHex = colorHex
        self.keywords = keywords
        self.extensions = extensions
        self.subtopics = subtopics
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        icon = try c.decode(String.self, forKey: .icon)
        colorHex = try c.decode(String.self, forKey: .colorHex)
        keywords = try c.decode([String].self, forKey: .keywords)
        extensions = try c.decode([String].self, forKey: .extensions)
        subtopics = try c.decodeIfPresent([String].self, forKey: .subtopics)
            ?? CategoryItem.defaultSubtopics(for: name)
    }

    static func defaultSubtopics(for categoryName: String) -> [String] {
        defaults.first(where: { $0.name == categoryName })?.subtopics ?? []
    }

    static var defaults: [CategoryItem] { Profile.categories }
}

enum DocumentType: String, Codable, Hashable, CaseIterable {
    case identityDocument = "identity_document"
    case paymentReceipt = "payment_receipt"
    case cuentaDeCobro = "cuenta_de_cobro"
    case electronicInvoice = "electronic_invoice"
    case taxDIAN = "tax_dian"
    case bankStatement = "bank_statement"
    case contractLegal = "contract_legal"
    case insurancePolicy = "insurance_policy"
    case diplomaCertificate = "diploma_certificate"
    case resumeCV = "resume_cv"
    case medicalRecord = "medical_record"
    case academicWork = "academic_work"
    case financialTemplate = "financial_template"

    var shortBadge: String {
        switch self {
        case .identityDocument: return L10n.t("🪪 Identity", "🪪 Identidad")
        case .paymentReceipt: return L10n.t("💳 Receipt", "💳 Comprobante")
        case .cuentaDeCobro: return L10n.t("🧾 Payment Request", "🧾 Cuenta de Cobro")
        case .electronicInvoice: return L10n.t("📑 Invoice", "📑 Factura")
        case .taxDIAN: return L10n.t("🏛️ Tax / DIAN", "🏛️ DIAN / RUT")
        case .bankStatement: return L10n.t("🏦 Bank", "🏦 Bancario")
        case .contractLegal: return L10n.t("⚖️ Contract", "⚖️ Contrato")
        case .insurancePolicy: return L10n.t("🛡️ Policy", "🛡️ Póliza")
        case .diplomaCertificate: return L10n.t("🎓 Diploma/Cert.", "🎓 Diploma/Cert.")
        case .resumeCV: return L10n.t("👤 Resume / CV", "👤 Hoja de Vida")
        case .medicalRecord: return L10n.t("🏥 Medical", "🏥 Salud")
        case .academicWork: return L10n.t("📚 Academic", "📚 Académico")
        case .financialTemplate: return L10n.t("📊 Financial Sheet", "📊 Plantilla Fin.")
        }
    }

    var displayName: String {
        switch self {
        case .identityDocument: return L10n.t("Identity Document (ID/Passport/License)", "Documento de Identidad (Cédula/Pasaporte/Licencia)")
        case .paymentReceipt: return L10n.t("Payment Receipt / Transaction", "Comprobante de Pago / Transacción")
        case .cuentaDeCobro: return L10n.t("Payment Request / Invoice", "Cuenta de Cobro")
        case .electronicInvoice: return L10n.t("Electronic Invoice / Sale", "Factura Electrónica / Venta")
        case .taxDIAN: return L10n.t("Tax Filing / DIAN / RUT", "Documento Tributario DIAN / RUT")
        case .bankStatement: return L10n.t("Bank Statement or Certificate", "Extracto o Certificado Bancario")
        case .contractLegal: return L10n.t("Contract, Agreement or Legal Doc", "Contrato, Acta o Documento Legal")
        case .insurancePolicy: return L10n.t("Insurance Policy or Vehicle Filing", "Póliza, Seguro o Trámite (SOAT/SIMIT)")
        case .diplomaCertificate: return L10n.t("Diploma or Certificate", "Diploma, Certificado o Prueba Saber Pro")
        case .resumeCV: return L10n.t("Resume / Curriculum Vitae", "Hoja de Vida / Currículum")
        case .medicalRecord: return L10n.t("Medical Prescription or Record", "Fórmula Médica o Historia Clínica")
        case .academicWork: return L10n.t("Academic Paper, Quiz or Coursework", "Trabajo, Quiz o Material Académico")
        case .financialTemplate: return L10n.t("Financial Template or Spreadsheet", "Plantilla o Modelo Financiero (Excel)")
        }
    }

    var tintHex: String {
        switch self {
        case .identityDocument: return "38BDF8"
        case .paymentReceipt: return "34D399"
        case .cuentaDeCobro: return "FBBF24"
        case .electronicInvoice: return "22C55E"
        case .taxDIAN: return "10B981"
        case .bankStatement: return "14B8A6"
        case .contractLegal: return "A78BFA"
        case .insurancePolicy: return "FB923C"
        case .diplomaCertificate: return "60A5FA"
        case .resumeCV: return "818CF8"
        case .medicalRecord: return "F472B6"
        case .academicWork: return "7C5CFF"
        case .financialTemplate: return "06B6D4"
        }
    }
}

enum PhotoSceneContext: String, Codable, Hashable, CaseIterable {
    case peoplePortrait = "people_portrait"
    case groupEvent = "group_event"
    case travelLandscape = "travel_landscape"
    case foodDining = "food_dining"
    case petAnimal = "pet_animal"
    case documentReceipt = "document_receipt"
    case screenshotUI = "screenshot_ui"
    case productDesign = "product_design"

    var shortBadge: String {
        switch self {
        case .peoplePortrait: return L10n.t("👤 Portrait", "👤 Retrato")
        case .groupEvent: return L10n.t("👥 Group/Event", "👥 Grupo/Evento")
        case .travelLandscape: return L10n.t("✈️ Travel/Scene", "✈️ Viaje/Paisaje")
        case .foodDining: return L10n.t("🍽️ Food", "🍽️ Comida")
        case .petAnimal: return L10n.t("🐾 Pet", "🐾 Mascota")
        case .documentReceipt: return L10n.t("📄 Doc Photo", "📄 Doc. Foto")
        case .screenshotUI: return L10n.t("📱 Screenshot", "📱 Captura")
        case .productDesign: return L10n.t("🎨 Design", "🎨 Diseño")
        }
    }

    var displayName: String {
        switch self {
        case .peoplePortrait: return L10n.t("Portrait / Person", "Retrato / Persona")
        case .groupEvent: return L10n.t("Group Photo / Event", "Foto Grupal / Evento")
        case .travelLandscape: return L10n.t("Travel, Landscape or Architecture", "Viaje, Paisaje o Arquitectura")
        case .foodDining: return L10n.t("Food, Café or Restaurant", "Comida, Café o Restaurante")
        case .petAnimal: return L10n.t("Pet or Animal", "Mascota o Animal")
        case .documentReceipt: return L10n.t("Photographed Document or Receipt", "Documento o Recibo Fotografiado")
        case .screenshotUI: return L10n.t("Screenshot / UI", "Captura de Pantalla / Interfaz")
        case .productDesign: return L10n.t("Design, Product or Logo", "Diseño, Producto o Logotipo")
        }
    }

    var tintHex: String {
        switch self {
        case .peoplePortrait: return "EC4899"
        case .groupEvent: return "F472B6"
        case .travelLandscape: return "38BDF8"
        case .foodDining: return "F59E0B"
        case .petAnimal: return "A3E635"
        case .documentReceipt: return "34D399"
        case .screenshotUI: return "94A3B8"
        case .productDesign: return "A78BFA"
        }
    }
}

struct FileFeatures: Codable, Hashable {
    var filename: String
    var fileExtension: String
    var isDirectory: Bool
    var fileSize: Int64
    var sourceDomain: String?
    var tokens: [String]
    var contentTokens: [String]
    var devSignals: [String]
    var utiGroup: String
    var faceCount: Int = 0
    var visionLabels: [String] = []
    var parentPath: String = ""
    var parentTokens: [String] = []
    var dianCompany: String? = nil
    var deepClue: DeepDocumentClue? = nil
    var reviewedTopic: ReviewedTopic? = nil
    var documentHeading: String? = nil
    var documentType: DocumentType? = nil
    var recognizedPeople: [String] = []
    var photoScene: PhotoSceneContext? = nil
    var hasGPSLocation: Bool = false

    init(
        filename: String,
        fileExtension: String,
        isDirectory: Bool,
        fileSize: Int64,
        sourceDomain: String?,
        tokens: [String],
        contentTokens: [String],
        devSignals: [String],
        utiGroup: String,
        faceCount: Int = 0,
        visionLabels: [String] = [],
        parentPath: String = "",
        parentTokens: [String] = [],
        documentType: DocumentType? = nil,
        recognizedPeople: [String] = [],
        photoScene: PhotoSceneContext? = nil,
        hasGPSLocation: Bool = false
    ) {
        self.filename = filename
        self.fileExtension = fileExtension
        self.isDirectory = isDirectory
        self.fileSize = fileSize
        self.sourceDomain = sourceDomain
        self.tokens = tokens
        self.contentTokens = contentTokens
        self.devSignals = devSignals
        self.utiGroup = utiGroup
        self.faceCount = faceCount
        self.visionLabels = visionLabels
        self.parentPath = parentPath
        self.parentTokens = parentTokens
        self.documentType = documentType
        self.recognizedPeople = recognizedPeople
        self.photoScene = photoScene
        self.hasGPSLocation = hasGPSLocation
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        filename = try c.decode(String.self, forKey: .filename)
        fileExtension = try c.decodeIfPresent(String.self, forKey: .fileExtension) ?? ""
        isDirectory = try c.decodeIfPresent(Bool.self, forKey: .isDirectory) ?? false
        fileSize = try c.decodeIfPresent(Int64.self, forKey: .fileSize) ?? 0
        sourceDomain = try c.decodeIfPresent(String.self, forKey: .sourceDomain)
        tokens = try c.decodeIfPresent([String].self, forKey: .tokens) ?? []
        contentTokens = try c.decodeIfPresent([String].self, forKey: .contentTokens) ?? []
        devSignals = try c.decodeIfPresent([String].self, forKey: .devSignals) ?? []
        utiGroup = try c.decodeIfPresent(String.self, forKey: .utiGroup) ?? "other"
        faceCount = try c.decodeIfPresent(Int.self, forKey: .faceCount) ?? 0
        visionLabels = try c.decodeIfPresent([String].self, forKey: .visionLabels) ?? []
        parentPath = try c.decodeIfPresent(String.self, forKey: .parentPath) ?? ""
        parentTokens = try c.decodeIfPresent([String].self, forKey: .parentTokens) ?? []
        dianCompany = try c.decodeIfPresent(String.self, forKey: .dianCompany)
        deepClue = try c.decodeIfPresent(DeepDocumentClue.self, forKey: .deepClue)
        documentHeading = try c.decodeIfPresent(String.self, forKey: .documentHeading)
        documentType = try c.decodeIfPresent(DocumentType.self, forKey: .documentType)
        recognizedPeople = try c.decodeIfPresent([String].self, forKey: .recognizedPeople) ?? []
        photoScene = try c.decodeIfPresent(PhotoSceneContext.self, forKey: .photoScene)
        hasGPSLocation = try c.decodeIfPresent(Bool.self, forKey: .hasGPSLocation) ?? false
    }

    var allWeightedFeatures: [(String, Double)] {
        var result: [(String, Double)] = []
        if let docType = documentType {
            result.append(("doctype:\(docType.rawValue)", 3.8))
        }
        for person in recognizedPeople {
            result.append(("person:\(person.lowercased())", 4.2))
        }
        if let scene = photoScene {
            result.append(("scene:\(scene.rawValue)", 2.8))
        }
        if !fileExtension.isEmpty {
            result.append(("ext:\(fileExtension)", 2.2))
        }
        result.append(("group:\(utiGroup)", 1.3))
        if isDirectory {
            result.append(("kind:directory", 1.5))
        }
        if let domain = sourceDomain, !domain.isEmpty {
            result.append(("domain:\(domain)", 3.2))
        }
        for sig in devSignals {
            result.append(("dev:\(sig)", 2.8))
        }
        for ptok in parentTokens.prefix(12) {
            result.append(("dir:\(ptok)", 2.6))
        }
        if faceCount == 1 {
            result.append(("vision:face_single", 2.4))
            result.append(("vision:has_face", 2.0))
        } else if faceCount > 1 {
            result.append(("vision:face_group", 2.6))
            result.append(("vision:has_face", 2.0))
        }
        for lbl in visionLabels.prefix(6) {
            result.append(("vision:\(lbl)", 1.9))
        }
        for tok in tokens {
            result.append(("name:\(tok)", 2.0))
        }
        // Add bigrams from filename tokens for phrase recognition
        if tokens.count >= 2 {
            for i in 0..<(tokens.count - 1) {
                result.append(("bi:\(tokens[i])_\(tokens[i+1])", 1.6))
            }
        }
        for tok in contentTokens.prefix(25) {
            result.append(("txt:\(tok)", 0.95))
        }
        return result
    }
}

struct PredictionResult: Codable, Hashable {
    var category: String
    var subtopic: String? = nil
    var suggestedFilename: String? = nil
    var confidence: Double // 0.0 ... 1.0
    var source: PredictionSource
    var reasons: [String]
    var topCandidates: [CandidateScore]
    var supportingExamples: Int
    var conflictNote: String? = nil

    struct CandidateScore: Codable, Hashable, Identifiable {
        var id: String { category }
        var category: String
        var score: Double
    }
}

enum PredictionSource: String, Codable {
    case explicitRule = "Regla aprendida"
    case localML = "ML Local"
    case hybridAI = "IA + ML"
    case prior = "Heurística inicial"
}

struct ExplicitRule: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var matchType: RuleMatchType
    var pattern: String
    var targetCategory: String
    var targetSubtopic: String? = nil
    var createdAt: Date = Date()
    var hitCount: Int = 0

    enum RuleMatchType: String, Codable, CaseIterable {
        case domain = "Dominio web"
        case keyword = "Palabra en nombre"
        case fileExtension = "Extensión"

        var localizedName: String {
            switch self {
            case .domain: return L10n.t("Web domain", "Dominio web")
            case .keyword: return L10n.t("Filename keyword", "Palabra en nombre")
            case .fileExtension: return L10n.t("File extension", "Extensión")
            }
        }
    }
}

struct TrainingSample: Identifiable, Codable {
    var decisionID: UUID? = nil
    var id: UUID = UUID()
    var filename: String
    var category: String
    var subtopic: String? = nil
    var features: FileFeatures
    var timestamp: Date = Date()
    var fromAI: Bool = false
}

struct MoveRecord: Identifiable, Codable {
    static let historyLimit = 5000
    var id: UUID = UUID()
    var filename: String
    var renamedTo: String? = nil
    var sourcePath: String
    var destinationPath: String
    var category: String
    var subtopic: String? = nil
    var timestamp: Date = Date()
    var wasAutoMoved: Bool
    var wasStaged: Bool
    var undone: Bool = false
    var fileSize: Int64 = 0
    var wasDeduplicated: Bool = false
    /// For a deduplicated file from Google Drive or another cloud folder that refused the macOS Trash:
    /// the service whose own trash holds the original. Undo cannot take it out of there.
    var originalInCloudTrash: String? = nil
    /// Set when the file went to the Trash because it was no longer needed. `destinationPath` is its place there.
    var discardReason: String? = nil
    /// Who the file in the Trash is (TrashBin.identity): undo never brings back another one with the same name.
    var discardIdentity: String? = nil

    init(
        id: UUID = UUID(),
        filename: String,
        renamedTo: String? = nil,
        sourcePath: String,
        destinationPath: String,
        category: String,
        subtopic: String? = nil,
        timestamp: Date = Date(),
        wasAutoMoved: Bool,
        wasStaged: Bool,
        undone: Bool = false,
        fileSize: Int64 = 0,
        wasDeduplicated: Bool = false,
        originalInCloudTrash: String? = nil
    ) {
        self.id = id
        self.filename = filename
        self.renamedTo = renamedTo
        self.sourcePath = sourcePath
        self.destinationPath = destinationPath
        self.category = category
        self.subtopic = subtopic
        self.timestamp = timestamp
        self.wasAutoMoved = wasAutoMoved
        self.wasStaged = wasStaged
        self.undone = undone
        self.fileSize = fileSize
        self.wasDeduplicated = wasDeduplicated
        self.originalInCloudTrash = originalInCloudTrash
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        filename = try c.decode(String.self, forKey: .filename)
        renamedTo = try c.decodeIfPresent(String.self, forKey: .renamedTo)
        sourcePath = try c.decode(String.self, forKey: .sourcePath)
        destinationPath = try c.decode(String.self, forKey: .destinationPath)
        category = try c.decode(String.self, forKey: .category)
        subtopic = try c.decodeIfPresent(String.self, forKey: .subtopic)
        timestamp = try c.decodeIfPresent(Date.self, forKey: .timestamp) ?? Date()
        wasAutoMoved = try c.decodeIfPresent(Bool.self, forKey: .wasAutoMoved) ?? false
        wasStaged = try c.decodeIfPresent(Bool.self, forKey: .wasStaged) ?? false
        undone = try c.decodeIfPresent(Bool.self, forKey: .undone) ?? false
        fileSize = try c.decodeIfPresent(Int64.self, forKey: .fileSize) ?? 0
        wasDeduplicated = try c.decodeIfPresent(Bool.self, forKey: .wasDeduplicated) ?? false
        originalInCloudTrash = try c.decodeIfPresent(String.self, forKey: .originalInCloudTrash)
        discardReason = try c.decodeIfPresent(String.self, forKey: .discardReason)
        discardIdentity = try c.decodeIfPresent(String.self, forKey: .discardIdentity)
    }
}

struct StagedItem: Identifiable, Codable {
    var id: UUID = UUID()
    var filename: String
    var renamedTo: String? = nil
    var stagedPath: String
    var originalDownloadsPath: String
    var targetCategory: String
    var targetSubtopic: String? = nil
    var desiredRootPath: String
    var timestamp: Date = Date()
}

enum AIProvider: String, Codable, CaseIterable {
    case none = "Desactivado (Solo ML Local)"
    case ollama = "Ollama Local / Remoto (0 tokens)"
    case ollamaCloud = "Ollama Cloud (Modelos grandes en la nube)"
    case gemini = "Google Gemini API"

    var localizedName: String {
        switch self {
        case .none: return L10n.t("Off (Local ML Only)", "Desactivado (Solo ML Local)")
        case .ollama: return L10n.t("Ollama Local / Remote (0 tokens)", "Ollama Local / Remoto (0 tokens)")
        case .ollamaCloud: return L10n.t("Ollama Cloud (Large cloud models)", "Ollama Cloud (Modelos grandes en la nube)")
        case .gemini: return "Google Gemini API"
        }
    }

    init(from decoder: Decoder) throws {
        let raw = (try? decoder.singleValueContainer().decode(String.self)) ?? ""
        if let exact = AIProvider(rawValue: raw) {
            self = exact
            return
        }
        let low = raw.lowercased()
        if low.contains("cloud") {
            self = .ollamaCloud
        } else if low.contains("ollama") {
            self = .ollama
        } else if low.contains("gemini") {
            self = .gemini
        } else {
            self = .none
        }
    }
}

enum CloudBackupProvider: String, Codable, CaseIterable {
    case none = "Sin respaldo en la nube"
    case localCloudFolder = "Carpeta sincronizada (Google Drive / iCloud)"
    case rcloneGCS = "Google Cloud Storage (vía rclone)"
    case gcloudStorage = "Google Cloud Storage (vía gcloud CLI)"

    init(from decoder: Decoder) throws {
        let raw = (try? decoder.singleValueContainer().decode(String.self)) ?? ""
        self = CloudBackupProvider(rawValue: raw) ?? .localCloudFolder
    }
}

struct AppSettings: Codable {
    /// False only on a fresh install until the first-launch window is completed.
    var hasCompletedSetup: Bool = false
    var appLanguage: AppLanguage = .system
    var watchFolderPath: String
    var destinationRootPath: String
    var autoMoveEnabled: Bool = true
    var autoMoveConfidenceThreshold: Double = 0.84
    var minExamplesForAutoMove: Int = 2
    var popupAutoDismissSeconds: Int = 18
    var launchAtLogin: Bool = false

    // Smart Auto-Renaming & SHA-256 Deduplication
    var smartRenameEnabled: Bool = true
    var renameOnlyMessyNames: Bool = true
    var renameStyle: RenameStyle = .dateUnderscore
    var deduplicateBySHA256: Bool = true
    var mcpReadOnlyMode: Bool = false

    // Hybrid AI & Personal Context
    var aiProvider: AIProvider = .ollama
    var aiAutoAssistBelowConfidence: Bool = true
    var aiConfidenceThreshold: Double = 0.62
    var aiBatchLimit: Int = 0 // 0 = Sin límite (procesa todos automáticamente por tandas)
    var ollamaBaseURL: String = "http://localhost:11434"
    var ollamaModel: String = "qwen2.5:3b"
    var ollamaCloudBaseURL: String = "https://ollama.com"
    var ollamaCloudUseLocalProxy: Bool = true
    var ollamaCloudModel: String = "qwen3-vl:235b-cloud"
    var ollamaAPIKey: String = ""
    var geminiAPIKey: String = ""
    var geminiModel: String = "gemini-2.5-flash"
    var userContext: String = Profile.userContext

    // Multi-Destination Redundant Cloud Backup (3-2-1 Strategy: Google Drive + iCloud + Google Cloud Storage simultaneously)
    var googleDriveSyncEnabled: Bool = true
    var googleDriveFolderPath: String = ""
    var iCloudSyncEnabled: Bool = true
    var iCloudFolderPath: String = ""
    var gcsSyncEnabled: Bool = false
    var gcsUseGcloudCLI: Bool = false
    var gcsRcloneRemote: String = Profile.gcsRcloneRemote
    var gcsBucketURI: String = Profile.gcsBucketURI
    var autoSyncCloudAfterOrganize: Bool = false
    var excludeDevBuildArtifactsOnCloud: Bool = true
    var iCloudExcludeHeavyMedia: Bool = true
    var cloudExcludedGitRepoRelativePaths: [String] = []
    var cloudWriteGitManifestStubs: Bool = true

    // Legacy compatibility fields
    var cloudProvider: CloudBackupProvider = .localCloudFolder
    var cloudMirrorFolderPath: String = ""

    var activeCloudDestinationCount: Int {
        (googleDriveSyncEnabled && !googleDriveFolderPath.isEmpty ? 1 : 0) +
        (iCloudSyncEnabled && !iCloudFolderPath.isEmpty ? 1 : 0) +
        (gcsSyncEnabled ? 1 : 0)
    }

    init(watchFolderPath: String, destinationRootPath: String) {
        self.watchFolderPath = watchFolderPath
        self.destinationRootPath = destinationRootPath
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let def = AppSettings.makeDefault()
        // Settings saved before this key existed belong to someone already using Ordivo.
        hasCompletedSetup = try c.decodeIfPresent(Bool.self, forKey: .hasCompletedSetup) ?? true
        appLanguage = try c.decodeIfPresent(AppLanguage.self, forKey: .appLanguage) ?? .system
        watchFolderPath = try c.decodeIfPresent(String.self, forKey: .watchFolderPath) ?? def.watchFolderPath
        destinationRootPath = try c.decodeIfPresent(String.self, forKey: .destinationRootPath) ?? def.destinationRootPath
        autoMoveEnabled = try c.decodeIfPresent(Bool.self, forKey: .autoMoveEnabled) ?? def.autoMoveEnabled
        autoMoveConfidenceThreshold = try c.decodeIfPresent(Double.self, forKey: .autoMoveConfidenceThreshold) ?? def.autoMoveConfidenceThreshold
        minExamplesForAutoMove = try c.decodeIfPresent(Int.self, forKey: .minExamplesForAutoMove) ?? def.minExamplesForAutoMove
        popupAutoDismissSeconds = try c.decodeIfPresent(Int.self, forKey: .popupAutoDismissSeconds) ?? def.popupAutoDismissSeconds
        launchAtLogin = try c.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? def.launchAtLogin
        smartRenameEnabled = try c.decodeIfPresent(Bool.self, forKey: .smartRenameEnabled) ?? def.smartRenameEnabled
        renameOnlyMessyNames = try c.decodeIfPresent(Bool.self, forKey: .renameOnlyMessyNames) ?? def.renameOnlyMessyNames
        renameStyle = try c.decodeIfPresent(RenameStyle.self, forKey: .renameStyle) ?? def.renameStyle
        deduplicateBySHA256 = try c.decodeIfPresent(Bool.self, forKey: .deduplicateBySHA256) ?? def.deduplicateBySHA256
        mcpReadOnlyMode = try c.decodeIfPresent(Bool.self, forKey: .mcpReadOnlyMode) ?? def.mcpReadOnlyMode
        aiProvider = try c.decodeIfPresent(AIProvider.self, forKey: .aiProvider) ?? def.aiProvider
        aiAutoAssistBelowConfidence = try c.decodeIfPresent(Bool.self, forKey: .aiAutoAssistBelowConfidence) ?? def.aiAutoAssistBelowConfidence
        aiConfidenceThreshold = try c.decodeIfPresent(Double.self, forKey: .aiConfidenceThreshold) ?? def.aiConfidenceThreshold
        aiBatchLimit = try c.decodeIfPresent(Int.self, forKey: .aiBatchLimit) ?? def.aiBatchLimit
        ollamaBaseURL = try c.decodeIfPresent(String.self, forKey: .ollamaBaseURL) ?? def.ollamaBaseURL
        ollamaModel = try c.decodeIfPresent(String.self, forKey: .ollamaModel) ?? def.ollamaModel
        ollamaCloudBaseURL = try c.decodeIfPresent(String.self, forKey: .ollamaCloudBaseURL) ?? def.ollamaCloudBaseURL
        ollamaCloudUseLocalProxy = try c.decodeIfPresent(Bool.self, forKey: .ollamaCloudUseLocalProxy) ?? def.ollamaCloudUseLocalProxy
        ollamaCloudModel = try c.decodeIfPresent(String.self, forKey: .ollamaCloudModel) ?? def.ollamaCloudModel
        ollamaAPIKey = try c.decodeIfPresent(String.self, forKey: .ollamaAPIKey) ?? def.ollamaAPIKey
        geminiAPIKey = try c.decodeIfPresent(String.self, forKey: .geminiAPIKey) ?? def.geminiAPIKey
        geminiModel = try c.decodeIfPresent(String.self, forKey: .geminiModel) ?? def.geminiModel
        userContext = try c.decodeIfPresent(String.self, forKey: .userContext) ?? def.userContext
        googleDriveSyncEnabled = try c.decodeIfPresent(Bool.self, forKey: .googleDriveSyncEnabled) ?? def.googleDriveSyncEnabled
        googleDriveFolderPath = try c.decodeIfPresent(String.self, forKey: .googleDriveFolderPath) ?? def.googleDriveFolderPath
        iCloudSyncEnabled = try c.decodeIfPresent(Bool.self, forKey: .iCloudSyncEnabled) ?? def.iCloudSyncEnabled
        iCloudFolderPath = try c.decodeIfPresent(String.self, forKey: .iCloudFolderPath) ?? def.iCloudFolderPath
        gcsSyncEnabled = try c.decodeIfPresent(Bool.self, forKey: .gcsSyncEnabled) ?? def.gcsSyncEnabled
        gcsUseGcloudCLI = try c.decodeIfPresent(Bool.self, forKey: .gcsUseGcloudCLI) ?? def.gcsUseGcloudCLI
        gcsRcloneRemote = try c.decodeIfPresent(String.self, forKey: .gcsRcloneRemote) ?? def.gcsRcloneRemote
        gcsBucketURI = try c.decodeIfPresent(String.self, forKey: .gcsBucketURI) ?? def.gcsBucketURI
        autoSyncCloudAfterOrganize = try c.decodeIfPresent(Bool.self, forKey: .autoSyncCloudAfterOrganize) ?? def.autoSyncCloudAfterOrganize
        excludeDevBuildArtifactsOnCloud = try c.decodeIfPresent(Bool.self, forKey: .excludeDevBuildArtifactsOnCloud) ?? def.excludeDevBuildArtifactsOnCloud
        iCloudExcludeHeavyMedia = try c.decodeIfPresent(Bool.self, forKey: .iCloudExcludeHeavyMedia) ?? def.iCloudExcludeHeavyMedia
        cloudExcludedGitRepoRelativePaths = try c.decodeIfPresent([String].self, forKey: .cloudExcludedGitRepoRelativePaths) ?? def.cloudExcludedGitRepoRelativePaths
        cloudWriteGitManifestStubs = try c.decodeIfPresent(Bool.self, forKey: .cloudWriteGitManifestStubs) ?? def.cloudWriteGitManifestStubs
        cloudProvider = try c.decodeIfPresent(CloudBackupProvider.self, forKey: .cloudProvider) ?? def.cloudProvider
        cloudMirrorFolderPath = try c.decodeIfPresent(String.self, forKey: .cloudMirrorFolderPath) ?? def.cloudMirrorFolderPath
    }

    static func makeDefault() -> AppSettings {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let downloads = "\(home)/Downloads"
        let folderName = L10n.isSpanish ? "Organizado" : "Organized"
        let backupName = L10n.isSpanish ? "Respaldo_Ordivo" : "Ordivo_Backup"
        let destRoot: String
        if let externalDrive = Profile.externalDrive, FileManager.default.fileExists(atPath: externalDrive) {
            destRoot = "\(externalDrive)/\(folderName)"
        } else {
            destRoot = "\(downloads)/\(folderName)"
        }

        // Auto-detect BOTH Google Drive and iCloud Drive for parallel redundant backup
        var gdrivePath = ""
        let cloudStorageDir = "\(home)/Library/CloudStorage"
        if let items = try? FileManager.default.contentsOfDirectory(atPath: cloudStorageDir),
           let gdrive = items.first(where: { $0.hasPrefix("GoogleDrive-") && !$0.contains("(") }) {
            let candidate = "\(cloudStorageDir)/\(gdrive)/My Drive/\(backupName)"
            let altCandidate = "\(cloudStorageDir)/\(gdrive)/Mi unidad/\(backupName)"
            if FileManager.default.fileExists(atPath: "\(cloudStorageDir)/\(gdrive)/Mi unidad") {
                gdrivePath = altCandidate
            } else {
                gdrivePath = candidate
            }
        }

        var icloudPath = ""
        let icloudRoot = "\(home)/Library/Mobile Documents/com~apple~CloudDocs"
        if FileManager.default.fileExists(atPath: icloudRoot) {
            icloudPath = "\(icloudRoot)/\(backupName)"
        }

        var s = AppSettings(
            watchFolderPath: downloads,
            destinationRootPath: destRoot
        )
        s.googleDriveFolderPath = gdrivePath
        s.googleDriveSyncEnabled = !gdrivePath.isEmpty
        s.iCloudFolderPath = icloudPath
        s.iCloudSyncEnabled = !icloudPath.isEmpty
        s.cloudMirrorFolderPath = gdrivePath.isEmpty ? icloudPath : gdrivePath
        return s
    }
}

struct BrainSnapshot: Codable {
    var processedDecisions: Set<UUID>? = nil
    var categories: [CategoryItem]
    var samples: [TrainingSample]
    var explicitRules: [ExplicitRule]
    var moveHistory: [MoveRecord]
    var stagedItems: [StagedItem]
    var totalAutoMoves: Int
    var totalAICalls: Int
    var totalUndos: Int
    var settings: AppSettings
}

/// Identity of brain.json on disk (see FileOrganizerService.brainStamp).
struct BrainStamp: Equatable {
    let inode: UInt64
    let size: Int64
    let seconds: Int
    let nanoseconds: Int
}

/// The parts of brain.json the MCP server can change while the app is open,
/// as they were the last time this process read or wrote the file.
struct BrainSyncBase {
    var moves: [UUID: Bool] = [:]   // record id -> undone
    var staged: Set<UUID> = []
    var subtopics: [String: Set<String>] = [:]
    var undos = 0

    init() {}

    init(_ snapshot: BrainSnapshot) {
        moves = Dictionary(snapshot.moveHistory.map { ($0.id, $0.undone) }, uniquingKeysWith: { $0 || $1 })
        staged = Set(snapshot.stagedItems.map(\.id))
        subtopics = Dictionary(snapshot.categories.map { ($0.name, Set($0.subtopics)) }, uniquingKeysWith: { $0.union($1) })
        undos = snapshot.totalUndos
    }
}

/// What another process added to brain.json since `base`: moves, undos, staged items and subtopics.
/// Everything else in the app's memory is newer and wins.
struct ExternalBrainChanges {
    var moves: [MoveRecord] = []
    var undoneMoves: Set<UUID> = []
    var staged: [StagedItem] = []
    var subtopics: [(category: String, subtopic: String)] = []
    var undos = 0

    var isEmpty: Bool {
        moves.isEmpty && undoneMoves.isEmpty && staged.isEmpty && subtopics.isEmpty && undos == 0
    }

    init(disk: BrainSnapshot, base: BrainSyncBase) {
        moves = disk.moveHistory.filter { base.moves[$0.id] == nil }
        undoneMoves = Set(disk.moveHistory.filter { $0.undone && base.moves[$0.id] == false }.map(\.id))
        staged = disk.stagedItems.filter { !base.staged.contains($0.id) }
        for category in disk.categories {
            let known = base.subtopics[category.name] ?? []
            for subtopic in category.subtopics where !known.contains(subtopic) {
                subtopics.append((category.name, subtopic))
            }
        }
        undos = max(0, disk.totalUndos - base.undos)
    }

    /// Adds the new records in date order and marks external undos. Keeps the history limit.
    func apply(history: inout [MoveRecord], staged items: inout [StagedItem]) {
        var present = Set(history.map(\.id))
        for record in moves where present.insert(record.id).inserted {
            let position = history.firstIndex { $0.timestamp <= record.timestamp } ?? history.endIndex
            history.insert(record, at: position)
        }
        for i in history.indices where undoneMoves.contains(history[i].id) {
            history[i].undone = true
        }
        if history.count > MoveRecord.historyLimit {
            history = Array(history.prefix(MoveRecord.historyLimit))
        }
        let stagedIDs = Set(items.map(\.id))
        items.append(contentsOf: staged.filter { !stagedIDs.contains($0.id) })
    }
}

struct PendingFileItem: Identifiable, Hashable {
    let id = UUID()
    let url: URL
    let filename: String
    let features: FileFeatures
    var prediction: PredictionResult
    var detectedAt: Date = Date()
}

enum BatchScanMode: String, CaseIterable, Identifiable {
    case shallow = "Solo nivel actual"
    case smartRecursive = "Profundo inteligente (protege repos)"
    case allFilesRecursive = "Todos los archivos anidados"

    var id: String { rawValue }

    var localizedName: String {
        switch self {
        case .shallow: return L10n.t("Current folder only", "Solo nivel actual")
        case .smartRecursive: return L10n.t("Smart deep scan (protects repos)", "Profundo inteligente (protege repos)")
        case .allFilesRecursive: return L10n.t("All nested files", "Todos los archivos anidados")
        }
    }
}

struct BatchTriageItem: Identifiable {
    let id = UUID()
    let url: URL
    let filename: String
    let relativeFolder: String
    let isDirectory: Bool
    let isDevProjectBundle: Bool
    let fileSize: Int64
    let modifiedDate: Date
    var features: FileFeatures
    var prediction: PredictionResult
    var selectedCategory: String
    var selectedSubtopic: String?
    var proposedFilename: String?
    var renameEnabled: Bool
    var isSelected: Bool
    var userOverridden: Bool = false
    var localPlan: LocalBatchPlan? = nil
    var audioReview: AudioReview? = nil
    var selectionRevision = 0
    var nameEdited = false
    var readingState: ReadingState = .metadata
    var pilotPrediction: PredictionResult? = nil
    var validated = false
}
