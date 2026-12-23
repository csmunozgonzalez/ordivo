import Foundation

@main
struct DocumentWorkflowTests {
    @MainActor
    static func main() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let cache = root.appendingPathComponent(".cache")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let test = root.appendingPathComponent("2024-06-25_038.txt")
        try "marketing taller curso evento madrid".write(to: test, atomically: true, encoding: .utf8)
        let doc = DocumentAnalysis.read(test, download: false, cacheRoot: cache)
        precondition(doc.state == .metadata && !doc.features.hasEvidence)
        var settings = AppSettings.makeDefault()
        settings.aiProvider = .ollamaCloud
        precondition(!settings.usesLocalModel)
        settings.aiProvider = .ollama
        settings.ollamaModel = "model:cloud"
        precondition(!settings.usesLocalModel)
        settings.aiProvider = .none
        let snapshot = BrainSnapshot(categories: CategoryItem.defaults, samples: [], explicitRules: [],
            moveHistory: [], stagedItems: [], totalAutoMoves: 0, totalAICalls: 0, totalUndos: 0, settings: settings)
        let app = AppState(testSnapshot: snapshot, documentCache: cache)
        let p = app.classifier.predictLocal(features: doc.features)
        precondition(p.confidence <= 0.25 && p.subtopic == nil)
        precondition(SmartRenamer.shared.suggestLocalFilename(url: test, features: doc.features, category: p.category,
            subtopic: "Archivo Digital Personal", settings: settings) == nil)
        let read = DocumentAnalysis.read(test, download: true, cacheRoot: cache)
        precondition(read.state == .ready && read.features.hasEvidence)
        precondition(read.features.nameScore("Archivo_Digital_Personal.txt") == nil)
        precondition(read.features.nameScore("Marketing_Taller.txt") != nil)
        precondition(DocumentAnalysis.read(test, download: false, cacheRoot: cache).state == .cached)
        try "nuevos datos de contabilidad financiera".write(to: test, atomically: true, encoding: .utf8)
        precondition(DocumentAnalysis.read(test, download: false, cacheRoot: cache).state == .metadata)
        for i in 1...1036 {
            try "marketing digital taller curso".write(to: root.appendingPathComponent("\(i).txt"), atomically: true, encoding: .utf8)
        }
        let files = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
        let sample = DocumentAnalysis.sample(files)
        precondition(sample.count == 50 && Set(sample).count == 50 && sample == DocumentAnalysis.sample(files.reversed()))
        app.editDiscardMemory { $0.suggests = false }   // they are identical on purpose; DiscardWorkflow covers that
        app.scanExistingDownloads(customPath: root.path)
        while app.isScanningBatch { try await Task.sleep(nanoseconds: 10_000_000) }
        precondition(app.batchItems.count == 1037 && app.batchItems.allSatisfy { !$0.isSelected && $0.requiresReview })
        app.selectBatch(true)
        precondition(app.batchItems.filter(\.isSelected).count == 1037)
        var voice = app.batchItems[0]
        let digest = String(repeating: "a", count: 64)
        AudioReview(topic: .study, seconds: 75, duplicate: false, strong: true, digest: digest).apply(to: &voice)
        precondition(voice.isSelected && voice.proposedFilename?.hasPrefix("Estudios_01m15s_") == true)
        AudioReview(topic: .study, seconds: 75, duplicate: true, strong: true, digest: digest).apply(to: &voice)
        precondition(BatchSelection.audioGroup("Repetidos").includes(voice, visible: false))
        precondition(!BatchSelection.audioGroup("Estudios").includes(voice, visible: true))
        precondition(voice.requiresReview && !voice.isSelected && !voice.renameEnabled)
        precondition(!BatchSelection.ready.includes(voice, visible: true))
        precondition(!AudioReview(topic: .health, seconds: 35, duplicate: false, strong: true, digest: digest).ready)
        let first = app.batchItems[0].id
        let pair = Set([first, app.batchItems[1].id])
        app.selectBatch(.filtered, visible: pair)
        precondition(Set(app.batchItems.filter(\.isSelected).map(\.id)) == pair)
        app.selectBatch(.confidence(0.8), visible: pair)
        precondition(!app.batchItems.contains(where: \.isSelected))
        app.selectBatch(.pending, visible: pair)
        precondition(!app.canMoveSelection)
        app.selectBatch(false)
        app.startReadingDocuments(pilot: true)
        app.selectBatch(true)
        precondition(!app.canMoveSelection && app.pilotURLs.count == 50 && !app.batchItems.contains(where: \.isSelected))
        app.cancelReadingDocuments()
        while app.readingDocuments { await Task.yield() }
        app.startReadingDocuments(pilot: true)
        while app.readingDocuments { try await Task.sleep(nanoseconds: 10_000_000) }
        let rows = app.batchItems.filter { $0.pilotPrediction != nil }
        precondition(rows.count == 50 && rows.allSatisfy { $0.features.hasEvidence })
        for r in rows { app.validatePilot(r.id) }
        precondition(app.pilotSummary.contains("50/50") && app.pilotSummary.contains("100 %"))
        app.updateBatchSubtopic(itemId: rows[0].id, newSubtopic: "Corrección")
        precondition(app.pilotSummary.contains("49/50"))
        app.validatePilot(rows[0].id)
        precondition(app.pilotSummary.contains("98 %") && app.classifier.samples.isEmpty)
        app.endPilot()
        precondition(app.batchItems.allSatisfy { !$0.isSelected } && app.moveHistory.isEmpty)
        app.updateBatchRename(itemId: rows[0].id, newFilename: "Manual.txt", enabled: true)
        await app.deepInspectBatchItem(itemId: rows[0].id, force: true)
        let revised = app.batchItems.first { $0.id == rows[0].id }!
        precondition(revised.proposedFilename == "Manual.txt" && revised.selectedSubtopic == "Corrección")
        app.updateBatchCategory(itemId: first, newCategory: "Prueba única")
        app.selectBatch(.category("Prueba única"), visible: [])
        precondition(app.batchItems.filter(\.isSelected).map(\.id) == [first])
        app.selectBatch(.confirmed, visible: [first])
        precondition(app.batchItems.filter(\.isSelected).count == 1)
        var example = rows[1]
        example.prediction.confidence = 0.85
        example.selectedSubtopic = nil
        example.prediction.conflictNote = nil
        example.renameEnabled = false
        precondition(BatchSelection.confidence(0.80).includes(example, visible: true))
        precondition(!BatchSelection.confidence(0.90).includes(example, visible: true))
        precondition(!BatchSelection.confidence(0.80).includes(example, visible: false))
        example.selectedSubtopic = "Sin coincidencias"
        precondition(!BatchSelection.confidence(0.80).includes(example, visible: true))
        app.selectBatch(.none, visible: [])
        precondition(!app.batchItems.contains(where: \.isSelected))
        let renamer = SmartRenamer.shared
        precondition(renamer.documentHeading(text: "VIKTOR E. FRANKL\nEL HOMBRE EN BUSCA\nDE SENTIDO\nCon un prefacio", ext: "pdf", type: nil) == "EL HOMBRE EN BUSCA DE SENTIDO")
        precondition(renamer.documentHeading(text: "https://microsoft.com\n5c22544a 7ee6 B048", ext: "pptx", type: nil) == nil)
        precondition(renamer.documentHeading(text: "Hoja1\nCálculo del tamaño de muestra\nResultado:", ext: "xlsx", type: nil) == "Cálculo del tamaño de muestra")
        let header = "Espacio reservado para la DIAN\n11. Razón social\n12.Cód. Dirección\nseccional\n"
        let extractor = FeatureExtractor.shared
        let owner = extractor.dianCompany(in: header + "BRISAMAR S.A.S 2 0")
        precondition(owner == "brisamar")
        precondition(extractor.dianCompany(in: header + "OTRA S.A.S.\nProveedor BRISAMAR S.A.S.") == "otra")
        precondition(extractor.dianCompany(in: "Factura de BRISAMAR S.A.S.") == nil)
        var business = CategoryItem(name: "Empresas", icon: "", colorHex: "", keywords: [], extensions: [])
        business.subtopics = ["Brisamar"]
        let model = HybridClassifier(categories: [business, CategoryItem(name: "Finanzas y Legal", icon: "", colorHex: "", keywords: [], extensions: [])])
        model.addExplicitRule(matchType: .keyword, pattern: "Brisamar", targetCategory: "Empresas", targetSubtopic: "Brisamar")
        var tax = FileFeatures(filename: "12345678901.pdf", fileExtension: "pdf", isDirectory: false, fileSize: 100,
            sourceDomain: nil, tokens: [], contentTokens: ["impuesto", "periodo", "dian"], devSignals: [], utiGroup: "document")
        tax.documentType = .taxDIAN
        tax.dianCompany = owner
        let result = model.predictLocal(features: tax)
        precondition(result.category == "Empresas" && result.subtopic == "Brisamar")
        tax.dianCompany = "otra"
        precondition(model.predictLocal(features: tax).category == "Finanzas y Legal")
        app.selectBatch(.ready, visible: Set(app.batchItems.map(\.id)))
        precondition(app.canMoveSelection && app.batchItems.contains(where: \.isSelected))
        precondition(!app.batchItems.contains { $0.isSelected && $0.requiresReview })
        let cloudFolder = root.appendingPathComponent("Library/CloudStorage/GoogleDrive-Test/Documentos_Sin_Clasificar")
        try FileManager.default.createDirectory(at: cloudFolder, withIntermediateDirectories: true)
        let cloudURL = cloudFolder.appendingPathComponent("001.txt")
        try "universidad semestre estudiante curso".write(to: cloudURL, atomically: true, encoding: .utf8)
        let fresh = DocumentAnalysis.read(cloudURL, download: true, cacheRoot: cache)
        precondition(fresh.state == .ready)
        var fileStat = stat()
        precondition(lstat(cloudURL.path, &fileStat) == 0)
        let stable = cache.appendingPathComponent(DocumentAnalysis.fingerprint(cloudURL)!)
        let old = cache.appendingPathComponent(DocumentAnalysis.fingerprint(cloudURL, legacyDevice: Int64(fileStat.st_dev) - 5)!)
        try FileManager.default.moveItem(at: stable, to: old)
        let recovered = DocumentAnalysis.read(cloudURL, download: false, cacheRoot: cache)
        precondition(recovered.state == .cached && FileManager.default.fileExists(atPath: stable.path))
        try FileManager.default.removeItem(at: old)
        precondition(DocumentAnalysis.read(cloudURL, download: false, cacheRoot: cache).state == .cached)
        try "distinto contenido".write(to: cloudURL, atomically: true, encoding: .utf8)
        precondition(DocumentAnalysis.read(cloudURL, download: false, cacheRoot: cache).state == .metadata)
        var sampleFile = recovered.features
        sampleFile.parentPath = "Archivo/Documentos_Sin_Clasificar"
        sampleFile.fileExtension = "pdf"
        sampleFile.documentType = nil
        sampleFile.contentTokens = ["zzqx","xxqp"]
        sampleFile.tokens = []
        sampleFile.filename = "001.pdf"
        let tied = HybridClassifier(categories: ["Clientes", "Otros"].map {
            CategoryItem(name: $0, icon: "", colorHex: "", keywords: [], extensions: [])
        }).predictLocal(features: sampleFile)
        precondition(tied.category == "Otros" && tied.conflictNote != nil)
        sampleFile.contentTokens = ["autor","isbn","editorial","libro"]
        sampleFile.fileExtension = "xlsx"
        sampleFile.contentTokens = ["dias","trabajos","vida"]
        precondition(app.classifier.predictLocal(features: sampleFile).confidence < 0.65)
        sampleFile.documentType = .financialTemplate
        sampleFile.contentTokens = ["gastos","pasivo","ventas","inventario","dias"]
        precondition(app.classifier.predictLocal(features: sampleFile).subtopic != "Libros y Lectura/EPUB y PDF")
        let picked = app.selectedReady
        precondition(!picked.isEmpty)
        app.selectBatch(true)
        let readyIDs = Set(app.selectedReady.map(\.id))
        precondition(readyIDs.count < app.batchItems.count && !readyIDs.isEmpty)
        precondition(!app.selectedReady.contains(where: \.requiresReview))
        await app.organizeSelectedBatchItems(approvedIDs: [])
        precondition(app.moveHistory.isEmpty && app.batchItems.count == 1037)
        let matchModel = HybridClassifier(categories: [business])
        sampleFile.documentType = nil
        sampleFile.contentTokens = ["gelatina","escamas","marino","limon","fresa","saborizante","gelificante","moldes"]
        let decision = UUID()
        matchModel.learnConfirmed(decisionID: decision, features: sampleFile, chosenCategory: "Empresas", chosenSubtopic: "Brisamar")
        sampleFile.filename = "002.xlsx"
        let match = matchModel.predictLocal(features: sampleFile)
        precondition(match.subtopic == "Brisamar" && match.conflictNote != nil && match.confidence < 0.65)
        matchModel.unlearnConfirmed(decisionID: decision)
        precondition(matchModel.predictLocal(features: sampleFile).subtopic != "Brisamar")
        let shared = sampleFile.contentTokens
        func historic(_ extra: [String], _ topic: String = "Brisamar") -> TrainingSample {
            var f = sampleFile
            f.contentTokens = shared + extra
            return TrainingSample(filename: f.filename, category: "Empresas", subtopic: topic, features: f)
        }
        let firstRecord = historic(["limones","piñas","cuchara","salero"])
        let secondRecord = historic(["mezcla","frutas","jarra","vasos"])
        sampleFile.contentTokens += ["durazno","naranja","panela","vainilla"]
        func hint(_ samples: [TrainingSample]) -> Bool {
            HybridClassifier(categories: [business], samples: samples).predictLocal(features: sampleFile)
                .conflictNote == "Confirma el destino sugerido por similitud"
        }
        precondition(!hint([firstRecord,firstRecord]))
        precondition(hint([firstRecord,secondRecord]))
        precondition(!hint([firstRecord,secondRecord,historic(["vasos","platos","horno","aceite"], "Otro")]))
        sampleFile.fileExtension = "pdf"
        precondition(!hint([firstRecord,secondRecord]))
        let publication = "Prólogo índice capítulo editorial ISBN edición autor libro editorial referencias derechos"
        precondition(DeepDocumentClue.analyze(publication, pages: 100, ext: "pdf") == .publication)
        precondition(DeepDocumentClue.analyze("Historia clínica paciente identificación edad sexo EPS resultados de laboratorio", pages: 2, ext: "pdf") == .medical)
        precondition(DeepDocumentClue.analyze("Ejercicio calcule tasa interés cuota capital préstamo amortización mensual", pages: 0, ext: "xlsx") == .financeExercise)
        precondition(DeepDocumentClue.analyze("Extracto banco crédito interés tasa saldo cuota capital mensual periodo", pages: 0, ext: "xlsx") != .financeExercise)
        precondition(DeepDocumentClue.analyze("Cuota préstamo crédito tasa interés banco extracto", pages: 1, ext: "pdf") != .financeExercise)
        let localIndex = root.appendingPathComponent("index.json")
        try JSONEncoder().encode(["key": DeepDocumentClue.course]).write(to: localIndex)
        precondition(DocumentAnalysis.readDeepIndex(localIndex)["key"] == .course)
        try Data(#"{"key":"bad-route"}"#.utf8).write(to: localIndex)
        precondition(DocumentAnalysis.readDeepIndex(localIndex).isEmpty)
        let sampleText = root.appendingPathComponent("deep.txt")
        try "Ejercicio calcule tasa interés cuota capital préstamo amortización mensual".write(to: sampleText, atomically: true, encoding: .utf8)
        let analysis = DocumentAnalysis.deepen(sampleText, cacheRoot: cache)
        precondition(analysis.features.deepClue == .financeExercise)
        precondition(DocumentAnalysis.read(sampleText, download: false, cacheRoot: cache).features.deepClue == .financeExercise)
        try "Cambio de contenido sin relación con el anterior".write(to: sampleText, atomically: true, encoding: .utf8)
        precondition(DocumentAnalysis.read(sampleText, download: false, cacheRoot: cache).features.deepClue == nil)
        var foreignFormat = sampleFile
        foreignFormat.documentType = nil
        foreignFormat.dianCompany = nil
        foreignFormat.fileExtension = "xlsx"
        foreignFormat.contentTokens = shared
        let formatModel = HybridClassifier(categories: [business])
        for _ in 0..<3 {
            formatModel.learnConfirmed(decisionID: UUID(), features: foreignFormat, chosenCategory: "Empresas", chosenSubtopic: "Brisamar")
        }
        foreignFormat.fileExtension = "pdf"
        precondition(formatModel.predictLocal(features: foreignFormat).source != .localML)
        print("OK · evidencia profunda, caché, invalidación y aislamiento por formato")
        let restored = root.appendingPathComponent("restaurado.txt")
        let duplicate = MoveRecord(filename: restored.lastPathComponent, sourcePath: restored.path,
            destinationPath: test.path, category: "Otros", wasAutoMoved: false, wasStaged: false, wasDeduplicated: true)
        try "copia compartida".write(to: test, atomically: true, encoding: .utf8)
        let restoredURL = try FileOrganizerService.shared.undoMove(duplicate)
        let contents = try Data(contentsOf: restoredURL)
        let original = try Data(contentsOf: test)
        precondition(original == contents && restoredURL != test && MoveRecord.historyLimit > 1037)
        print("OK · restaurar sin retirar la copia compartida")
        print("OK · consenso, copias, formatos, discrepancias y rutas de lectura, estadística y renta")
        print("OK · lote mixto, confirmación caducada, similitud y deshacer")
        print("OK · migración, invalidación y clasificación de carpeta mixta")
        print("OK · DIAN, razón social y selección de listos")
        print("OK · selección, filtros, umbrales, nombres")
        print("OK · metadatos, lectura, caché, invalidación, 1037 filas, bloqueo, piloto, cancelación, validación y edición")
    }
}
