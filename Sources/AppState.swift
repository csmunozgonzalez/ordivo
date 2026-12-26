import Foundation
import SwiftUI
import AppKit

@MainActor
final class AppState: ObservableObject {
    @Published var categories: [CategoryItem] = []
    @Published var explicitRules: [ExplicitRule] = []
    @Published var moveHistory: [MoveRecord] = []
    @Published var stagedItems: [StagedItem] = []
    @Published var settings: AppSettings

    @Published var pendingQueue: [PendingFileItem] = []
    @Published var batchItems: [BatchTriageItem] = []
    @Published var batchSourcePath: String = ""
    @Published var batchScanMode: BatchScanMode = .smartRecursive
    @Published var preserveRelativeSubfolders: Bool = true
    @Published var batchScanTruncatedNote: String = ""
    @Published var documentProgress = ""
    @Published var readingDocuments = false
    @Published var pilotURLs: Set<URL> = []
    private var scanGeneration = UUID()
    private var selectionTouched = false
    private let documentCache: URL?
    private var documentTask: Task<Void, Never>?
    @Published var isScanningBatch: Bool = false
    @Published var isOrganizingBatch: Bool = false
    @Published var batchMoveCancelRequested: Bool = false
    @Published var batchMoveCurrentIndex: Int = 0
    @Published var batchMoveTotalCount: Int = 0
    @Published var batchProgressText: String = ""

    @Published var isWatcherPaused: Bool = false
    @Published var isDestinationMounted: Bool = true
    @Published var destinationFreeSpace: String = ""
    @Published var totalSamples: Int = 0
    @Published var totalAutoMoves: Int = 0
    @Published var totalAICalls: Int = 0
    @Published var totalUndos: Int = 0

    @Published var isSyncingCloud: Bool = false
    @Published var cloudLogLines: [String] = []
    @Published var cloudStatusMessage: String = ""
    @Published var cloudChannelStatus: [String: String] = [:]
    @Published var cloudProgress: CloudBackup.Progress?
    @Published var cloudNotice: CloudNotice?
    /// Organized since the last backup, as paths inside the organized folder.
    var cloudFresh = Set<String>()
    let cloudHasNews = StopSwitch()
    var cloudAskedBytes: Int64 = 0
    var cloudLastProblem = ""
    let cloudStop = StopSwitch()
    @Published var discoveredGitRepos: [GitRepoCloudInfo] = []
    @Published var isScanningGitRepos: Bool = false

    @Published var cacheItems: [CacheCleanupItem] = []
    @Published var isScanningCaches: Bool = false
    @Published var isCleaningCaches: Bool = false
    @Published var cacheStatusMessage: String = ""

    @Published var duplicateGroups: [DuplicateGroup] = []
    @Published var isScanningDuplicates: Bool = false
    @Published var isUnifyingDuplicates: Bool = false
    @Published var duplicatesStatusMessage: String = ""
    @Published var mcpClientStatus: [MCPClientApp: Bool] = [:]

    @Published var auditFindings: [AuditFinding] = []
    @Published var isAuditingFolders: Bool = false
    @Published var isRelocatingAudit: Bool = false
    @Published var auditStatusMessage: String = ""
    @Published var detectedOllamaModels: [String] = []
    @Published var detectedOllamaCloudModels: [String] = []
    @Published var detectedRcloneRemotes: [String] = []
    @Published var isRunningAIAssist: Bool = false
    @Published var aiBatchCancelRequested: Bool = false
    @Published var aiBatchCurrentIndex: Int = 0
    @Published var aiBatchTotalCount: Int = 0
    @Published var ollamaStatusNote: String = ""

    var activeAIModelName: String {
        switch settings.aiProvider {
        case .none: return "ML Local"
        case .ollama: return settings.ollamaModel
        case .ollamaCloud: return settings.ollamaCloudModel
        case .gemini: return settings.geminiModel
        }
    }

    @Published var activeToast: MoveRecord? = nil
    @Published var statusBanner: String? = nil

    // On-device Apple Vision People & Face Recognition state (100% private, 0 tokens)
    @Published var peopleProfiles: [PersonProfile] = FaceRecognitionService.shared.allProfiles()
    @Published var faceMatchThreshold: Float = FaceRecognitionService.shared.currentThreshold()
    @Published var inspectedFaceCrops: [DetectedFaceCrop] = []
    @Published var inspectedFaceItemId: UUID? = nil
    @Published var isLoadingFaceCrops: Bool = false
    @Published var isReidentifyingPhotos: Bool = false

    // What can go (Discard.swift)
    @Published var discardSuggestions: [DiscardSuggestion] = []
    @Published var discardMemory = DiscardMemory()
    @Published var discardNotice: DiscardNotice?
    @Published var isDiscarding = false
    /// Files of this folder that wait to be discarded, so they are not in `batchItems`.
    var setAside: [URL: BatchTriageItem] = [:]
    /// What was known about each discarded file, in case it comes back.
    var discardedItems: [UUID: BatchTriageItem] = [:]
    var discardStoreIsReadable = true
    let discardStore = DiscardStore()
    private var discardTimer: Timer?

    let classifier: HybridClassifier
    let organizer = FileOrganizerService.shared
    private var watcher: DownloadsWatcher?
    /// True once the watched folder is being observed (never before the first-launch window is done).
    var isWatching: Bool { watcher != nil }
    // brain.json as this app last read or wrote it. The MCP server writes the same file.
    private var brainStamp: BrainStamp?
    private var brainBase = BrainSyncBase()

    /// Fresh install: the first-launch window is open and nothing is watched yet.
    @Published var needsSetup = false
    @Published var languageVersion: Int = 0

    var onLanguageChanged: (() -> Void)?
    var onShowTriagePanel: ((PendingFileItem) -> Void)?
    var onHideTriagePanel: (() -> Void)?
    var onShowAutoToast: ((MoveRecord) -> Void)?
    var onShowDiscardToast: (([MoveRecord]) -> Void)?

    func setLanguage(_ language: AppLanguage) {
        settings.appLanguage = language
        L10n.setLanguage(language)
        if needsSetup && classifier.samples.isEmpty && classifier.explicitRules.isEmpty {
            let updated = CategoryItem.defaults
            classifier.replaceDefaultCategories(updated)
            categories = updated
        }
        languageVersion &+= 1
        persist()
        onLanguageChanged?()
    }

    init(testSnapshot: BrainSnapshot? = nil, documentCache: URL? = DocumentAnalysis.cache) {
        self.documentCache = documentCache
        let loaded = testSnapshot == nil ? FileOrganizerService.shared.loadSnapshotWithStamp() : nil
        let snapshot = testSnapshot ?? loaded!.snapshot
        self.settings = snapshot.settings
        L10n.setLanguage(snapshot.settings.appLanguage)
        self.classifier = HybridClassifier(
            categories: snapshot.categories.isEmpty ? CategoryItem.defaults : snapshot.categories,
            processedDecisions: snapshot.processedDecisions ?? [],
            samples: snapshot.samples,
            explicitRules: snapshot.explicitRules,
            totalAutoMoves: snapshot.totalAutoMoves,
            totalAICalls: snapshot.totalAICalls,
            totalUndos: snapshot.totalUndos
        )
        self.categories = classifier.categories
        self.explicitRules = classifier.explicitRules
        self.moveHistory = snapshot.moveHistory
        self.stagedItems = snapshot.stagedItems
        self.totalSamples = classifier.samples.count
        self.totalAutoMoves = classifier.totalAutoMoves
        self.totalAICalls = classifier.totalAICalls
        self.totalUndos = classifier.totalUndos
        self.batchSourcePath = snapshot.settings.watchFolderPath
        self.brainStamp = loaded?.stamp
        self.brainBase = BrainSyncBase(snapshot)

        loadDiscardMemory()
        if testSnapshot != nil { return }
        // API keys live in the Keychain. A key still in brain.json (older versions) moves there on the next save.
        loadSecretInUse()
        // A brain.json that exists but cannot be read is not a fresh install: never offer to start over on top of it.
        needsSetup = !settings.hasCompletedSetup && (loaded?.stamp == nil || organizer.brainIsReadable())
        recoverApprovedMoves()
        refreshDriveStatus()
        if !needsSetup { startWatcher() }
        observeVolumeMounts()
        observeExternalMCPUpdates()
        refreshSystemDetections()
        refreshMCPStatus()
        VoiceNoteRecorder.shared.updateVocabularyHints(from: categories)
        watchTemporaries()
    }

    /// Every half hour and when the Mac wakes up: temporaries whose date arrived, and new suggestions.
    private func watchTemporaries() {
        let check: @Sendable () -> Void = { [weak self] in
            Task { @MainActor in
                await self?.expireTemporaries()
                await self?.refreshDiscards()
            }
        }
        discardTimer = Timer.scheduledTimer(withTimeInterval: 1800, repeats: true) { _ in check() }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in check() }
        // A moment after opening, when the window and its notices are ready.
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(8))
            await self?.expireTemporaries()
        }
    }

    private func recoverApprovedMoves() {
        let url = LocalIndex.url("confirmed-v1.json")
        let history = moveHistory, consumed = classifier.processedDecisions
        Task {
            let verified = await Task.detached(priority: .utility) {
                ConfirmedMoveRecovery.verified(url, history: history, consumed: consumed)
            }.value
            guard !verified.isEmpty else { return }
            let active = Set(moveHistory.filter { !$0.undone }.map(\.id))
            let count = classifier.learnBatch(verified.filter { active.contains($0.record.id) })
            guard count > 0 else { return }
            syncStatsFromClassifier()
            persist()
            statusBanner = "Clasificaciones recuperadas del historial: \(count)."
        }
    }

    private func observeExternalMCPUpdates() {
        DistributedNotificationCenter.default().addObserver(
            forName: OrdivoMCPServer.liveReloadNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.reloadFromExternalBrainUpdate()
            }
        }
    }

    func reloadFromExternalBrainUpdate() {
        // Merge instead of replacing: a batch in progress may have changes that are not saved yet.
        guard organizer.withBrainLock({ absorbExternalBrainChanges() }) else { return }
        refreshDriveStatus()
        statusBanner = "⚡ Estructura sincronizada en vivo desde cliente MCP."
    }

    /// Adds what the MCP server saved since this app last read or wrote brain.json.
    /// Call with the brain lock held. Returns true when something changed.
    @discardableResult
    private func absorbExternalBrainChanges() -> Bool {
        guard let (disk, stamp) = organizer.snapshotIfChanged(since: brainStamp) else { return false }
        let changes = ExternalBrainChanges(disk: disk, base: brainBase)
        brainStamp = stamp
        brainBase = BrainSyncBase(disk)
        guard !changes.isEmpty else { return false }
        var history = moveHistory, staged = stagedItems
        changes.apply(history: &history, staged: &staged)
        moveHistory = history
        stagedItems = staged
        for (category, subtopic) in changes.subtopics {
            classifier.addSubtopic(subtopic, toCategory: category)
        }
        classifier.recordExternalUndos(changes.undos)
        syncStatsFromClassifier()
        return true
    }

    func refreshMCPStatus() {
        var map: [MCPClientApp: Bool] = [:]
        for client in MCPClientApp.allCases {
            map[client] = MCPClientRegistrar.shared.isRegistered(in: client)
        }
        mcpClientStatus = map
    }

    func toggleMCPClient(_ client: MCPClientApp) {
        let currentlyOn = mcpClientStatus[client] ?? false
        let (_, msg) = MCPClientRegistrar.shared.setRegistered(!currentlyOn, in: client)
        refreshMCPStatus()
        statusBanner = msg
    }

    // MARK: - Watcher & Mount Notifications

    /// Folders inside the watched folder that the watcher never treats as new downloads.
    nonisolated static let watcherIgnoredNames: Set<String> = ["Ordivo", "Organizado", "Organized", "SortMind"]

    func startWatcher() {
        let w = DownloadsWatcher(watchPath: settings.watchFolderPath, ignoredNames: Self.watcherIgnoredNames)
        w.onNewStableFile = { [weak self] url in
            Task { @MainActor in
                await self?.handleIncomingDownload(url: url)
            }
        }
        w.start()
        self.watcher = w
    }

    func toggleWatcherPaused() {
        isWatcherPaused.toggle()
        watcher?.setPaused(isWatcherPaused)
    }

    private func observeVolumeMounts() {
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didMountNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.refreshDriveStatus()
                self?.flushStagedQueueIfPossible()
            }
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didUnmountNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.refreshDriveStatus()
            }
        }
    }

    func refreshDriveStatus() {
        isDestinationMounted = organizer.isDestinationAvailable(rootPath: settings.destinationRootPath)
        destinationFreeSpace = organizer.availableDiskSpaceString(for: settings.destinationRootPath) ?? "—"
    }

    private func loadSecretInUse() {
        guard let name = settings.secretInUse, settings[secret: name].isEmpty,
              let stored = organizer.secrets.value(name) else { return }
        settings[secret: name] = stored
    }

    func refreshSystemDetections() {
        loadSecretInUse()
        detectedRcloneRemotes = organizer.listRcloneRemotes()
        let baseURL = settings.ollamaBaseURL
        let cloudURL = settings.ollamaCloudURLInUse
        let apiKey = settings.ollamaKeyInUse
        Task {
            let localModels = await HybridClassifier.fetchLocalOllamaModels(baseURL: baseURL, apiKey: apiKey)
            var cloudModels: [String] = []
            if let cloudURL { cloudModels = await HybridClassifier.fetchLocalOllamaModels(baseURL: cloudURL, apiKey: apiKey) }
            await MainActor.run {
                self.detectedOllamaModels = localModels
                self.detectedOllamaCloudModels = cloudModels
                if self.settings.aiProvider == .ollamaCloud {
                    if !cloudModels.isEmpty {
                        self.ollamaStatusNote = "Ollama Cloud listo · \(cloudModels.count) modelos en la nube"
                    } else if self.settings.ollamaCloudUseLocalProxy && !localModels.isEmpty {
                        self.ollamaStatusNote = "Proxy Ollama local activo · usa modelos :cloud"
                    } else {
                        self.ollamaStatusNote = "Usa tu Ollama local firmado o pega tu API Key de ollama.com"
                    }
                } else if !localModels.isEmpty {
                    self.ollamaStatusNote = "Conectado · \(localModels.count) modelos locales listos (0 tokens)"
                    if !localModels.contains(self.settings.ollamaModel) && !self.settings.ollamaModel.contains("cloud") {
                        self.settings.ollamaModel = localModels.first(where: { $0.contains("qwen2.5") }) ?? localModels[0]
                        self.persist()
                    }
                } else {
                    self.ollamaStatusNote = "Ollama no responde en \(self.settings.ollamaBaseURL)"
                }
            }
        }
    }

    // MARK: - Incoming Download Pipeline (Hybrid ML + Optional AI)

    func handleIncomingDownload(url: URL) async {
        guard FileManager.default.fileExists(atPath: url.path) else { return }

        let features = await Task.detached(priority: .userInitiated) {
            FeatureExtractor.shared.extract(from: url, deepContentScan: true)
        }.value

        var prediction = classifier.predictLocal(features: features)

        // Optional Hybrid AI Reinforcement ONLY when local ML has low confidence
        if settings.usesLocalModel && settings.aiAutoAssistBelowConfidence && features.hasEvidence && prediction.confidence < settings.aiConfidenceThreshold {
            if let aiPred = await classifier.assistWithAI(features: features, fileURL: url, settings: settings) {
                prediction = aiPred
                syncStatsFromClassifier()
            }
        }

        // Compute smart local rename suggestion if not already provided by AI
        if prediction.suggestedFilename == nil {
            prediction.suggestedFilename = SmartRenamer.shared.suggestLocalFilename(
                url: url,
                features: features,
                category: prediction.category,
                subtopic: prediction.subtopic,
                settings: settings
            )
        }

        // Check if eligible for silent auto-move!
        let canAutoMove = settings.autoMoveEnabled && !features.isDocument && (
            prediction.source == .explicitRule ||
            (prediction.source == .localML &&
             prediction.confidence >= settings.autoMoveConfidenceThreshold &&
             prediction.supportingExamples >= settings.minExamplesForAutoMove)
        )

        if canAutoMove {
            executeMove(
                url: url,
                features: features,
                category: prediction.category,
                subtopic: prediction.subtopic,
                newFilename: settings.smartRenameEnabled ? prediction.suggestedFilename : nil,
                wasAutoMoved: true,
                fromAI: prediction.source == .hybridAI,
                createRule: false
            )
        } else {
            let item = PendingFileItem(
                url: url,
                filename: url.lastPathComponent,
                features: features,
                prediction: prediction
            )
            pendingQueue.removeAll { $0.url == url }
            pendingQueue.insert(item, at: 0)
            onShowTriagePanel?(item)
        }
    }

    func classifyPendingItem(
        _ item: PendingFileItem,
        chosenCategory: String,
        chosenSubtopic: String? = nil,
        chosenFilename: String? = nil,
        alwaysRememberSimilar: Bool
    ) {
        pendingQueue.removeAll { $0.id == item.id }
        let fromAI = item.prediction.source == .hybridAI && item.prediction.category == chosenCategory && item.prediction.subtopic == chosenSubtopic

        executeMove(
            url: item.url,
            features: item.features,
            category: chosenCategory,
            subtopic: chosenSubtopic,
            newFilename: chosenFilename,
            wasAutoMoved: false,
            fromAI: fromAI,
            createRule: alwaysRememberSimilar
        )

        if let next = pendingQueue.first {
            onShowTriagePanel?(next)
        } else {
            onHideTriagePanel?()
        }
    }

    func dismissPendingItem(_ item: PendingFileItem, removeFromQueue: Bool) {
        if removeFromQueue {
            pendingQueue.removeAll { $0.id == item.id }
        }
        onHideTriagePanel?()
    }

    func reinforcePendingWithAI(_ item: PendingFileItem, voiceInstruction: String? = nil) async -> PendingFileItem? {
        guard settings.aiProvider != .none || (voiceInstruction != nil && !voiceInstruction!.isEmpty) else { return nil }
        guard let aiPred = await classifier.assistWithAI(
            features: item.features,
            fileURL: item.url,
            voiceInstruction: voiceInstruction,
            settings: settings
        ) else {
            return nil
        }
        if let sub = aiPred.subtopic, !sub.isEmpty {
            classifier.addSubtopic(sub, toCategory: aiPred.category)
        }
        syncStatsFromClassifier()
        var updated = item
        updated.prediction = aiPred
        if let idx = pendingQueue.firstIndex(where: { $0.id == item.id }) {
            pendingQueue[idx] = updated
        }
        persist()
        if let voice = voiceInstruction, !voice.isEmpty {
            statusBanner = "🎙 \"\(voice)\" → \(aiPred.category)\(aiPred.subtopic.map { " / \($0)" } ?? "")"
        }
        return updated
    }

    func assistBatchItemWithAI(itemId: UUID, voiceInstruction: String? = nil) async {
        guard pilotURLs.isEmpty, !readingDocuments, !isRunningAIAssist, !isOrganizingBatch else { return }
        let hasVoice = !(voiceInstruction?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        guard settings.aiProvider != .none || hasVoice else {
            statusBanner = "Activa primero una IA en Ajustes › Inteligencia."
            return
        }
        guard let idx = batchItems.firstIndex(where: { $0.id == itemId }) else { return }
        if batchItems[idx].features.isDocument && !batchItems[idx].features.hasEvidence && !hasVoice {
            statusBanner = "Lee el documento antes de pedir una clasificación."
            return
        }
        isRunningAIAssist = true
        let item = batchItems[idx]
        if let aiPred = await classifier.assistWithAI(
            features: item.features,
            fileURL: item.url,
            voiceInstruction: voiceInstruction,
            settings: settings
        ) {
            if let freshIdx = batchItems.firstIndex(where: { $0.id == itemId }) {
                guard !isOrganizingBatch, batchItems[freshIdx].selectionRevision == item.selectionRevision else {
                    isRunningAIAssist = false
                    return
                }
                batchItems[freshIdx].selectionRevision += 1
                batchItems[freshIdx].prediction = aiPred
                batchItems[freshIdx].selectedCategory = aiPred.category
                if let sub = aiPred.subtopic, !sub.isEmpty {
                    batchItems[freshIdx].selectedSubtopic = sub
                } else {
                    batchItems[freshIdx].selectedSubtopic = nil
                }
                if !batchItems[freshIdx].nameEdited, let sugName = aiPred.suggestedFilename, !sugName.isEmpty {
                    batchItems[freshIdx].proposedFilename = sugName
                    batchItems[freshIdx].renameEnabled = settings.smartRenameEnabled
                }
                batchItems[freshIdx].userOverridden = hasVoice
            }
            syncStatsFromClassifier()
            persist()
            let renameNote = aiPred.suggestedFilename.map { " · \($0)" } ?? ""
            let prefix = hasVoice ? "🎙 \"\(voiceInstruction!)\"" : "✨ \(activeAIModelName)"
            statusBanner = "\(prefix) → \(aiPred.category)\(aiPred.subtopic.map { " / \($0)" } ?? "")\(renameNote)"
        } else {
            statusBanner = "No se obtuvo respuesta de IA. Verifica que Ollama esté corriendo."
        }
        isRunningAIAssist = false
    }

    func cancelAIAssist() {
        aiBatchCancelRequested = true
        batchProgressText = "⏹ Deteniendo clasificación IA al finalizar el archivo actual..."
    }

    func assistLowConfidenceBatchWithAI(includeAllSelected: Bool = false) async {
        guard settings.aiProvider != .none else {
            statusBanner = "Activa primero una IA en Ajustes › Inteligencia."
            return
        }
        guard pilotURLs.isEmpty, !readingDocuments, !isRunningAIAssist, !isScanningBatch else { return }
        let allCandidates: [BatchTriageItem]
        if includeAllSelected {
            allCandidates = batchItems.filter { $0.isSelected && !$0.userOverridden }
        } else {
            allCandidates = batchItems.filter { $0.needsReview(settings.aiConfidenceThreshold) }
        }
        let targets: [BatchTriageItem] = settings.aiBatchLimit > 0
            ? Array(allCandidates.prefix(settings.aiBatchLimit))
            : allCandidates

        guard !targets.isEmpty else {
            statusBanner = includeAllSelected
                ? "✓ No hay archivos seleccionados pendientes de clasificar con IA."
                : "✓ Todos los archivos ya tienen confianza alta con ML local."
            return
        }

        isRunningAIAssist = true
        aiBatchCancelRequested = false
        aiBatchTotalCount = targets.count
        aiBatchCurrentIndex = 0

        let chunkSize = 25
        let totalChunks = max(1, (targets.count + chunkSize - 1) / chunkSize)
        var updatedCount = 0

        for (i, item) in targets.enumerated() {
            if aiBatchCancelRequested { break }
            aiBatchCurrentIndex = i + 1
            let currentChunk = (i / chunkSize) + 1
            let chunkPrefix = totalChunks > 1 ? "Tanda \(currentChunk)/\(totalChunks) · " : ""
            batchProgressText = "✨ \(chunkPrefix)\(i + 1)/\(targets.count) con \(activeAIModelName): \(item.filename)"

            // Ensure PDF/Office text + Apple Vision OCR runs before sending to Vision/Text AI!
            var activeFeatures = item.features
            if activeFeatures.isDocument && !activeFeatures.hasEvidence {
                await readDocument(item.id)
                guard let current = batchItems.first(where: { $0.id == item.id }),
                      current.selectionRevision == item.selectionRevision, current.features.hasEvidence,
                      !aiBatchCancelRequested, includeAllSelected || current.needsReview(settings.aiConfidenceThreshold)
                else { continue }
                activeFeatures = current.features
            } else if !item.isDirectory && activeFeatures.contentTokens.isEmpty &&
                (["pdf", "docx", "pptx", "xlsx", "odt", "rtf"].contains(activeFeatures.fileExtension) || activeFeatures.utiGroup == "image") {
                let targetURL = item.url
                activeFeatures = await Task.detached(priority: .userInitiated) {
                    FeatureExtractor.shared.extract(from: targetURL, deepContentScan: true, allowOCR: true)
                }.value
                if let fIdx = batchItems.firstIndex(where: { $0.id == item.id }) {
                    batchItems[fIdx].features = activeFeatures
                }
            }

            if let aiPred = await classifier.assistWithAI(features: activeFeatures, fileURL: item.url, settings: settings),
               let freshIdx = batchItems.firstIndex(where: { $0.id == item.id }) {
                guard !isOrganizingBatch, batchItems[freshIdx].selectionRevision == item.selectionRevision else {
                    continue
                }
                batchItems[freshIdx].selectionRevision += 1
                batchItems[freshIdx].prediction = aiPred
                batchItems[freshIdx].selectedCategory = aiPred.category
                if let sub = aiPred.subtopic, !sub.isEmpty {
                    batchItems[freshIdx].selectedSubtopic = sub
                } else {
                    batchItems[freshIdx].selectedSubtopic = nil
                }
                if !batchItems[freshIdx].nameEdited, let sugName = aiPred.suggestedFilename, !sugName.isEmpty {
                    batchItems[freshIdx].proposedFilename = sugName
                    batchItems[freshIdx].renameEnabled = settings.smartRenameEnabled
                }
                updatedCount += 1
            }

            // Checkpoint every 10 files so progress is preserved even if stopped early
            if (i + 1) % 10 == 0 {
                syncStatsFromClassifier()
                persist()
            }
        }

        syncStatsFromClassifier()
        persist()
        let wasCancelled = aiBatchCancelRequested
        aiBatchCancelRequested = false
        isRunningAIAssist = false
        if wasCancelled {
            batchProgressText = "⏹ Detenido por ti: \(updatedCount) de \(targets.count) archivos clasificados con \(activeAIModelName) (guardado)."
        } else {
            batchProgressText = "✨ \(updatedCount) de \(targets.count) archivos clasificados automáticamente con \(activeAIModelName)."
        }
    }

    func testOllamaConnection() async {
        let modelLabel = activeAIModelName
        ollamaStatusNote = "Probando \(modelLabel)..."
        let dummy = FileFeatures(
            filename: "Contrato_Arrendamiento_2026.pdf",
            fileExtension: "pdf",
            isDirectory: false,
            fileSize: 42000,
            sourceDomain: nil,
            tokens: ["contrato", "arrendamiento"],
            contentTokens: ["acuerdo", "cesion", "sas"],
            devSignals: [],
            utiGroup: "document"
        )
        if let pred = await classifier.assistWithAI(features: dummy, fileURL: nil, settings: settings) {
            syncStatsFromClassifier()
            ollamaStatusNote = "✓ \(modelLabel) respondió → \(pred.category)\(pred.subtopic.map { " / \($0)" } ?? "")"
        } else {
            ollamaStatusNote = "✗ Sin respuesta de \(modelLabel). Si usas :cloud local ejecuta 'ollama signin' o pega tu API Key de ollama.com."
        }
    }

    private func executeMove(
        url: URL,
        features: FileFeatures,
        category: String,
        subtopic: String? = nil,
        newFilename: String? = nil,
        wasAutoMoved: Bool,
        fromAI: Bool,
        createRule: Bool
    ) {
        do {
            let (record, maybeStaged) = try organizer.organizeItem(
                sourceURL: url,
                category: category,
                subtopic: subtopic,
                newFilename: newFilename,
                destinationRootPath: settings.destinationRootPath,
                wasAutoMoved: wasAutoMoved,
                deduplicateBySHA256: settings.deduplicateBySHA256
            )

            // Learn immediately from user choice (or reinforce from confirmed AI distillation)
            if !wasAutoMoved {
                if !record.wasDeduplicated {
                    classifier.learnConfirmed(decisionID: record.id, features: features,
                        chosenCategory: category, chosenSubtopic: subtopic, fromAI: fromAI)
                }
                if createRule {
                    if let domain = features.sourceDomain, !domain.isEmpty {
                        classifier.addExplicitRule(matchType: .domain, pattern: domain, targetCategory: category, targetSubtopic: subtopic)
                    } else if let strongTok = features.tokens.first(where: { $0.count >= 4 }) {
                        classifier.addExplicitRule(matchType: .keyword, pattern: strongTok, targetCategory: category, targetSubtopic: subtopic)
                    } else if !features.fileExtension.isEmpty {
                        classifier.addExplicitRule(matchType: .fileExtension, pattern: features.fileExtension, targetCategory: category, targetSubtopic: subtopic)
                    }
                }
            } else {
                classifier.recordAutoMove()
            }

            moveHistory.insert(record, at: 0)
            if moveHistory.count > MoveRecord.historyLimit {
                moveHistory = Array(moveHistory.prefix(MoveRecord.historyLimit))
            }
            if let staged = maybeStaged {
                stagedItems.append(staged)
            }

            syncStatsFromClassifier()
            persist()
            refreshDriveStatus()

            if wasAutoMoved {
                activeToast = record
                onShowAutoToast?(record)
            }

            if !record.wasStaged { backUpAfterOrganizing([record]) }
        } catch {
            statusBanner = error.localizedDescription
        }
    }

    // MARK: - Batch Organizer for Existing Files (Downloads, Documents, Desktop, iCloud, or any custom folder)

    func prepareCleanupRestore(_ url: URL) {
        if url.deletingLastPathComponent().standardizedFileURL.path == URL(fileURLWithPath:settings.watchFolderPath).standardizedFileURL.path {
            watcher?.markAsKnown(url.lastPathComponent)
        }
    }

    func setBatchSourceAndScan(_ newSourcePath: String) {
        guard !isRunningAIAssist, !isOrganizingBatch else { return }
        batchSourcePath = newSourcePath
        batchProgressText = ""
        batchScanTruncatedNote = ""
        // Default to shallow for Downloads/Desktop, smartRecursive for Documents/Drive/iCloud!
        let lastComp = URL(fileURLWithPath: newSourcePath).lastPathComponent.lowercased()
        if lastComp == "downloads" || lastComp == "desktop" {
            batchScanMode = .shallow
        } else {
            batchScanMode = .smartRecursive
        }
        scanExistingDownloads(customPath: newSourcePath)
    }

    func setBatchScanModeAndRescan(_ mode: BatchScanMode) {
        guard !isRunningAIAssist, !isOrganizingBatch else { return }
        batchScanMode = mode
        batchProgressText = ""
        scanExistingDownloads()
    }

    func scanExistingDownloads(customPath: String? = nil) {
        guard !isOrganizingBatch, !isRunningAIAssist else { return }
        documentTask?.cancel()
        scanGeneration = UUID()
        let generation = scanGeneration
        let cacheRoot = documentCache
        readingDocuments = false
        documentProgress = ""
        pilotURLs = []
        isScanningBatch = true
        batchScanTruncatedNote = ""
        batchItems = []
        discardSuggestions = []
        setAside = [:]
        let discardRules = discardMemory
        let activePath = customPath ?? (batchSourcePath.isEmpty ? settings.watchFolderPath : batchSourcePath)
        batchSourcePath = activePath
        let scanMode = batchScanMode
        let ignoredTopNames: Set<String> = ["Ordivo", "Organizado", "Organized", "SortMind", "Respaldo_Ordivo", "Ordivo_Backup"]
        let skipDirNames: Set<String> = [
            "node_modules", ".git", ".next", "dist", "build", "DerivedData",
            ".venv", "venv", "__pycache__", "Pods", "vendor", ".cache", ".turbo",
            "target", "out", "coverage", ".Trash", "pnpm-store", ".pnpm-store"
        ]
        let devRepoMarkers: Set<String> = [
            ".git", "package.json", "Package.swift", "Cargo.toml", "go.mod",
            "pyproject.toml", "requirements.txt", "Dockerfile", "docker-compose.yml",
            "project.comfystudio", "pubspec.yaml", "Podfile"
        ]
        let bundleExts: Set<String> = ["app", "xcodeproj", "xcworkspace", "framework", "bundle", "pkg", "photoslibrary", "comfystudio"]
        let tempExts: Set<String> = ["crdownload", "download", "part", "tmp", "opdownload"]
        let voiceFolder = URL(fileURLWithPath: activePath).pathComponents.contains("Audios_Voz")

        Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            let rootURL = URL(fileURLWithPath: activePath, isDirectory: true)
            var discovered: [(url: URL, relFolder: String, isDir: Bool, isRepo: Bool)] = []
            var hitLimit = false
            var maxItemsLimit = voiceFolder ? 10001 : 1200

            func isDevProjectDirectory(_ dirURL: URL) -> Bool {
                let ext = dirURL.pathExtension.lowercased()
                if bundleExts.contains(ext) { return true }
                guard let kids = try? fm.contentsOfDirectory(atPath: dirURL.path) else { return false }
                for k in kids {
                    if devRepoMarkers.contains(k) { return true }
                    if k.hasSuffix(".xcodeproj") || k.hasSuffix(".xcworkspace") { return true }
                }
                return false
            }

            func collect(dirURL: URL, relPrefix: String, depth: Int) {
                guard !hitLimit, !dirURL.pathComponents.contains(CleanupRecord.folder) else { return }
                guard let names = try? fm.contentsOfDirectory(atPath: dirURL.path) else { return }
                for name in names.sorted() {
                    if hitLimit { return }
                    if name.hasPrefix(".") || name.hasPrefix("~$") { continue }
                    if depth == 0 && ignoredTopNames.contains(name) { continue }
                    if skipDirNames.contains(name) { continue }

                    let childURL = dirURL.appendingPathComponent(name)
                    var isDirObj: ObjCBool = false
                    guard fm.fileExists(atPath: childURL.path, isDirectory: &isDirObj) else { continue }
                    let isDir = isDirObj.boolValue

                    if !isDir {
                        let ext = (name as NSString).pathExtension.lowercased()
                        if tempExts.contains(ext) { continue }
                        if ext == "ogg" { maxItemsLimit = 10001 }
                        discovered.append((childURL, relPrefix, false, false))
                        if discovered.count >= maxItemsLimit { hitLimit = true; return }
                    } else {
                        switch scanMode {
                        case .shallow:
                            let isRepo = isDevProjectDirectory(childURL)
                            discovered.append((childURL, relPrefix, true, isRepo))
                            if discovered.count >= maxItemsLimit { hitLimit = true; return }

                        case .smartRecursive:
                            let isRepo = isDevProjectDirectory(childURL)
                            if isRepo {
                                // Keep dev project intact as ONE atomic unit — never rip apart source files!
                                discovered.append((childURL, relPrefix, true, true))
                                if discovered.count >= maxItemsLimit { hitLimit = true; return }
                            } else if depth < 6 {
                                let nextRel = relPrefix.isEmpty ? name : "\(relPrefix) / \(name)"
                                collect(dirURL: childURL, relPrefix: nextRel, depth: depth + 1)
                            } else {
                                discovered.append((childURL, relPrefix, true, false))
                                if discovered.count >= maxItemsLimit { hitLimit = true; return }
                            }

                        case .allFilesRecursive:
                            if bundleExts.contains(childURL.pathExtension.lowercased()) {
                                discovered.append((childURL, relPrefix, true, true))
                                if discovered.count >= maxItemsLimit { hitLimit = true; return }
                            } else if depth < 7 {
                                let nextRel = relPrefix.isEmpty ? name : "\(relPrefix) / \(name)"
                                collect(dirURL: childURL, relPrefix: nextRel, depth: depth + 1)
                            }
                        }
                    }
                }
            }

            collect(dirURL: rootURL, relPrefix: "", depth: 0)

            // List document metadata first. Read local documents progressively after publishing small scans.
            let runHeavyDeepScan = discovered.count <= 250
            let allowBulkOCR = discovered.count <= 180
            var extracted: [(URL, String, String, Bool, Bool, Int64, Date, FileFeatures, ReadingState)] = []
            extracted.reserveCapacity(discovered.count)

            for item in discovered {
                let attrs = try? fm.attributesOfItem(atPath: item.url.path)
                let modDate = (attrs?[.modificationDate] as? Date) ?? Date()
                let isDoc = !item.isDir && FileFeatures.documentExtensions.contains(item.url.pathExtension.lowercased())
                let doc = isDoc ? DocumentAnalysis.read(item.url, download: false, cacheRoot: cacheRoot) : nil
                let feats = doc?.features ?? FeatureExtractor.shared.extract(
                    from: item.url,
                    deepContentScan: runHeavyDeepScan,
                    allowOCR: allowBulkOCR,
                    allowCloudDownload: false
                )
                extracted.append((item.url, item.url.lastPathComponent, item.relFolder, item.isDir, item.isRepo, feats.fileSize, modDate, feats, doc?.state ?? .metadata))
            }

            let audioIndex = AudioReview.load()
            var reviews: [URL: AudioReview] = [:]
            for item in discovered where !item.isDir && item.url.pathExtension.lowercased() == "ogg" {
                if let key = DocumentAnalysis.fingerprint(item.url) { reviews[item.url] = audioIndex[key] }
            }
            let audioRows = reviews
            let snapshotExtracted = extracted
            let disposable = DiscardScanner.scan(folder: rootURL, memory: discardRules, apps: InstalledApp.all())
            let wasTruncated = hitLimit
            let scanLimit = maxItemsLimit
            await Task { @MainActor in
                var rows: [BatchTriageItem] = []
                for (url, name, relFolder, isDir, isRepo, size, modDate, feats, state) in snapshotExtracted {
                    if rows.count % 10 == 0 { await Task.yield() }
                    guard generation == self.scanGeneration else { return }
                    let pred = self.classifier.predictLocal(features: feats)
                    let sugName = SmartRenamer.shared.suggestLocalFilename(
                        url: url,
                        features: feats,
                        category: pred.category,
                        subtopic: pred.subtopic,
                        settings: self.settings
                    )
                    rows.append(BatchTriageItem(
                        url: url,
                        filename: name,
                        relativeFolder: relFolder,
                        isDirectory: isDir,
                        isDevProjectBundle: isRepo,
                        fileSize: size,
                        modifiedDate: modDate,
                        features: feats,
                        prediction: pred,
                        selectedCategory: pred.category,
                        selectedSubtopic: pred.subtopic,
                        proposedFilename: sugName,
                        renameEnabled: sugName != nil,
                        isSelected: !feats.isDocument,
                        readingState: state
                    ))
                    if let review = audioRows[url] {
                        let last = rows.count - 1
                        review.apply(to: &rows[last])
                    } else if !isDir && url.pathExtension.lowercased() == "ogg" && url.pathComponents.contains("Audios_Voz") {
                        rows[rows.count - 1].isSelected = false
                        rows[rows.count - 1].prediction.confidence = 0
                        rows[rows.count - 1].prediction.conflictNote = "Audio sin análisis vigente"
                    }
                }
                guard generation == self.scanGeneration else { return }
                self.selectionTouched = false
                for i in rows.indices where rows[i].features.isDocument {
                    rows[i].isSelected = BatchSelection.confidence(0.80).includes(rows[i], visible: true)
                }
                self.adopt(rows, suggestions: disposable)
                self.batchScanTruncatedNote = wasTruncated
                    ? "Mostrando los primeros \(scanLimit) elementos (usa 'Otra carpeta…' para organizar una subcarpeta puntual más rápido)."
                    : ""
                self.isScanningBatch = false
                if self.batchItems.count <= 250 {
                    self.startReadingDocuments(pilot: false, localOnly: true)
                }
            }.value
        }
    }

    func updateBatchRename(itemId: UUID, newFilename: String, enabled: Bool) {
        guard let idx = batchItems.firstIndex(where: { $0.id == itemId }) else { return }
        let trimmed = newFilename.trimmingCharacters(in: .whitespacesAndNewlines)
        batchItems[idx].nameEdited = true
        batchItems[idx].selectionRevision += 1
        batchItems[idx].proposedFilename = trimmed.isEmpty ? nil : trimmed
        batchItems[idx].renameEnabled = enabled && !trimmed.isEmpty
    }

    /// Runs on-demand deep PDFKit + Office XML + Apple Vision OCR/Scene/Faces for a selected batch item and refreshes its classification + rename live!
    func deepInspectBatchItem(itemId: UUID, force: Bool = false) async {
        guard let idx = batchItems.firstIndex(where: { $0.id == itemId }) else { return }
        let item = batchItems[idx]
        guard !item.isDirectory else {
            inspectedFaceCrops = []
            inspectedFaceItemId = itemId
            return
        }
        if item.features.isDocument {
            if force && !readingDocuments && pilotURLs.isEmpty {
                await readDocument(itemId, force: force)
            }
            return
        }
        let isImg = item.features.utiGroup == "image"
        let readableExt = ["pdf", "docx", "pptx", "xlsx", "odt", "rtf", "txt", "md"].contains(item.features.fileExtension) || isImg
        guard readableExt else {
            inspectedFaceCrops = []
            inspectedFaceItemId = itemId
            return
        }

        let needsFeatureExtract = force || (isImg ? (item.features.photoScene == nil && item.features.visionLabels.isEmpty && item.features.faceCount == 0) : item.features.contentTokens.isEmpty)

        if needsFeatureExtract {
            let targetURL = item.url
            let freshFeats = await Task.detached(priority: .userInitiated) {
                FeatureExtractor.shared.extract(from: targetURL, deepContentScan: true, allowOCR: true)
            }.value

            if let liveIdx = batchItems.firstIndex(where: { $0.id == itemId }) {
                batchItems[liveIdx].features = freshFeats
                if !batchItems[liveIdx].userOverridden {
                    let pred = classifier.predictLocal(features: freshFeats)
                    batchItems[liveIdx].prediction = pred
                    batchItems[liveIdx].selectedCategory = pred.category
                    batchItems[liveIdx].selectedSubtopic = pred.subtopic
                    let sug = SmartRenamer.shared.suggestLocalFilename(
                        url: targetURL,
                        features: freshFeats,
                        category: pred.category,
                        subtopic: pred.subtopic,
                        settings: settings
                    )
                    batchItems[liveIdx].proposedFilename = sug
                    batchItems[liveIdx].renameEnabled = sug != nil
                }
            }
        }

        if isImg {
            await loadFaceCrops(for: itemId)
        } else {
            inspectedFaceCrops = []
            inspectedFaceItemId = itemId
        }
    }

    // MARK: - On-Device People & Face Recognition

    func loadFaceCrops(for itemId: UUID) async {
        guard let item = batchItems.first(where: { $0.id == itemId }), item.features.utiGroup == "image" else {
            inspectedFaceCrops = []
            inspectedFaceItemId = itemId
            return
        }
        inspectedFaceItemId = itemId
        isLoadingFaceCrops = true
        let targetURL = item.url
        let crops = await Task.detached(priority: .userInitiated) {
            FaceRecognitionService.shared.detectAndMatchFaces(url: targetURL)
        }.value
        guard inspectedFaceItemId == itemId else { return }
        inspectedFaceCrops = crops
        isLoadingFaceCrops = false

        // Sync recognized people back onto the batch item if newly matched
        let matchedNames = Array(NSOrderedSet(array: crops.compactMap { $0.matchedPersonName })) as? [String] ?? []
        if let liveIdx = batchItems.firstIndex(where: { $0.id == itemId }) {
            let changed = batchItems[liveIdx].features.recognizedPeople != matchedNames || batchItems[liveIdx].features.faceCount != crops.count
            if changed {
                batchItems[liveIdx].features.recognizedPeople = matchedNames
                if crops.count > batchItems[liveIdx].features.faceCount {
                    batchItems[liveIdx].features.faceCount = crops.count
                }
                if !batchItems[liveIdx].userOverridden {
                    let pred = classifier.predictLocal(features: batchItems[liveIdx].features)
                    batchItems[liveIdx].prediction = pred
                    batchItems[liveIdx].selectedCategory = pred.category
                    batchItems[liveIdx].selectedSubtopic = pred.subtopic
                    let sug = SmartRenamer.shared.suggestLocalFilename(
                        url: targetURL,
                        features: batchItems[liveIdx].features,
                        category: pred.category,
                        subtopic: pred.subtopic,
                        settings: settings
                    )
                    batchItems[liveIdx].proposedFilename = sug
                    batchItems[liveIdx].renameEnabled = sug != nil
                }
            }
        }
    }

    func labelDetectedFace(
        crop: DetectedFaceCrop,
        sourceFilename: String,
        personName: String,
        targetCategory: String = "Personal y Formación",
        targetSubtopic: String? = nil,
        itemId: UUID
    ) async {
        let trimmed = personName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let wrongId: UUID? = (crop.matchedPersonName?.caseInsensitiveCompare(trimmed) != .orderedSame) ? crop.matchedPersonId : nil
        let profile = FaceRecognitionService.shared.registerFace(
            crop: crop,
            sourceFilename: sourceFilename,
            personName: trimmed,
            targetCategory: targetCategory,
            targetSubtopic: targetSubtopic,
            replacingWrongPersonId: wrongId
        )
        if !profile.targetSubtopic.isEmpty {
            classifier.addSubtopic(profile.targetSubtopic, toCategory: profile.targetCategory)
            categories = classifier.categories
            persist()
        }
        peopleProfiles = FaceRecognitionService.shared.allProfiles()
        statusBanner = wrongId != nil
            ? "✓ Rostro corregido a \(profile.name) (aprendizaje negativo aplicado) · Re-identificando fotos…"
            : "👤 Rostro guardado para \(profile.name) (\(profile.samples.count) ref.) · Re-identificando fotos…"
        await loadFaceCrops(for: itemId)
        await reidentifyPhotosInCurrentBatch()
    }

    func rejectDetectedFaceMatch(crop: DetectedFaceCrop, sourceFilename: String, itemId: UUID) async {
        guard let wrongId = crop.matchedPersonId else { return }
        let wrongName = crop.matchedPersonName ?? "esa persona"
        FaceRecognitionService.shared.rejectFaceMatch(crop: crop, sourceFilename: sourceFilename, wrongPersonId: wrongId)
        peopleProfiles = FaceRecognitionService.shared.allProfiles()
        statusBanner = "✕ Descartado como \(wrongName) · No volverá a confundirse con este rostro."
        await loadFaceCrops(for: itemId)
        await reidentifyPhotosInCurrentBatch()
    }

    func updatePersonProfile(id: UUID, name: String, category: String, subtopic: String) {
        FaceRecognitionService.shared.updatePersonRouting(id: id, name: name, category: category, subtopic: subtopic)
        if !subtopic.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            classifier.addSubtopic(subtopic, toCategory: category)
            categories = classifier.categories
            persist()
        }
        peopleProfiles = FaceRecognitionService.shared.allProfiles()
    }

    func deletePersonProfile(id: UUID) {
        FaceRecognitionService.shared.deletePerson(id: id)
        peopleProfiles = FaceRecognitionService.shared.allProfiles()
        if let activeId = inspectedFaceItemId {
            Task { await loadFaceCrops(for: activeId) }
        }
    }

    func updateFaceMatchThreshold(_ newValue: Float) {
        faceMatchThreshold = newValue
        FaceRecognitionService.shared.setThreshold(newValue)
    }

    func reidentifyPhotosInCurrentBatch() async {
        let imageItems = batchItems.filter { !$0.isDirectory && $0.features.utiGroup == "image" }
        guard !imageItems.isEmpty else { return }
        isReidentifyingPhotos = true
        let pairs: [(UUID, URL)] = imageItems.map { ($0.id, $0.url) }

        let results: [(UUID, FileFeatures)] = await Task.detached(priority: .userInitiated) {
            var out: [(UUID, FileFeatures)] = []
            for (id, url) in pairs {
                // Skip dataless cloud-only files to avoid choking Drive cache during bulk re-ID
                guard !FeatureExtractor.isCloudDatalessPlaceholder(url: url) else { continue }
                let feats = FeatureExtractor.shared.extract(from: url, deepContentScan: true, allowOCR: true, allowCloudDownload: false)
                out.append((id, feats))
            }
            return out
        }.value

        var matchedCount = 0
        for (id, feats) in results {
            guard let idx = batchItems.firstIndex(where: { $0.id == id }) else { continue }
            batchItems[idx].features = feats
            if !feats.recognizedPeople.isEmpty { matchedCount += 1 }
            if !batchItems[idx].userOverridden {
                let pred = classifier.predictLocal(features: feats)
                batchItems[idx].prediction = pred
                batchItems[idx].selectedCategory = pred.category
                batchItems[idx].selectedSubtopic = pred.subtopic
                let sug = SmartRenamer.shared.suggestLocalFilename(
                    url: batchItems[idx].url,
                    features: feats,
                    category: pred.category,
                    subtopic: pred.subtopic,
                    settings: settings
                )
                batchItems[idx].proposedFilename = sug
                batchItems[idx].renameEnabled = sug != nil
            }
        }
        isReidentifyingPhotos = false
        statusBanner = "✓ \(results.count) fotos analizadas en tu Mac · \(matchedCount) con rostros reconocidos."
    }

    func refreshBatchRenameSuggestions() {
        for i in batchItems.indices where !batchItems[i].nameEdited {
            let sug = SmartRenamer.shared.suggestLocalFilename(
                url: batchItems[i].url,
                features: batchItems[i].features,
                category: batchItems[i].selectedCategory,
                subtopic: batchItems[i].selectedSubtopic,
                settings: settings
            )
            batchItems[i].proposedFilename = sug
            batchItems[i].renameEnabled = (sug != nil)
        }
    }

    func updateBatchCategory(itemId: UUID, newCategory: String) {
        guard !isOrganizingBatch else { return }
        guard let idx = batchItems.firstIndex(where: { $0.id == itemId }) else { return }
        batchItems[idx].selectedCategory = newCategory
        let suggestedSub = batchItems[idx].features.isDocument ? nil : classifier.predictSubtopic(features: batchItems[idx].features, inCategory: newCategory)
        batchItems[idx].selectedSubtopic = suggestedSub
        batchItems[idx].validated = false
        batchItems[idx].userOverridden = true
        batchItems[idx].selectionRevision += 1
    }

    func confirmBatchSelection(itemId: UUID) {
        guard !isOrganizingBatch, let idx = batchItems.firstIndex(where: { $0.id == itemId }) else { return }
        if !pilotURLs.isEmpty { validatePilot(itemId); return }
        batchItems[idx].validated = false
        batchItems[idx].userOverridden = true
        batchItems[idx].selectionRevision += 1
    }

    func updateBatchSubtopic(itemId: UUID, newSubtopic: String?) {
        guard !isOrganizingBatch else { return }
        guard let idx = batchItems.firstIndex(where: { $0.id == itemId }) else { return }
        let clean = newSubtopic?.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalSub = (clean?.isEmpty == true) ? nil : clean
        batchItems[idx].selectedSubtopic = finalSub
        batchItems[idx].validated = false
        batchItems[idx].userOverridden = true
        batchItems[idx].selectionRevision += 1
    }

    func rescoreUntouchedBatchItems() {
        for i in batchItems.indices where !batchItems[i].userOverridden {
            let newPred = classifier.predictLocal(features: batchItems[i].features)
            batchItems[i].prediction = newPred
            batchItems[i].selectedCategory = newPred.category
            batchItems[i].selectedSubtopic = newPred.subtopic
        }
    }

    func moveBatchItemToManualReviewQueue(itemId: UUID) {
        guard pilotURLs.isEmpty, !readingDocuments, !isScanningBatch, !isOrganizingBatch else { return }
        guard let idx = batchItems.firstIndex(where: { $0.id == itemId }) else { return }
        let b = batchItems[idx]
        var pred = b.prediction
        pred.category = b.selectedCategory
        pred.subtopic = b.selectedSubtopic
        pred.suggestedFilename = b.proposedFilename
        let pending = PendingFileItem(
            url: b.url,
            filename: b.filename,
            features: b.features,
            prediction: pred
        )
        if !pendingQueue.contains(where: { $0.url == b.url }) {
            pendingQueue.append(pending)
        }
        batchItems.remove(at: idx)
    }

    func sendLowConfidenceBatchToReviewQueue(threshold: Double = 0.65) {
        guard pilotURLs.isEmpty, !readingDocuments, !isScanningBatch, !isOrganizingBatch else { return }
        let low = batchItems.filter { $0.needsReview(threshold) }
        guard !low.isEmpty else {
            statusBanner = "✓ No hay archivos dudosos por debajo de \(Int(threshold * 100))%."
            return
        }
        for item in low {
            moveBatchItemToManualReviewQueue(itemId: item.id)
        }
        statusBanner = "📥 \(low.count) archivos pasaron a «Uno por uno»."
    }

    func updatePendingSuggestion(itemId: UUID, newCategory: String, newSubtopic: String?, newFilename: String?) {
        guard let idx = pendingQueue.firstIndex(where: { $0.id == itemId }) else { return }
        pendingQueue[idx].prediction.category = newCategory
        pendingQueue[idx].prediction.subtopic = newSubtopic
        pendingQueue[idx].prediction.suggestedFilename = newFilename
    }

    func cancelBatchMove() {
        batchMoveCancelRequested = true
        batchProgressText = "⏹ Deteniendo traslado al terminar el archivo actual..."
    }

    func bulkAssignSelectedBatch(category: String, subtopic: String?) {
        guard pilotURLs.isEmpty, !isOrganizingBatch else { return }
        var count = 0
        for i in batchItems.indices where batchItems[i].isSelected {
            batchItems[i].selectedCategory = category
            if let sub = subtopic, !sub.isEmpty {
                batchItems[i].selectedSubtopic = sub
            } else {
                batchItems[i].selectedSubtopic = batchItems[i].features.isDocument ? nil : classifier.predictSubtopic(features: batchItems[i].features, inCategory: category)
            }
            batchItems[i].userOverridden = true
            batchItems[i].selectionRevision += 1
            count += 1
        }
        if count > 0 {
            let destLabel = subtopic.map { "\(category) / \($0)" } ?? category
            statusBanner = "✓ \(count) archivos seleccionados asignados a \(destLabel)."
        }
    }

    func prepareLocalBatch() {
        guard pilotURLs.isEmpty, !readingDocuments, !isOrganizingBatch, !isRunningAIAssist, !isScanningBatch else { return }
        var rows = batchItems
        var count = 0, manual = 0
        for i in rows.indices {
            let row = rows[i]
            rows[i].isSelected = false
            guard row.features.isDocument, !row.nameEdited, !row.userOverridden || row.localPlan != nil,
                  row.url.deletingLastPathComponent().lastPathComponent == "Documentos_Sin_Clasificar",
                  let key = DocumentAnalysis.fingerprint(row.url), let plan = LocalBatchPlan.entries[key],
                  categories.contains(where: { $0.name == plan.topic.category }) else { continue }
            rows[i].selectedCategory = plan.topic.category
            rows[i].selectedSubtopic = plan.topic.path
            rows[i].localPlan = plan
            rows[i].isSelected = true
            rows[i].renameEnabled = false
            rows[i].userOverridden = true
            rows[i].selectionRevision += 1
            count += 1
            if plan.topic == .manual { manual += 1 }
        }
        guard count > 0 else { batchProgressText = "No hay archivos pendientes que coincidan con la revisión local."; return }
        selectionTouched = true
        batchItems = rows
        batchProgressText = "Lote revisado: \(count - manual) clasificados y \(manual) para revisión manual sin aprendizaje. Se conservan nombres y copias."
    }

    func organizeSelectedBatchItems(approvedIDs: Set<UUID>? = nil, confirmLabels: Bool = false) async {
        guard !isOrganizingBatch else { return }
        if let approvedIDs {
            let eligible = Set(selectedReady.map(\.id))
            guard !approvedIDs.isEmpty, eligible == approvedIDs else {
                statusBanner = "La selección cambió. Revisa el lote de nuevo."
                return
            }
            // Exclude blocked items only after confirmation. Never promote them to manual decisions.
            var rows = batchItems
            for i in rows.indices { rows[i].isSelected = eligible.contains(rows[i].id) }
            batchItems = rows
        }
        guard canMoveSelection else {
            statusBanner = "Termina el análisis y confirma o desmarca los destinos pendientes."
            return
        }
        let targets = selectedReady
        guard !targets.isEmpty else { return }
        isOrganizingBatch = true
        batchMoveCancelRequested = false
        batchMoveTotalCount = targets.count
        batchMoveCurrentIndex = 0
        batchProgressText = "Preparando traslado de \(targets.count) archivos..."

        let destRoot = settings.destinationRootPath
        let dedupEnabled = settings.deduplicateBySHA256
        let keepSubfolders = preserveRelativeSubfolders
        var movedCount = 0
        var stagedCount = 0
        var dedupCount = 0
        var failedCount = 0
        var movedIDs: Set<UUID> = []
        var confirmations: [HybridClassifier.Confirmation] = []
        var learned = 0

        for (index, item) in targets.enumerated() {
            if batchMoveCancelRequested { break }
            batchMoveCurrentIndex = index + 1
            let pct = Int((Double(index + 1) / Double(max(1, targets.count))) * 100)
            batchProgressText = "Moviendo \(index + 1)/\(targets.count) (\(pct)%): \(item.filename)"

            let targetNewName = item.renameEnabled ? item.proposedFilename : nil
            let itemURL = item.url
            let itemCat = item.selectedCategory
            let plan = item.localPlan
            let audio = item.audioReview
            let itemSub: String?
            if keepSubfolders && !item.relativeFolder.isEmpty {
                if let baseSub = item.selectedSubtopic, !baseSub.isEmpty {
                    itemSub = "\(baseSub)/\(item.relativeFolder)"
                } else {
                    itemSub = item.relativeFolder
                }
            } else {
                itemSub = item.selectedSubtopic
            }

            // Run heavy copy + SHA-256 verification off the MainActor so the UI NEVER freezes!
            let moveResult: Result<(MoveRecord, StagedItem?), Error> = await Task.detached(priority: .userInitiated) {
                do {
                    if let audio {
                        guard FileOrganizerService.shared.isDestinationAvailable(rootPath: destRoot),
                              FileOrganizerService.shared.sha256Hex(of: itemURL) == audio.digest
                        else { throw CocoaError(.fileReadUnknown) }
                    }
                    if let plan {
                        guard FileOrganizerService.shared.isDestinationAvailable(rootPath: destRoot),
                              plan.matches(itemURL) else { throw CocoaError(.fileReadUnknown) }
                    }
                    let res = try FileOrganizerService.shared.organizeItem(
                        sourceURL: itemURL,
                        category: itemCat,
                        subtopic: itemSub,
                        newFilename: targetNewName,
                        destinationRootPath: destRoot,
                        wasAutoMoved: false,
                        deduplicateBySHA256: dedupEnabled && plan == nil && audio == nil
                    )
                    return .success(res)
                } catch {
                    return .failure(error)
                }
            }.value

            if case .success(let (record, maybeStaged)) = moveResult {
                // Preserved relative paths are storage details, not semantic labels.
                if let plan, !record.wasStaged, itemCat == plan.topic.category, item.selectedSubtopic == plan.topic.path {
                    classifier.addSubtopic(plan.topic.path, toCategory: itemCat)
                }
                let manual = item.selectedSubtopic == LocalBatchPlan.Topic.manual.path || plan?.topic == .manual
                if audio == nil && !manual && ((item.userOverridden && plan == nil) || (confirmLabels && approvedIDs?.contains(item.id) == true && !item.requiresReview && item.features.hasEvidence)) {
                    let acceptedAI = item.prediction.source == .hybridAI &&
                        item.prediction.category == item.selectedCategory &&
                        item.prediction.subtopic == item.selectedSubtopic
                    confirmations.append(.init(record: record, features: item.features,
                                               topic: item.selectedSubtopic, fromAI: acceptedAI))
                }
                moveHistory.insert(record, at: 0)
                if record.wasDeduplicated {
                    dedupCount += 1
                }
                if let s = maybeStaged {
                    stagedItems.append(s)
                    stagedCount += 1
                }
                movedCount += 1
                movedIDs.insert(item.id)
                // Remove moved item live from the list every 10 files so progress is visible immediately
                if movedCount % 10 == 0 {
                    learned += classifier.learnBatch(confirmations)
                    confirmations.removeAll(keepingCapacity: true)
                    batchItems.removeAll { movedIDs.contains($0.id) }
                    movedIDs.removeAll()
                    persist()
                }
            } else {
                failedCount += 1
            }
        }

        learned += classifier.learnBatch(confirmations)
        if !movedIDs.isEmpty {
            batchItems.removeAll { movedIDs.contains($0.id) }
        }
        if moveHistory.count > MoveRecord.historyLimit {
            moveHistory = Array(moveHistory.prefix(MoveRecord.historyLimit))
        }
        syncStatsFromClassifier()
        persist()
        refreshDriveStatus()

        let wasCancelled = batchMoveCancelRequested
        batchMoveCancelRequested = false
        isOrganizingBatch = false
        let dedupSuffix = dedupCount > 0 ? " · \(dedupCount) duplicados SHA-256 unificados" : ""
        if wasCancelled {
            batchProgressText = "⏹ Detenido por ti: \(movedCount) de \(targets.count) archivos movidos con verificación SHA-256\(dedupSuffix)."
        } else if stagedCount > 0 {
            batchProgressText = "✓ \(movedCount) archivos clasificados (\(stagedCount) en cola esperando tu disco externo)\(dedupSuffix)."
        } else {
            batchProgressText = "✓ \(movedCount) archivos movidos a \(settings.destinationRootPath)\(dedupSuffix)."
        }

        if learned > 0 { batchProgressText += " · Clasificaciones aprendidas: \(learned)." }
        if failedCount > 0 {
            batchProgressText += " · \(failedCount) sin trasladar. Revisa los archivos que siguen marcados."
        }
        if movedCount > 0 { backUpAfterOrganizing(Array(moveHistory.prefix(movedCount))) }
    }

    // MARK: - Staging Flush, Undo, Categories, Rules, Cloud Backup

    func flushStagedQueueIfPossible() {
        guard !stagedItems.isEmpty else { return }
        let (flushed, remaining) = organizer.flushStagedItems(stagedItems)
        if !flushed.isEmpty {
            stagedItems = remaining
            let transferred = Set(flushed.map { $0.id })
            moveHistory.removeAll { transferred.contains($0.id) }
            moveHistory.insert(contentsOf: flushed, at: 0)
            persist()
            refreshDriveStatus()
            statusBanner = "✓ \(flushed.count) archivos en cola fueron transferidos a \(organizer.destinationVolumeName(rootPath: settings.destinationRootPath))."
        }
    }

    /// Takes back a whole batch. Each file goes back outside the main thread, so the window keeps moving.
    /// Returns how many came back; the others stay in the history, still undoable.
    func undoRecords(_ ids: [UUID]) async -> Int {
        guard !isOrganizingBatch else { return 0 }
        var restoredCount = 0
        for id in ids {
            guard let record = moveHistory.first(where: { $0.id == id && !$0.undone }) else { continue }
            // Known before it lands: the watcher must not take it for a new download.
            watcher?.markAsKnown(URL(fileURLWithPath: record.sourcePath).lastPathComponent)
            let result = await Task.detached(priority: .userInitiated) {
                Result { try FileOrganizerService.shared.undoMove(record) }
            }.value
            guard case .success(let restored) = result else { continue }
            watcher?.markAsKnown(restored.lastPathComponent)
            if let index = moveHistory.firstIndex(where: { $0.id == id }) { moveHistory[index].undone = true }
            stagedItems.removeAll { $0.stagedPath == record.destinationPath }
            classifier.unlearnConfirmed(decisionID: id)
            didRestoreDiscarded(record, at: restored)
            restoredCount += 1
            if restoredCount % 10 == 0 { persist() }
        }
        syncStatsFromClassifier()
        persist()
        refreshDriveStatus()
        return restoredCount
    }

    func undoRecord(_ record: MoveRecord) {
        do {
            let restored = try organizer.undoMove(record)
            watcher?.markAsKnown(restored.lastPathComponent)
            if let idx = moveHistory.firstIndex(where: { $0.id == record.id }) {
                moveHistory[idx].undone = true
            }
            stagedItems.removeAll { $0.stagedPath == record.destinationPath }
            classifier.unlearnConfirmed(decisionID: record.id)
            didRestoreDiscarded(record, at: restored)
            syncStatsFromClassifier()
            persist()
            refreshDriveStatus()
            if record.wasDeduplicated, let service = record.originalInCloudTrash {
                statusBanner = "↩ Restaurado en \(service) como copia nueva: \(record.filename). El original sigue en la papelera de \(service)."
            } else {
                statusBanner = "↩ Restaurado al origen: \(record.filename)"
            }
        } catch {
            statusBanner = error.localizedDescription
        }
    }

    func addCategory(name: String, icon: String = "folder.fill", colorHex: String = "0A84FF") {
        classifier.addCategory(name, icon: icon, colorHex: colorHex)
        syncStatsFromClassifier()
        persist()
    }

    func deleteCategory(name: String) {
        classifier.deleteCategory(name)
        syncStatsFromClassifier()
        persist()
    }

    func addSubtopic(name: String, toCategory category: String) {
        classifier.addSubtopic(name, toCategory: category)
        syncStatsFromClassifier()
        rescoreUntouchedBatchItems()
        persist()
    }

    func deleteSubtopic(name: String, fromCategory category: String) {
        classifier.deleteSubtopic(name, fromCategory: category)
        syncStatsFromClassifier()
        persist()
    }

    func materializeCurrentStructureOnDisk() {
        do {
            let count = try organizer.materializeFolderTree(
                categories: categories,
                destinationRootPath: settings.destinationRootPath
            )
            statusBanner = count > 0
                ? "✓ Se crearon \(count) carpetas de tu estructura en \(settings.destinationRootPath)."
                : "✓ Todas las carpetas de tu estructura ya existen en \(settings.destinationRootPath)."
        } catch {
            statusBanner = error.localizedDescription
        }
    }

    func addExplicitRule(matchType: ExplicitRule.RuleMatchType, pattern: String, category: String, subtopic: String? = nil) {
        classifier.addExplicitRule(matchType: matchType, pattern: pattern, targetCategory: category, targetSubtopic: subtopic)
        syncStatsFromClassifier()
        persist()
    }

    func removeExplicitRule(id: UUID) {
        classifier.removeExplicitRule(id: id)
        syncStatsFromClassifier()
        persist()
    }

    /// First launch: the user chose the folders. Watching starts only now.
    func completeSetup(watchFolder: String, destination: String, aboutYou: String) {
        guard needsSetup, FirstLaunch.problem(watch: watchFolder, destination: destination) == nil else { return }
        settings.watchFolderPath = watchFolder
        settings.destinationRootPath = destination
        let context = aboutYou.trimmingCharacters(in: .whitespacesAndNewlines)
        if !context.isEmpty { settings.userContext = context }
        settings.hasCompletedSetup = true
        try? FileManager.default.createDirectory(atPath: destination, withIntermediateDirectories: true)
        batchSourcePath = watchFolder
        persist()
        needsSetup = false
        refreshDriveStatus()
        startWatcher()
        scanExistingDownloads()
    }

    func updateDestinationRoot(_ newPath: String) {
        settings.destinationRootPath = newPath
        persist()
        refreshDriveStatus()
    }

    func updateCloudMirrorPath(_ newPath: String) {
        settings.cloudMirrorFolderPath = newPath
        settings.cloudProvider = .localCloudFolder
        persist()
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        settings.launchAtLogin = enabled
        organizer.setLaunchAtLogin(enabled)
        persist()
    }

    // MARK: - Smart Cache Cleaner (Safe, Trash-first)

    func scanCaches() {
        guard !isScanningCaches else { return }
        isScanningCaches = true
        cacheStatusMessage = "Analizando cachés regenerables en tu Mac y en el disco externo..."
        let rootPath = settings.destinationRootPath
        Task.detached(priority: .userInitiated) {
            let found = CacheCleanerService.shared.scanCaches(organizedRootPath: rootPath)
            let totalBytes = found.reduce(Int64(0)) { $0 + $1.sizeBytes }
            let sizeStr = ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file)
            await MainActor.run {
                self.cacheItems = found
                self.isScanningCaches = false
                self.cacheStatusMessage = found.isEmpty
                    ? "✓ Tu Mac y tu disco no tienen cachés pesados pendientes."
                    : "Se detectaron \(found.count) cachés (\(sizeStr) recuperables). Nada se borra sin tu confirmación."
            }
        }
    }

    func cleanSelectedCaches() {
        let targets = cacheItems.filter { $0.isSelected }
        guard !targets.isEmpty, !isCleaningCaches else { return }
        isCleaningCaches = true
        cacheStatusMessage = "Enviando \(targets.count) cachés a la Papelera de macOS..."
        Task.detached(priority: .userInitiated) {
            let outcome = CacheCleanerService.shared.moveItemsToTrash(targets)
            let freedStr = ByteCountFormatter.string(fromByteCount: outcome.freedBytes, countStyle: .file)
            await MainActor.run {
                let trashedPaths = Set(targets.map { $0.path })
                self.cacheItems.removeAll { trashedPaths.contains($0.path) && !FileManager.default.fileExists(atPath: $0.path) }
                self.isCleaningCaches = false
                self.refreshDriveStatus()
                if outcome.errors.isEmpty {
                    self.cacheStatusMessage = "✓ \(outcome.trashedCount) cachés enviados a la Papelera (\(freedStr) liberables). Puedes restaurarlos desde la Papelera si lo necesitas."
                    self.statusBanner = "🧼 Limpieza Inteligente: \(outcome.trashedCount) cachés enviados a la Papelera (\(freedStr))."
                } else {
                    self.cacheStatusMessage = "✓ \(outcome.trashedCount) enviados a la Papelera (\(freedStr)) · \(outcome.errors.count) avisos: \(outcome.errors.first ?? "")"
                }
            }
        }
    }

    // MARK: - Smart Git Repo Cloud Exclusion (Lightweight REPO_EN_GIT.md Manifests)

    func scanGitReposForCloud() {
        guard !isScanningGitRepos else { return }
        isScanningGitRepos = true
        let rootPath = settings.destinationRootPath
        Task.detached(priority: .userInitiated) {
            let repos = CacheCleanerService.shared.discoverGitRepos(under: rootPath)
            await MainActor.run {
                self.discoveredGitRepos = repos
                self.isScanningGitRepos = false
            }
        }
    }

    func isGitRepoExcludedFromCloud(_ relativePath: String) -> Bool {
        settings.cloudExcludedGitRepoRelativePaths.contains(relativePath)
    }

    func toggleGitRepoCloudExclusion(_ relativePath: String) {
        if let idx = settings.cloudExcludedGitRepoRelativePaths.firstIndex(of: relativePath) {
            settings.cloudExcludedGitRepoRelativePaths.remove(at: idx)
        } else {
            settings.cloudExcludedGitRepoRelativePaths.append(relativePath)
        }
        persist()
    }

    func excludeHeavyRemoteGitRepos(minMB: Int64 = 50) {
        let minBytes = minMB * 1024 * 1024
        var updated = Set(settings.cloudExcludedGitRepoRelativePaths)
        var added = 0
        for repo in discoveredGitRepos where repo.hasRemote && repo.sizeBytes >= minBytes {
            if updated.insert(repo.relativePath).inserted {
                added += 1
            }
        }
        settings.cloudExcludedGitRepoRelativePaths = Array(updated).sorted()
        persist()
        statusBanner = added > 0
            ? "✓ \(added) repositorios pesados con respaldo en GitHub pasaron a Espejo Ligero en la nube."
            : "Todos los repositorios pesados con remoto GitHub ya estaban en Espejo Ligero."
    }

    // MARK: - SHA-256 Exact Duplicate Scanner & Unifier

    func scanDuplicates() {
        guard !isScanningDuplicates else { return }
        isScanningDuplicates = true
        duplicatesStatusMessage = "Calculando huellas SHA-256 en archivos con tamaño coincidente..."
        let rootPath = settings.destinationRootPath
        Task.detached(priority: .userInitiated) {
            let groups = CacheCleanerService.shared.scanExactDuplicates(under: rootPath)
            let waste = groups.reduce(Int64(0)) { $0 + $1.wastedBytes }
            let copies = groups.reduce(0) { $0 + $1.duplicatePaths.count }
            let wasteStr = ByteCountFormatter.string(fromByteCount: waste, countStyle: .file)
            await MainActor.run {
                self.duplicateGroups = groups
                self.isScanningDuplicates = false
                self.duplicatesStatusMessage = groups.isEmpty
                    ? "✓ No se encontraron duplicados exactos (SHA-256) fuera de tus repos Git."
                    : "Detectados \(groups.count) grupos (\(copies) copias exactas · \(wasteStr) recuperables). Tus repos .git nunca se tocan."
            }
        }
    }

    func unifySelectedDuplicates() {
        let targets = duplicateGroups.filter { $0.isSelected }
        guard !targets.isEmpty, !isUnifyingDuplicates else { return }
        isUnifyingDuplicates = true
        duplicatesStatusMessage = "Unificando duplicados y enviando copias redundantes a la Papelera..."
        Task.detached(priority: .userInitiated) {
            let outcome = CacheCleanerService.shared.trashRedundantDuplicates(targets)
            let freedStr = ByteCountFormatter.string(fromByteCount: outcome.freedBytes, countStyle: .file)
            await MainActor.run {
                let doneIds = Set(targets.map { $0.id })
                self.duplicateGroups.removeAll { doneIds.contains($0.id) }
                self.isUnifyingDuplicates = false
                self.refreshDriveStatus()
                self.duplicatesStatusMessage = "✓ \(outcome.trashedCount) copias exactas unificadas y enviadas a la Papelera (\(freedStr) liberados)."
                self.statusBanner = "🟣 SHA-256: \(outcome.trashedCount) duplicados exactos unificados (\(freedStr))."
            }
        }
    }

    // MARK: - Folder Coherence Auditor (Evaluador de Carpetas ya organizadas)

    func runFolderAudit(focusCategory: String? = nil) {
        guard !isAuditingFolders else { return }
        isAuditingFolders = true
        let scopeLabel = (focusCategory == nil || focusCategory == "Todos los pilares") ? "todo tu disco organizado" : focusCategory!
        auditStatusMessage = "Evaluando coherencia de archivos en \(scopeLabel) (protegiendo repos .git)..."
        let rootPath = settings.destinationRootPath
        let snapCats = classifier.categories
        let snapSamples = classifier.samples
        let snapRules = classifier.explicitRules

        Task.detached(priority: .userInitiated) {
            let auditClassifier = HybridClassifier(
                categories: snapCats,
                samples: snapSamples,
                explicitRules: snapRules
            )
            let found = FolderAuditorService.shared.auditOrganizedFolders(
                organizedRootPath: rootPath,
                focusCategory: focusCategory,
                classifier: auditClassifier
            )
            await MainActor.run {
                self.auditFindings = found
                self.isAuditingFolders = false
                self.auditStatusMessage = found.isEmpty
                    ? "✓ ¡Impecable! No se detectaron archivos fuera de lugar en \(scopeLabel)."
                    : "Se detectaron \(found.count) posibles archivos fuera de lugar en \(scopeLabel). Revisa y reubica en 1 clic o confirma si están bien."
            }
        }
    }

    func confirmAuditFindingIsCorrect(_ findingId: UUID) {
        guard !isRelocatingAudit, let idx = auditFindings.firstIndex(where: { $0.id == findingId }) else { return }
        let f = auditFindings[idx]
        classifier.learnConfirmed(
            decisionID: findingId, features: f.features,
            chosenCategory: f.currentCategory,
            chosenSubtopic: f.currentSubtopic,
            fromAI: false
        )
        auditFindings.remove(at: idx)
        syncStatsFromClassifier()
        persist()
        statusBanner = "✓ Confirmado: «\(f.filename)» se queda en \(f.currentCategory) (ML actualizado)."
    }

    func relocateSelectedAuditFindings() async {
        let targets = auditFindings.filter { $0.isSelected }
        guard !targets.isEmpty, !isRelocatingAudit else { return }
        isRelocatingAudit = true
        let destRoot = settings.destinationRootPath
        let dedupEnabled = settings.deduplicateBySHA256
        var moved = 0
        var doneIDs: Set<UUID> = []

        for (i, f) in targets.enumerated() {
            auditStatusMessage = "Reubicando \(i + 1)/\(targets.count): \(f.filename) → \(f.suggestedCategory)"
            let url = f.url
            let cat = f.suggestedCategory
            let sub = f.suggestedSubtopic
            let res: Result<(MoveRecord, StagedItem?), Error> = await Task.detached(priority: .userInitiated) {
                do {
                    return .success(try FileOrganizerService.shared.organizeItem(
                        sourceURL: url,
                        category: cat,
                        subtopic: sub,
                        newFilename: nil,
                        destinationRootPath: destRoot,
                        wasAutoMoved: false,
                        deduplicateBySHA256: dedupEnabled
                    ))
                } catch {
                    return .failure(error)
                }
            }.value

            if case .success(let (record, staged)) = res {
                moveHistory.insert(record, at: 0)
                if let staged = staged { stagedItems.append(staged) }
                if !record.wasDeduplicated {
                    classifier.learnConfirmed(decisionID: record.id, features: f.features,
                        chosenCategory: cat, chosenSubtopic: sub)
                }
                moved += 1
                doneIDs.insert(f.id)
            }
        }

        auditFindings.removeAll { doneIDs.contains($0.id) }
        if moveHistory.count > MoveRecord.historyLimit {
            moveHistory = Array(moveHistory.prefix(MoveRecord.historyLimit))
        }
        syncStatsFromClassifier()
        persist()
        refreshDriveStatus()
        isRelocatingAudit = false
        auditStatusMessage = "✓ \(moved) archivos reubicados con verificación SHA-256 (reversibles desde Historial)."
        statusBanner = "✓ Auditoría: \(moved) archivos reubicados a su carpeta correcta."
    }

    private func syncStatsFromClassifier() {
        categories = classifier.categories
        explicitRules = classifier.explicitRules
        totalSamples = classifier.samples.count
        totalAutoMoves = classifier.totalAutoMoves
        totalAICalls = classifier.totalAICalls
        totalUndos = classifier.totalUndos
        VoiceNoteRecorder.shared.updateVocabularyHints(from: categories)
    }

    private var pendingSettingsSave: Task<Void, Never>?

    /// For settings edited by typing or dragging: one save after a short pause instead of one per change.
    func persistSoon() {
        pendingSettingsSave?.cancel()
        pendingSettingsSave = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 800_000_000)
            guard !Task.isCancelled else { return }
            self?.persist()
        }
    }

    func flushPendingSettingsSave() {
        if pendingSettingsSave != nil { persist() }
    }

    func persist() {
        // Saves everything, including any settings change still waiting.
        pendingSettingsSave?.cancel()
        pendingSettingsSave = nil
        organizer.withBrainLock {
            // Keep what the MCP server saved meanwhile instead of overwriting it.
            absorbExternalBrainChanges()
            // A key emptied in the settings is removed from the Keychain too.
            for name in SecretName.allCases
            where settings[secret: name].isEmpty && !(organizer.secrets.cachedValue(name) ?? "").isEmpty {
                organizer.secrets.set("", for: name)
            }
            let snapshot = BrainSnapshot(
                processedDecisions: classifier.processedDecisions,
                categories: classifier.categories,
                samples: classifier.samples,
                explicitRules: classifier.explicitRules,
                moveHistory: moveHistory,
                stagedItems: stagedItems,
                totalAutoMoves: classifier.totalAutoMoves,
                totalAICalls: classifier.totalAICalls,
                totalUndos: classifier.totalUndos,
                settings: settings
            )
            guard organizer.saveSnapshot(snapshot) else { return }
            brainStamp = organizer.brainStamp()
            brainBase = BrainSyncBase(snapshot)
        }
    }
}

extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        let r = Double((int >> 16) & 0xFF) / 255.0
        let g = Double((int >> 8) & 0xFF) / 255.0
        let b = Double(int & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b)
    }
}

extension AppState {
    var selectedReady: [BatchTriageItem] {
        guard !isScanningBatch, !isRunningAIAssist, !readingDocuments, !isOrganizingBatch, pilotURLs.isEmpty else { return [] }
        return batchItems.filter { $0.isSelected && BatchSelection.ready.includes($0, visible: true) }
    }

    var canMoveSelection: Bool {
        !isScanningBatch && !isRunningAIAssist && !readingDocuments && !isOrganizingBatch &&
        pilotURLs.isEmpty && !batchItems.contains { $0.isSelected && ($0.requiresReview || $0.readingState == .reading) }
    }

    var pilotSummary: String {
        let checked = batchItems.filter { $0.validated && $0.pilotPrediction != nil }
        let total = checked.count
        let category = checked.filter { $0.pilotPrediction?.category == $0.selectedCategory }.count
        let path = checked.filter { $0.pilotPrediction?.category == $0.selectedCategory && $0.pilotPrediction?.subtopic == $0.selectedSubtopic }.count
        guard total > 0 else { return "0/\(pilotURLs.count) validados · Confirma el destino en la vista previa" }
        let reached = total >= 50 && category*100 > total*90 && path*100 > total*85
        return "\(total)/\(pilotURLs.count) · Categoría \(category*100/total) % · Ruta \(path*100/total) %" + (reached ? " · Meta superada" : "")
    }

    func validatePilot(_ id: UUID) {
        guard let i = batchItems.firstIndex(where: { $0.id == id }), pilotURLs.contains(batchItems[i].url),
              batchItems[i].pilotPrediction != nil, batchItems[i].readingState != .reading else { return }
        batchItems[i].validated = true
    }

    func endPilot() {
        guard !readingDocuments else { return }
        pilotURLs = []
        documentProgress = ""
        var items = batchItems
        for i in items.indices where items[i].pilotPrediction != nil {
            items[i].pilotPrediction = nil
            items[i].validated = false
            items[i].isSelected = false
        }
        batchItems = items
    }

    func cancelReadingDocuments() {
        documentTask?.cancel()
        documentProgress = "Terminando el documento actual…"
    }

    func startReadingDocuments(pilot: Bool, localOnly: Bool = false, titlesOnly: Bool = false, deepen: Bool = false) {
        guard !readingDocuments, !isScanningBatch, !isOrganizingBatch, !isRunningAIAssist,
              !batchItems.contains(where: { $0.readingState == .reading }) else { return }
        let docs = batchItems.filter { $0.features.isDocument }
        if pilot && pilotURLs.isEmpty {
            pilotURLs = Set(DocumentAnalysis.sample(docs.map(\.url)))
        }
        let targets = docs.filter {
            if deepen {
                return !pilot && pilotURLs.isEmpty && $0.requiresReview && $0.features.deepClue == nil &&
                    !$0.userOverridden && !$0.nameEdited && $0.readingState != .tooLarge &&
                    $0.features.parentPath.lowercased().contains("sin_clasificar")
            }
            if pilot { return pilotURLs.contains($0.url) && $0.pilotPrediction == nil }
            if titlesOnly { return $0.isSelected && !$0.nameEdited && $0.readingState != .tooLarge }
            if localOnly { return $0.readingState == .metadata }
            return $0.readingState != .tooLarge && !$0.features.hasEvidence
        }
        guard !targets.isEmpty else { return }
        let generation = scanGeneration
        readingDocuments = true
        documentTask = Task {
            let size = DocumentAnalysis.batchSize
            var completed = 0
            for start in stride(from: 0, to: targets.count, by: size) {
                for item in targets[start..<min(start + size, targets.count)] {
                    guard generation == scanGeneration else { return }
                    if Task.isCancelled { break }
                    documentProgress = "Tanda \(start/size+1) · \(completed + 1)/\(targets.count) · \(item.filename)"
                    await readDocument(item.id, pilot: pilot, titlesOnly: titlesOnly, deepen: deepen)
                    completed += 1
                }
                if Task.isCancelled { break }
                await Task.yield()
            }
            guard generation == scanGeneration else { return }
            if !deepen && !pilot && !titlesOnly && !Task.isCancelled && !selectionTouched && pilotURLs.isEmpty {
                var items = batchItems
                let readIDs = Set(targets.map(\.id))
                for i in items.indices where readIDs.contains(items[i].id) && !items[i].userOverridden {
                    items[i].isSelected = BatchSelection.confidence(0.80).includes(items[i], visible: true)
                }
                batchItems = items
            }
            documentProgress = Task.isCancelled ? "Detenido · \(completed)/\(targets.count)" : "Revisados \(completed)"
            readingDocuments = false
            documentTask = nil
        }
    }

    private func readDocument(_ id: UUID, force: Bool = false, pilot: Bool = false, titlesOnly: Bool = false, deepen: Bool = false) async {
        guard let idx = batchItems.firstIndex(where: { $0.id == id }), !isOrganizingBatch,
              batchItems[idx].readingState != .reading else { return }
        let original = batchItems[idx]
        let url = original.url
        batchItems[idx].readingState = .reading
        let cacheRoot = documentCache
        let result = await Task.detached(priority: .utility) {
            if deepen { return DocumentAnalysis.deepen(url, cacheRoot: cacheRoot) }
            return DocumentAnalysis.read(url, download: true, force: force, cacheRoot: cacheRoot)
        }.value
        guard let i = batchItems.firstIndex(where: { $0.id == id }) else { return }
        if titlesOnly {
            var row = batchItems[i]
            if result.features.hasEvidence {
                row.features = result.features
                if !row.nameEdited {
                    row.proposedFilename = SmartRenamer.shared.suggestLocalFilename(url: url,
                        features: result.features, category: row.selectedCategory, subtopic: row.selectedSubtopic, settings: settings)
                    row.renameEnabled = row.proposedFilename != nil
                }
            }
            row.readingState = result.state
            batchItems[i] = row
            return
        }
        var prediction = classifier.predictLocal(features: result.features)
        if !deepen && !pilot && pilotURLs.isEmpty && !isRunningAIAssist && !Task.isCancelled && settings.usesLocalModel &&
            !batchItems[i].userOverridden && batchItems[i].selectionRevision == original.selectionRevision &&
            settings.aiAutoAssistBelowConfidence && result.features.hasEvidence &&
            prediction.confidence >= 0.35 && prediction.confidence < settings.aiConfidenceThreshold,
           let ai = await classifier.assistWithAI(features: result.features, fileURL: url, settings: settings) {
            prediction = ai
            syncStatsFromClassifier()
        }
        guard let live = batchItems.firstIndex(where: { $0.id == id }) else { return }
        var current = batchItems[live]
        if pilot { current.pilotPrediction = prediction }
        current.features = result.features
        current.readingState = result.state
        if !current.userOverridden && current.selectionRevision == original.selectionRevision {
            current.prediction = prediction
            current.selectedCategory = prediction.category
            current.selectedSubtopic = prediction.subtopic
            if !deepen && !current.nameEdited {
                current.proposedFilename = prediction.suggestedFilename ?? SmartRenamer.shared.suggestLocalFilename(
                    url: url, features: result.features, category: prediction.category, subtopic: prediction.subtopic, settings: settings)
                current.renameEnabled = settings.smartRenameEnabled && current.proposedFilename != nil
            }
        }
        batchItems[live] = current
    }
}

extension AppState {
    func setBatchChecked(_ id: UUID, _ checked: Bool) {
        guard pilotURLs.isEmpty, !isOrganizingBatch, let i = batchItems.firstIndex(where: { $0.id == id }) else { return }
        selectionTouched = true
        batchItems[i].isSelected = checked
    }

    func selectBatch(_ selected: Bool) {
        selectBatch(selected ? .all : .none, visible: [])
    }

    /// Leaves marked exactly these files: the ones the user just approved.
    func selectBatch(exactly ids: Set<UUID>) {
        guard pilotURLs.isEmpty, !isOrganizingBatch, !isScanningBatch, !readingDocuments, !isRunningAIAssist else { return }
        selectionTouched = true
        var items = batchItems
        for i in items.indices { items[i].isSelected = ids.contains(items[i].id) }
        batchItems = items
    }

    func selectBatch(_ choice: BatchSelection, visible: Set<UUID>) {
        guard pilotURLs.isEmpty, !isOrganizingBatch, !isScanningBatch, !readingDocuments, !isRunningAIAssist else { return }
        selectionTouched = true
        var items = batchItems
        for i in items.indices {
            items[i].isSelected = choice.includes(items[i], visible: visible.contains(items[i].id))
        }
        batchItems = items
    }
}
