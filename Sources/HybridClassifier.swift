import Foundation
import AppKit

final class HybridClassifier {
    private(set) var categories: [CategoryItem]
    private(set) var processedDecisions: Set<UUID>
    private(set) var samples: [TrainingSample]
    private(set) var explicitRules: [ExplicitRule]
    private(set) var totalAutoMoves: Int
    private(set) var totalAICalls: Int
    private(set) var totalUndos: Int

    // Incremental Naive Bayes + TF-IDF statistics
    private var confirmedTerms: [String: Set<String>] = [:]
    private struct DocumentExample {
        let words: Set<String>
        let category: String
        let subtopic: String?
        let confirmed: Bool
    }
    private var examplesByFormat: [String: [DocumentExample]] = [:]
    private var postings: [String: [String: [Int]]] = [:]
    private var confirmedCounts: [String: Int] = [:]
    private var confirmedSubtopics: [String: [String: Double]] = [:]
    private var featureWeightsByCategory: [String: [String: Double]] = [:]
    private var totalWeightByCategory: [String: Double] = [:]
    private var docCountByCategory: [String: Int] = [:]
    private var featureDocFreq: [String: Int] = [:]
    private var vocabulary: Set<String> = []

    // Level-2 Subtopic (Tema) ML statistics keyed by "Category::Subtopic"
    private var subtopicFeatureWeights: [String: [String: Double]] = [:]
    private var subtopicDocCount: [String: Int] = [:]

    init(
        categories: [CategoryItem] = CategoryItem.defaults,
        processedDecisions: Set<UUID> = [],
        samples: [TrainingSample] = [],
        explicitRules: [ExplicitRule] = [],
        totalAutoMoves: Int = 0,
        totalAICalls: Int = 0,
        totalUndos: Int = 0
    ) {
        self.categories = categories
        self.samples = samples
        self.processedDecisions = processedDecisions.union(samples.compactMap { $0.decisionID })
        self.explicitRules = explicitRules
        self.totalAutoMoves = totalAutoMoves
        self.totalAICalls = totalAICalls
        self.totalUndos = totalUndos
        rebuildModel()
    }

    func reloadFromSnapshot(_ snapshot: BrainSnapshot) {
        self.categories = snapshot.categories.isEmpty ? CategoryItem.defaults : snapshot.categories
        self.samples = snapshot.samples
        processedDecisions = (snapshot.processedDecisions ?? []).union(samples.compactMap { $0.decisionID })
        self.explicitRules = snapshot.explicitRules
        self.totalAutoMoves = snapshot.totalAutoMoves
        self.totalAICalls = snapshot.totalAICalls
        self.totalUndos = snapshot.totalUndos
        rebuildModel()
    }

    func rebuildModel() {
        examplesByFormat = [:]
        postings = [:]
        confirmedTerms = [:]
        confirmedCounts = [:]
        confirmedSubtopics = [:]
        featureWeightsByCategory = [:]
        totalWeightByCategory = [:]
        docCountByCategory = [:]
        featureDocFreq = [:]
        vocabulary = []
        subtopicFeatureWeights = [:]
        subtopicDocCount = [:]

        for cat in categories {
            featureWeightsByCategory[cat.name] = [:]
            totalWeightByCategory[cat.name] = 0
            docCountByCategory[cat.name] = 0
        }

        for sample in samples {
            indexSample(sample)
        }
    }

    private func indexSample(_ sample: TrainingSample) {
        let cat = sample.category
        let f = sample.features
        if f.isDocument, f.hasEvidence, !sample.fromAI || sample.decisionID != nil {
            let words = Self.documentWords(f)
            if words.count >= 6 {
                let id = examplesByFormat[f.fileExtension]?.count ?? 0
                for word in words { postings[f.fileExtension, default: [:]][word, default: []].append(id) }
                examplesByFormat[f.fileExtension, default: []].append(DocumentExample(
                    words: words, category: cat, subtopic: sample.subtopic, confirmed: sample.decisionID != nil))
            }
        }
        if sample.decisionID != nil && sample.features.isDocument && sample.features.hasEvidence {
            confirmedCounts[cat, default: 0] += 1
            for (term, weight) in sample.features.allWeightedFeatures where term.hasPrefix("txt:") || term.hasPrefix("name:") || term.hasPrefix("doctype:") {
                confirmedTerms[cat, default: []].insert(term)
                if let sub = sample.subtopic {
                    confirmedSubtopics["\(cat)::\(sub)", default: [:]][term, default: 0] += weight
                }
            }
        }
        docCountByCategory[cat, default: 0] += 1
        var seenInDoc: Set<String> = []

        for (feat, weight) in sample.features.allWeightedFeatures {
            featureWeightsByCategory[cat, default: [:]][feat, default: 0] += weight
            totalWeightByCategory[cat, default: 0] += weight
            vocabulary.insert(feat)
            if !seenInDoc.contains(feat) {
                seenInDoc.insert(feat)
                featureDocFreq[feat, default: 0] += 1
            }
        }

        if let sub = sample.subtopic?.trimmingCharacters(in: .whitespacesAndNewlines), !sub.isEmpty {
            let key = "\(cat)::\(sub)"
            subtopicDocCount[key, default: 0] += 1
            for (feat, weight) in sample.features.allWeightedFeatures {
                subtopicFeatureWeights[key, default: [:]][feat, default: 0] += weight
            }
        }
    }

    func addCategory(_ name: String, icon: String = "folder.fill", colorHex: String = "0A84FF") {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        guard !categories.contains(where: { $0.name.caseInsensitiveCompare(trimmed) == .orderedSame }) else { return }
        categories.append(CategoryItem(name: trimmed, icon: icon, colorHex: colorHex, keywords: [], extensions: [], subtopics: []))
        rebuildModel()
    }

    func addSubtopic(_ subtopic: String, toCategory categoryName: String) {
        let trimmed = subtopic.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        guard let idx = categories.firstIndex(where: { $0.name == categoryName }) else { return }
        if !categories[idx].subtopics.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            categories[idx].subtopics.append(trimmed)
        }
    }

    func deleteSubtopic(_ subtopic: String, fromCategory categoryName: String) {
        guard let idx = categories.firstIndex(where: { $0.name == categoryName }) else { return }
        let prefix = subtopic + "/"
        categories[idx].subtopics.removeAll { $0 == subtopic || $0.hasPrefix(prefix) }
    }

    func subtopics(for categoryName: String) -> [String] {
        categories.first(where: { $0.name == categoryName })?.subtopics ?? []
    }

    func deleteCategory(_ name: String) {
        categories.removeAll { $0.name == name }
        explicitRules.removeAll { $0.targetCategory == name }
        rebuildModel()
    }

    func addExplicitRule(matchType: ExplicitRule.RuleMatchType, pattern: String, targetCategory: String, targetSubtopic: String? = nil) {
        let cleaned = pattern
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .lowercased()
        guard !cleaned.isEmpty else { return }
        explicitRules.removeAll { $0.matchType == matchType && $0.pattern == cleaned }
        let cleanSub = targetSubtopic?.trimmingCharacters(in: .whitespacesAndNewlines)
        explicitRules.append(ExplicitRule(
            matchType: matchType,
            pattern: cleaned,
            targetCategory: targetCategory,
            targetSubtopic: (cleanSub?.isEmpty == true) ? nil : cleanSub
        ))
    }

    func replaceDefaultCategories(_ newCategories: [CategoryItem]) {
        categories = newCategories
    }

    func removeExplicitRule(id: UUID) {
        explicitRules.removeAll { $0.id == id }
    }

    // Keep consumed IDs after eviction and undo to reject replayed confirmations.
    @discardableResult
    func learnConfirmed(decisionID: UUID, features: FileFeatures, chosenCategory: String,
                        chosenSubtopic: String? = nil, fromAI: Bool = false) -> Bool {
        let added = appendConfirmation(decisionID: decisionID, features: features, chosenCategory: chosenCategory,
                                       chosenSubtopic: chosenSubtopic, fromAI: fromAI)
        if added { finishConfirmations(1) }
        return added
    }

    private func appendConfirmation(decisionID: UUID, features: FileFeatures, chosenCategory: String,
                                    chosenSubtopic: String?, fromAI: Bool) -> Bool {
        let chosenCategory = chosenCategory.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !chosenCategory.isEmpty, processedDecisions.insert(decisionID).inserted else { return false }
        if !categories.contains(where: { $0.name == chosenCategory }) {
            addCategory(chosenCategory)
        }
        let cleanSub = chosenSubtopic?.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalSub = (cleanSub?.isEmpty == true) ? nil : cleanSub
        if let s = finalSub {
            addSubtopic(s, toCategory: chosenCategory)
        }
        // Keep last 1200 training samples so model stays fast and adapts to evolving habits
        let sample = TrainingSample(
            decisionID: decisionID,
            filename: features.filename,
            category: chosenCategory,
            subtopic: finalSub,
            features: features,
            timestamp: Date(),
            fromAI: fromAI
        )
        samples.append(sample)
        return true
    }

    private func finishConfirmations(_ count: Int) {
        guard count > 0 else { return }
        if samples.count > 1200 {
            samples.removeFirst(samples.count - 1200)
            rebuildModel()
        } else {
            for sample in samples.suffix(count) { indexSample(sample) }
        }
    }

    struct Confirmation {
        let record: MoveRecord
        let features: FileFeatures
        let topic: String?
        let fromAI: Bool
    }

    @discardableResult
    func learnBatch(_ confirmations: [Confirmation]) -> Int {
        var added = 0
        for entry in confirmations {
            let move = entry.record
            guard !move.undone, !move.wasAutoMoved, !move.wasDeduplicated, !move.wasStaged else { continue }
            if appendConfirmation(decisionID: move.id, features: entry.features, chosenCategory: move.category,
                                  chosenSubtopic: entry.topic, fromAI: entry.fromAI) { added += 1 }
        }
        finishConfirmations(added)
        return added
    }

    func unlearnConfirmed(decisionID: UUID) {
        guard let index = samples.firstIndex(where: { $0.decisionID == decisionID }) else { return }
        samples.remove(at: index)
        totalUndos += 1
        rebuildModel()
    }

    func recordAutoMove() {
        totalAutoMoves += 1
    }

    /// Undos made by the MCP server while the app was open.
    func recordExternalUndos(_ count: Int) {
        totalUndos += max(0, count)
    }

    func predictLocal(features: FileFeatures) -> PredictionResult {
        features.safePrediction(rawPrediction(features: features))
    }

    private func rawPrediction(features: FileFeatures) -> PredictionResult {
        // 0. Check recognized PersonProfile direct routing first (100% user-labeled face!)
        if features.recognizedPeople.count == 1,
           let personName = features.recognizedPeople.first,
           let profile = FaceRecognitionService.shared.profile(named: personName),
           categories.contains(where: { $0.name == profile.targetCategory }) {
            let sub = profile.targetSubtopic.isEmpty ? "Viajes y Fotos Personales/\(profile.name)" : profile.targetSubtopic
            addSubtopic(sub, toCategory: profile.targetCategory)
            let sceneExtra = features.photoScene.map { " · \($0.shortBadge)" } ?? ""
            return PredictionResult(
                category: profile.targetCategory,
                subtopic: sub,
                confidence: 0.93,
                source: .localML,
                reasons: ["👤 Rostro reconocido: \(profile.name)\(sceneExtra)"],
                topCandidates: buildCandidateList(primary: profile.targetCategory, primaryScore: 0.93),
                supportingExamples: max(2, profile.samples.count)
            )
        }

        // 1. Check explicit rules first (highest priority, 97% confidence)
        let foldedName = features.filename
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .lowercased()

        for idx in explicitRules.indices {
            let rule = explicitRules[idx]
            let matched: Bool
            switch rule.matchType {
            case .domain:
                matched = (features.sourceDomain?.lowercased().contains(rule.pattern) == true)
            case .keyword:
                matched = foldedName.contains(rule.pattern)
            case .fileExtension:
                matched = features.fileExtension.lowercased() == rule.pattern.replacingOccurrences(of: ".", with: "")
            }
            if matched && categories.contains(where: { $0.name == rule.targetCategory }) {
                explicitRules[idx].hitCount += 1
                let reason = "Regla (\(rule.matchType.rawValue): \(rule.pattern))"
                let candidates = buildCandidateList(primary: rule.targetCategory, primaryScore: 0.97)
                let resolvedSub = rule.targetSubtopic ?? predictSubtopic(features: features, inCategory: rule.targetCategory)
                return PredictionResult(
                    category: rule.targetCategory,
                    subtopic: resolvedSub,
                    confidence: 0.97,
                    source: .explicitRule,
                    reasons: [reason],
                    topCandidates: candidates,
                    supportingExamples: max(3, docCountByCategory[rule.targetCategory] ?? 3)
                )
            }
        }

        // A DIAN taxpayer can match an existing company root rule, not arbitrary filename rules.
        if features.documentType == .taxDIAN, features.hasEvidence,
           let company = features.dianCompany, !company.isEmpty,
           let rule = explicitRules.first(where: {
               $0.matchType == .keyword && $0.pattern == company &&
               $0.targetSubtopic?.lowercased() == company && $0.targetCategory.lowercased().contains("empresa")
           }), let sub = rule.targetSubtopic,
           categories.contains(where: { $0.name == rule.targetCategory && $0.subtopics.contains(sub) }) {
            return PredictionResult(category: rule.targetCategory, subtopic: sub, confidence: 0.92,
                source: .prior, reasons: ["DIAN · Razón social: \(sub) S.A.S.", "Coincide con el proyecto \(sub)"],
                topCandidates: buildCandidateList(primary: rule.targetCategory, primaryScore: 0.92), supportingExamples: 0)
        }
        if features.isDocument {
            var initial = documentPrediction(features)
            if features.deepClue == .project {
                initial.conflictNote = "Se menciona un proyecto. Confirma a quién pertenece el documento."
                initial.confidence = min(initial.confidence, 0.59)
                return initial
            }
            guard features.hasEvidence, features.parentPath.lowercased().contains("sin_clasificar"),
                  initial.confidence < 0.65, features.dianCompany?.isEmpty != false,
                  features.deepClue != .project, features.deepClue?.route == nil,
                  let hint = similarDocumentHint(features) else { return initial }
            return hint
        }

        // 2. Compute Prior Heuristic Scores + Local ML Scores (Naive Bayes + Weighted TF-IDF Cosine)
        let totalDocs = Double(samples.count)
        let hasMLData = samples.count >= 2
        let vocabSize = Double(max(1, vocabulary.count))
        let weightedFeats = features.allWeightedFeatures

        var combinedScores: [String: Double] = [:]
        var reasonMap: [String: [String]] = [:]
        var mlDominated: [String: Bool] = [:]

        for cat in categories {
            let (priorScore, priorReasons) = computePriorScore(features: features, category: cat)
            var score = priorScore
            var reasons = priorReasons

            if hasMLData, let catDocs = docCountByCategory[cat.name], catDocs > 0 {
                // Multinomial Naive Bayes with balanced class prior (prevents large classes like Recursos y Archivo from hijacking smaller pillars)
                let catTotalWeight = totalWeightByCategory[cat.name] ?? 0
                let catFeats = featureWeightsByCategory[cat.name] ?? [:]
                var nbLogScore = log(1.0 / Double(max(1, categories.count)))
                var cosineDot = 0.0
                var queryNorm = 0.0
                var matchedMLTokens: [String] = []

                for (feat, w) in weightedFeats {
                    let countInCat = catFeats[feat] ?? 0.0
                    let prob = (countInCat + 0.35) / (catTotalWeight + 0.35 * vocabSize)
                    nbLogScore += w * log(prob)

                    let df = Double(featureDocFreq[feat] ?? 0)
                    let idf = log(1.0 + (totalDocs + 1.0) / (df + 1.0))
                    let qw = w * idf
                    queryNorm += qw * qw
                    if countInCat > 0 {
                        let cw = countInCat * idf
                        cosineDot += qw * cw
                        if matchedMLTokens.count < 3 {
                            matchedMLTokens.append(prettyFeatureLabel(feat))
                        }
                    }
                }

                // Compute category vector norm for cosine similarity
                var catNorm = 0.0
                for (feat, cWeight) in catFeats {
                    let df = Double(featureDocFreq[feat] ?? 0)
                    let idf = log(1.0 + (totalDocs + 1.0) / (df + 1.0))
                    let v = cWeight * idf
                    catNorm += v * v
                }

                let cosineSim = (queryNorm > 0 && catNorm > 0) ? (cosineDot / (sqrt(queryNorm) * sqrt(catNorm))) : 0.0
                let mlWeightFactor = min(1.0, Double(catDocs) / 4.0)
                let mlBonus = (cosineSim * 6.5 + max(0.0, (nbLogScore + 24.0) / 16.0)) * (0.55 + 0.45 * mlWeightFactor)

                // Preserve strong entity/folder priors so 700 newly learned samples in one venture
                // (e.g. one company with 'estrategia'/'ventas') NEVER override an explicit parent lock like a studies folder!
                if priorScore >= 10.0 {
                    score = priorScore * 1.15 + mlBonus * 0.45
                } else {
                    score = priorScore * 0.92 + mlBonus * 0.95
                }
                if !matchedMLTokens.isEmpty && cosineSim > 0.14 && priorScore < 4.0 {
                    mlDominated[cat.name] = true
                    reasons = ["Aprendido por ML (\(matchedMLTokens.joined(separator: ", ")))"] + reasons.prefix(1)
                }
            }

            combinedScores[cat.name] = max(0.05, score)
            reasonMap[cat.name] = reasons
        }

        // Softmax normalization to clean probabilities
        let maxRaw = combinedScores.values.max() ?? 1.0
        let temperature = 2.4
        var expScores: [String: Double] = [:]
        var expSum = 0.0
        for (cat, raw) in combinedScores {
            let e = exp((raw - maxRaw) / temperature)
            expScores[cat] = e
            expSum += e
        }

        let ranked = expScores
            .map { PredictionResult.CandidateScore(category: $0.key, score: $0.value / max(0.0001, expSum)) }
            .sorted { $0.score > $1.score }

        let winner = ranked.first ?? PredictionResult.CandidateScore(category: "Otros", score: 0.4)
        let usedML = mlDominated[winner.category] == true
        let supportCount = docCountByCategory[winner.category] ?? 0

        // Calibrate confidence conservatively if no ML samples exist yet (so heuristics never blindly auto-move without learning)
        let calibratedConfidence: Double
        if usedML {
            calibratedConfidence = min(0.96, max(0.35, winner.score))
        } else if (reasonMap[winner.category]?.first?.hasPrefix("Carpeta de") == true) {
            calibratedConfidence = min(0.94, max(0.82, winner.score))
        } else {
            calibratedConfidence = min(0.76, max(0.28, winner.score))
        }

        let reasons = (reasonMap[winner.category] ?? []).isEmpty
            ? ["Clasificación general (\(features.utiGroup))"]
            : Array((reasonMap[winner.category] ?? []).prefix(2))

        // Detect Conflict ("Posible colado"): parent folder strongly points to one pillar,
        // while the file's own name/content strongly points to a DIFFERENT pillar!
        var conflictNote: String? = nil
        var finalConfidence = calibratedConfidence
        let parentPillarHint = detectParentPillarHint(parentPath: features.parentPath)
        let ownFilePillarHint = detectOwnFileStrongPillar(features: features)
        if let pHint = parentPillarHint, let fHint = ownFilePillarHint, pHint.pillarKey != fHint.pillarKey {
            conflictNote = "⚠️ Posible colado: carpeta «\(pHint.label)» vs. archivo «\(fHint.label)»"
            finalConfidence = min(finalConfidence, 0.58)
        }

        let predictedSub = predictSubtopic(features: features, inCategory: winner.category)

        return PredictionResult(
            category: winner.category,
            subtopic: predictedSub,
            confidence: finalConfidence,
            source: usedML ? .localML : .prior,
            reasons: reasons,
            topCandidates: Array(ranked.prefix(5)),
            supportingExamples: supportCount,
            conflictNote: conflictNote
        )
    }

    private static func documentWords(_ f: FileFeatures) -> Set<String> {
        Set(f.contentTokens.filter { $0.count >= 4 }).subtracting(
            ["documento","archivo","pagina","fecha","nombre","datos","total","general","informacion","derechos","reservados","todos","otros","formato","tabla","valor"])
    }

    // Compare a whole document with one example at a time. A legacy match is only a review hint.
    private func similarDocumentHint(_ f: FileFeatures) -> PredictionResult? {
        let words = Self.documentWords(f)
        guard words.count >= 6, let examples = examplesByFormat[f.fileExtension] else { return nil }
        guard let index = postings[f.fileExtension] else { return nil }
        // Rare vocabulary carries more weight than boilerplate shared across templates.
        func weight(_ word: String) -> Double {
            1 + log(Double(examples.count + 1) / Double((index[word]?.count ?? 0) + 1))
        }
        var overlap: [Int: Double] = [:]
        var hits: [Int: Int] = [:]
        for word in words {
            let w = weight(word)
            for id in index[word] ?? [] {
                hits[id, default: 0] += 1
                overlap[id, default: 0] += w
            }
        }
        let queryWeight = words.map(weight).reduce(0,+)
        var matches: [DocumentExample] = []
        var directMatches: [DocumentExample] = []
        for (id, count) in hits where count >= 6 {
            let example = examples[id]
            let nearCopy = count * 4 >= 3 * max(words.count, example.words.count)
            if !nearCopy {
                guard f.documentType == nil || f.documentType == .academicWork || f.documentType == .financialTemplate,
                      count >= 8, count * 3 >= max(words.count, example.words.count),
                      2 * (overlap[id] ?? 0) >= 0.48 * (queryWeight + example.words.map(weight).reduce(0,+)) else { continue }
            }
            if nearCopy { directMatches.append(example) }
            matches.append(example)
        }
        // Repeated copies must never count as independent supporting examples.
        if !directMatches.isEmpty { matches = directMatches }
        let confirmed = matches.filter(\.confirmed)
        let pool = confirmed.isEmpty ? matches : confirmed
        if directMatches.isEmpty && Set(pool.map(\.words)).count < 2 { return nil }
        guard let best = pool.first, pool.allSatisfy({ $0.category == best.category && $0.subtopic == best.subtopic }),
              let category = categories.first(where: { $0.name == best.category }),
              let topic = best.subtopic, category.subtopics.contains(topic) else { return nil }
        let why = confirmed.isEmpty ? "Historial antiguo · Revisa la coincidencia" : "Contenido similar a una corrección confirmada"
        return PredictionResult(category: best.category, subtopic: topic, confidence: 0.60,
            source: confirmed.isEmpty ? .prior : .localML, reasons: [why],
            topCandidates: buildCandidateList(primary: best.category, primaryScore: 0.60),
            supportingExamples: confirmed.count, conflictNote: "Confirma el destino sugerido por similitud")
    }

    // Five bounded channels. Missing evidence contributes zero, including absent training.
    private func documentPrediction(_ f: FileFeatures) -> PredictionResult {
        var blank = FileFeatures(filename: "", fileExtension: "", isDirectory: false,
            fileSize: 0, sourceDomain: nil, tokens: [], contentTokens: [], devSignals: [], utiGroup: "")
        var content = blank, name = blank, folder = blank
        content.contentTokens = f.contentTokens
        content.tokens = content.contentTokens
        content.documentType = f.hasEvidence ? f.documentType : nil
        name.filename = (f.filename as NSString).deletingPathExtension
        name.tokens = f.tokens
        let inbox = f.parentPath.lowercased().contains("sin_clasificar")
        if !inbox {
            folder.parentPath = f.parentPath
            folder.parentTokens = f.parentTokens
        }
        blank.fileExtension = f.fileExtension
        blank.sourceDomain = f.sourceDomain
        let terms = f.allWeightedFeatures.filter { $0.0.hasPrefix("txt:") || $0.0.hasPrefix("name:") || $0.0.hasPrefix("doctype:") }
        var ranking: [PredictionResult.CandidateScore] = []
        var explanations: [String:[String]] = [:]
        var learned: Set<String> = []
        let queryWords = Self.documentWords(f)
        var confirmedOverlap: [String: Int] = [:]
        if inbox, let examples = examplesByFormat[f.fileExtension] {
            for example in examples where example.confirmed {
                let overlap = queryWords.intersection(example.words).count
                if overlap >= 4 && overlap * 3 >= max(queryWords.count, example.words.count) {
                    confirmedOverlap[example.category] = max(confirmedOverlap[example.category] ?? 0, overlap)
                }
            }
        }
        for cat in categories {
            var score = 0.0
            var reasons: [String] = []
            for (channel, budget, label) in [(content, 0.45, "Contenido"), (name, 0.15, "Nombre"),
                                               (folder, 0.10, "Carpeta"), (blank, 0.05, "Metadatos")] {
                let (points, clues) = computePriorScore(features: channel, category: cat)
                guard points > 0.2 else { continue }
                if label == "Contenido" && f.documentType == .taxDIAN && !cat.name.lowercased().contains("finanza")
                    && categories.contains(where: { $0.name.lowercased().contains("finanza") }) { continue }
                score += budget * min(1, (points - 0.2) / 6)
                reasons.append(label + " · " + (clues.first ?? "afinidad temática"))
            }
            let weights = confirmedTerms[cat.name] ?? []
            let hits = inbox ? (confirmedOverlap[cat.name] ?? 0) : terms.filter { weights.contains($0.0) }.count
            if hits > 0 {
                let strength = min(1, Double(hits) / 4) * min(1, Double(confirmedCounts[cat.name] ?? 0) / 3)
                score += 0.25 * strength
                learned.insert(cat.name)
                reasons.append("Aprendizaje · \(hits) coincidencias")
            }
            explanations[cat.name] = reasons
            ranking.append(.init(category: cat.name, score: score))
        }
        ranking.sort { $0.score == $1.score ? $0.category < $1.category : $0.score > $1.score }
        let words = Set(f.contentTokens)
        if let route = f.inboxRoute,
           categories.contains(where: { $0.name == route.category && $0.subtopics.contains(route.path) }),
           (f.reviewedTopic?.path == route.path || learned.subtracting([route.category]).isEmpty) {
            return PredictionResult(category: route.category, subtopic: route.path, confidence: route.score,
                source: .prior, reasons: [route.reason],
                topCandidates: buildCandidateList(primary: route.category, primaryScore: route.score), supportingExamples: 0)
        }
        let reading = f.fileExtension == "pdf" && (!words.isDisjoint(with: ["isbn","editorial","edicion","books","diccionario"]) ||
            (words.contains("cerebro") && words.isDisjoint(with: ["agentes","milo","api","software","repositorio"])))
        let courseTitle = f.documentHeading?.lowercased().hasPrefix("diplomado ") == true
        let training = f.documentType != .diplomaCertificate && !words.contains("certifica") &&
            (words.contains("bootcamp") || words.contains("diplomado") || courseTitle)
        let personalRecord = words.contains("criminal") && words.contains("records") && words.contains("citizen")
        let familyBudget = f.fileExtension == "xlsx" && words.isSuperset(of: ["ingresos","gastos","deuda","planeados"])
        if f.parentPath.lowercased().contains("sin_clasificar"), f.hasEvidence, (reading || training || personalRecord || familyBudget),
           f.documentType != .taxDIAN, learned.isEmpty {
            let categoryKey = familyBudget ? "finanzas" : "personal"
            if let category = categories.first(where: { $0.name.lowercased().contains(categoryKey) }) {
                let topic = familyBudget ? nil : (training ? "Universidad y Cursos" : (personalRecord ? "Identidad y Documentos" : "Libros y Lectura/EPUB y PDF"))
                let sub = topic.flatMap { category.subtopics.contains($0) ? $0 : nil }
                let reason = familyBudget ? "Presupuesto de ingresos y gastos" : (training ? "Material de formación" : (personalRecord ? "Documento personal" : "Posible lectura de referencia"))
                let confidence = 0.60
                return PredictionResult(category: category.name, subtopic: sub, confidence: confidence, source: .prior,
                    reasons: [reason, "Confirmar destino"], topCandidates: buildCandidateList(primary: category.name, primaryScore: confidence),
                    supportingExamples: 0)
            }
        }
        let winner = ranking.first ?? .init(category: "Otros", score: 0)
        let margin = winner.score - (ranking.dropFirst().first?.score ?? 0)
        // Never let alphabetical order or an extension alone decide the destination.
        if inbox, (winner.score <= 0.05 || margin == 0),
           categories.contains(where: { $0.name == "Otros" }) {
            return PredictionResult(category: "Otros", subtopic: nil, confidence: 0, source: .prior,
                reasons: ["Sin destino claro · Revisar antes de organizar"],
                topCandidates: Array(ranking.prefix(5)), supportingExamples: 0,
                conflictNote: "No hay evidencia suficiente para elegir la carpeta")
        }
        // This is a decision score, not a measured success rate.
        var confidence = min(0.95, winner.score + min(0.25, margin))
        if margin < 0.08 || winner.score < 0.30 { confidence = min(confidence, 0.55) }
        var conflict: String?
        if !inbox,
           let parent = detectParentPillarHint(parentPath: f.parentPath), let own = detectOwnFileStrongPillar(features: f),
           parent.pillarKey != own.pillarKey {
            confidence = min(confidence, 0.58)
            conflict = "Carpeta \(parent.label) y contenido \(own.label) en conflicto"
        }
        let topic = predictSubtopic(features: f, inCategory: winner.category)
        if inbox, !learned.contains(winner.category), f.tokens.isEmpty {
            // A generic filename and a single topical word do not establish ownership.
            if f.documentType == nil || topic == nil {
                confidence = min(confidence, 0.60)
            }
            if let own = detectOwnFileStrongPillar(features: f),
               !winner.category.lowercased().contains(own.pillarKey) {
                conflict = "El tipo de documento y la categoría propuesta no coinciden"
                confidence = min(confidence, 0.58)
            }
        }
        if inbox && topic == nil && categories.contains(where: { $0.name == winner.category && !$0.subtopics.isEmpty }) {
            confidence = min(confidence, 0.60)
            conflict = conflict ?? "Falta confirmar la subcarpeta"
        }
        return PredictionResult(category: winner.category, subtopic: topic,
            confidence: confidence, source: learned.contains(winner.category) ? .localML : .prior,
            reasons: explanations[winner.category] ?? [], topCandidates: Array(ranking.prefix(5)),
            supportingExamples: confirmedCounts[winner.category] ?? 0, conflictNote: conflict)
    }

    /// Predicts best thematic subtopic inside a chosen category using learned ML weights + smart keyword cues
    func predictSubtopic(features: FileFeatures, inCategory categoryName: String) -> String? {
        guard features.hasEvidence else { return nil }
        let candidates = subtopics(for: categoryName)
        guard !candidates.isEmpty else { return nil }

        let useParent = !features.isDocument || !features.parentPath.lowercased().contains("sin_clasificar")
        let foldedName = (features.filename + " " + (useParent ? features.parentPath : ""))
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .lowercased()
        let tokenSet = Set(features.tokens + (useParent ? features.parentTokens : []) + features.contentTokens + features.visionLabels + features.devSignals)
        let weightedFeats = features.allWeightedFeatures

        // Direct entity-scoped subtopic routing when a file clearly belongs to a specific venture/company or academic program!
        let catLower = categoryName.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current).lowercased()
        let contentSet = Set(features.contentTokens)
        let contentFolded = features.contentTokens.joined(separator: " ")
        let allSemanticText = foldedName + " " + contentFolded
        if let routed = profileSubtopicRoute(features: features, candidates: candidates, catLower: catLower,
                                             foldedName: foldedName, tokenSet: tokenSet, contentSet: contentSet,
                                             allSemanticText: allSemanticText) {
            return routed
        }

        let extraAliases = Profile.subtopicAliases

        var bestSub: String? = nil
        var bestScore = 0.0

        let isSpreadsheetFile = ["xlsx", "xls", "csv", "numbers", "gsheet"].contains(features.fileExtension)
        let isAudioFile = features.utiGroup == "audio"

        for sub in candidates {
            var score = 0.0
            let key = "\(categoryName)::\(sub)"
            let foldedSub = sub
                .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
                .lowercased()

            if profileSkipsSubtopic(features: features, foldedSub: foldedSub, catLower: catLower, foldedName: foldedName,
                                    tokenSet: tokenSet, allSemanticText: allSemanticText, isSpreadsheetFile: isSpreadsheetFile,
                                    isAudioFile: isAudioFile, hasConfirmedSubtopic: confirmedSubtopics[key] != nil) {
                continue
            }

            // 1. Learned ML similarity for this exact Category::Subtopic
            if let learnedFeats = features.isDocument ? confirmedSubtopics[key] : subtopicFeatureWeights[key] {
                var dot = 0.0
                for (feat, w) in weightedFeats {
                    if let lw = learnedFeats[feat] {
                        dot += w * min(4.0, lw)
                    }
                }
                score += dot * 0.45
            }

            // 2. Direct subtopic name word match
            let scope = features.isDocument ? String(foldedSub.split(separator: "/").last ?? "") : foldedSub
            let subWords = scope.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { $0.count >= 3 }
            for sw in subWords {
                if features.isDocument && sw == features.fileExtension { continue }
                if foldedName.contains(sw) || tokenSet.contains(sw) {
                    score += 3.2
                }
            }

            // 3. Semantic alias match
            if let aliases = extraAliases[foldedSub] {
                for alias in aliases {
                    if foldedName.contains(alias) || tokenSet.contains(alias) || features.fileExtension == alias {
                        score += 2.6
                    }
                }
            }

            // 4. Apple Vision face cue for portrait/face themes
            if features.faceCount > 0 && (foldedSub.contains("rostro") || foldedSub.contains("foto") || foldedSub.contains("photo") || foldedSub.contains("face")) {
                score += 2.4
            }

            if score > bestScore {
                bestScore = score
                bestSub = sub
            }
        }

        return bestScore >= 1.8 ? bestSub : nil
    }

    private func computePriorScore(features: FileFeatures, category: CategoryItem) -> (Double, [String]) {
        var score = 0.2
        var reasons: [String] = []
        let catLower = category.name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current).lowercased()
        let isDevPillar = catLower.contains("ingenier") || catLower.contains("engineer") || catLower.contains("code") || catLower.contains("dev") || catLower.contains("labs")
        let isBusinessPillar = catLower.contains("empresa") || catLower.contains("negocio") || catLower.contains("business") || catLower.contains("work")
        let isClientPillar = catLower.contains("cliente") || catLower.contains("client") || catLower.contains("consultor")
        let isFinancePillar = catLower.contains("finanza") || catLower.contains("finance") || catLower.contains("banco") || catLower.contains("legal")
        let isPersonalPillar = catLower.contains("personal")
        let isResourcesPillar = catLower.contains("recurso") || catLower.contains("archivo") || catLower.contains("archive") || catLower.contains("media")

        let tokenSet = Set(features.tokens + features.parentTokens)
        let foldedName = features.filename
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .lowercased()
        let foldedParent = features.parentPath
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .lowercased()
        let combinedSearchText = foldedParent + " " + foldedName + " " + features.tokens.joined(separator: " ")

        profilePriorBoost(features: features,
                          pillars: (dev: isDevPillar, business: isBusinessPillar, client: isClientPillar,
                                    finance: isFinancePillar, personal: isPersonalPillar),
                          tokenSet: tokenSet, foldedName: foldedName, foldedParent: foldedParent,
                          combinedSearchText: combinedSearchText, score: &score, reasons: &reasons)

        // 2. Strong dev-project directory detection -> Ingeniería y Labs (unless already locked to Empresas/Clientes!)
        if isDevPillar && !features.devSignals.isEmpty {
            score += 6.2
            reasons.append("Proyecto/código (\(features.devSignals.first ?? "dev"))")
        }

        // 3. Extension match (lighter weight on Recursos y Archivo so it acts as fallback, not override!)
        if !features.fileExtension.isEmpty && category.extensions.contains(features.fileExtension) {
            score += isResourcesPillar ? 1.8 : 2.8
            reasons.append("Extensión .\(features.fileExtension)")
        }

        // 4. Filename & parent-folder keyword matches
        var matchedKeywords: [String] = []
        for kw in category.keywords {
            if tokenSet.contains(kw) || (kw.count >= 4 && foldedName.contains(kw)) {
                score += isResourcesPillar ? 1.7 : 2.6
                matchedKeywords.append(kw)
            }
        }
        if !matchedKeywords.isEmpty {
            reasons.insert("Coincidencia: \(matchedKeywords.prefix(2).joined(separator: ", "))", at: 0)
        }

        // 5. Subtopic word direct match (if filename/folder explicitly matches one of this pillar's subcarpetas!)
        for sub in category.subtopics {
            let foldedSub = sub.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current).lowercased()
            let subWords = foldedSub.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { $0.count >= 5 }
            for sw in subWords where tokenSet.contains(sw) {
                score += 2.2
                break
            }
        }

        // 6. Content keyword matches (PDFs, Office XML, JSON, text, Apple Vision OCR)
        // When filename has no descriptive words (e.g. 2026-08-03_014.pdf), weight extracted text/OCR strongly!
        if !features.contentTokens.isEmpty {
            let contentSet = Set(features.contentTokens)
            let contentBoost = features.tokens.isEmpty ? 3.0 : 1.7
            var matchedContent: [String] = []
            for kw in category.keywords where kw.count >= 4 && contentSet.contains(kw) {
                score += contentBoost
                matchedContent.append(kw)
            }
            if !matchedContent.isEmpty {
                reasons.insert("Contenido/OCR: \(matchedContent.prefix(3).joined(separator: ", "))", at: 0)
            }
        }

        // 7. Apple Vision smart cues (on-device Neural Engine, 0 tokens: faces + visual scene + EXIF GPS)
        if isPersonalPillar && features.utiGroup == "image" {
            if !features.recognizedPeople.isEmpty {
                score += 11.0
                reasons.insert("👤 Rostros: \(features.recognizedPeople.joined(separator: ", "))", at: 0)
            } else if features.faceCount > 0 {
                score += 4.2
                let label = features.faceCount == 1 ? "1 rostro detectado" : "\(features.faceCount) rostros detectados"
                reasons.append("Vision: \(label)")
            }
            if let scene = features.photoScene {
                switch scene {
                case .travelLandscape, .foodDining, .petAnimal, .groupEvent, .peoplePortrait:
                    score += 4.5
                    let gpsNote = features.hasGPSLocation ? " + GPS" : ""
                    reasons.append("Escena: \(scene.shortBadge)\(gpsNote)")
                default: break
                }
            }
        }
        if isResourcesPillar && features.photoScene == .screenshotUI && !isBusinessPillar {
            score += 4.0
            reasons.append("Escena: Captura de pantalla")
        }
        if isFinancePillar && features.visionLabels.contains(where: { $0.contains("receipt") || $0.contains("chart") }) {
            score += 2.0
            reasons.append("Vision: recibo/gráfico")
        }

        // 8. Source domain hints
        if let domain = features.sourceDomain {
            for kw in category.keywords where kw.count >= 4 && domain.contains(kw) {
                score += 3.2
                reasons.append("Origen: \(domain)")
                break
            }
            if isDevPillar && (domain.contains("github") || domain.contains("gitlab") || domain.contains("npmjs") || domain.contains("vercel") || domain.contains("cloud.google")) {
                score += 4.0
                reasons.append("Origen dev: \(domain)")
            }
        }

        return (score, reasons)
    }

    private func buildCandidateList(primary: String, primaryScore: Double) -> [PredictionResult.CandidateScore] {
        var list = [PredictionResult.CandidateScore(category: primary, score: primaryScore)]
        let others = categories.filter { $0.name != primary }.prefix(4)
        let rem = (1.0 - primaryScore) / Double(max(1, others.count))
        for c in others {
            list.append(PredictionResult.CandidateScore(category: c.name, score: rem))
        }
        return list
    }

    private func prettyFeatureLabel(_ raw: String) -> String {
        if raw.hasPrefix("domain:") { return "web \(raw.dropFirst(7))" }
        if raw.hasPrefix("ext:") { return ".\(raw.dropFirst(4))" }
        if raw.hasPrefix("name:") { return "\"\(raw.dropFirst(5))\"" }
        if raw.hasPrefix("dev:") { return "dev" }
        if raw == "vision:face_single" { return "👤 1 rostro" }
        if raw == "vision:face_group" { return "👥 varios rostros" }
        if raw == "vision:has_face" { return "👤 rostros" }
        if raw.hasPrefix("vision:") { return "👁 \(raw.dropFirst(7))" }
        if raw.hasPrefix("txt:") { return "texto \"\(raw.dropFirst(4))\"" }
        return raw
    }

    func topLearnedFeatures(for category: String, limit: Int = 8) -> [String] {
        guard let feats = featureWeightsByCategory[category] else { return [] }
        return feats
            .filter { !$0.key.hasPrefix("group:") && !$0.key.hasPrefix("kind:") && !$0.key.hasPrefix("bi:") }
            .sorted { $0.value > $1.value }
            .prefix(limit)
            .map { prettyFeatureLabel($0.key) }
    }

    func sampleCount(for category: String) -> Int {
        docCountByCategory[category] ?? 0
    }

    // MARK: - Optional Hybrid AI Reinforcement (Ollama Local / Google Gemini API)

    func assistWithAI(
        features: FileFeatures,
        fileURL: URL? = nil,
        voiceInstruction: String? = nil,
        settings: AppSettings
    ) async -> PredictionResult? {
        let catNames = categories.map { $0.name }
        let voiceTrimmed = voiceInstruction?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        if !features.hasEvidence && voiceTrimmed.isEmpty { return nil }
        // If AI is disabled, still resolve spoken instruction smartly via local matcher!
        if settings.aiProvider == .none {
            if !voiceTrimmed.isEmpty {
                return resolveVoiceInstructionLocally(voiceText: voiceTrimmed, features: features, fileURL: fileURL, settings: settings)
            }
            return nil
        }

        let catList = categories.map { c in
            c.subtopics.isEmpty ? c.name : "\(c.name) [subcarpetas: \(c.subtopics.joined(separator: ", "))]"
        }.joined(separator: "\n- ")

        let contextBlock = settings.userContext.trimmingCharacters(in: .whitespacesAndNewlines)
        let contextSection = contextBlock.isEmpty ? "" : """
        Contexto personal del usuario (respeta estas preferencias y relaciones de proyectos):
        \(contextBlock)

        """

        let voiceSection = voiceTrimmed.isEmpty ? "" : """
        INSTRUCCIÓN DIRECTA POR VOZ DEL USUARIO SOBRE ESTE ARCHIVO (PRIORIDAD MÁXIMA):
        "\(voiceTrimmed)"
        NOTA IMPORTANTE DE VOZ: Esta frase viene de reconocimiento de voz en español y puede tener ligeros errores fonéticos en nombres propios de proyectos o marcas\(Profile.voiceNameExamples). Empareja siempre con el nombre real del proyecto/cliente del usuario, elige la categoría y subcarpeta más precisa y genera un nombre limpio correcto.

        """

        let prompt = """
        Eres el motor de contexto inteligente de Ordivo en macOS. Clasifica este archivo eligiendo EXACTAMENTE UNA categoría principal y, si aplica, la subcarpeta más precisa de la estructura (puedes usar rutas anidadas con '/').

        \(contextSection)\(voiceSection)Estructura disponible:
        - \(catList)

        Archivo: \(features.filename)
        Carpeta origen (respeta la empresa, cliente o proyecto de esta ruta si aparece): \(features.parentPath.isEmpty ? "raíz" : features.parentPath)
        Es carpeta: \(features.isDirectory ? "Sí" : "No")
        Extensión: \(features.fileExtension.isEmpty ? "ninguna" : features.fileExtension)
        Dominio de descarga: \(features.sourceDomain ?? "desconocido")
        Señales de desarrollo: \(features.devSignals.joined(separator: ", "))
        Rostros detectados (Apple Vision): \(features.faceCount)
        Personas reconocidas por rostro: \(features.recognizedPeople.isEmpty ? "ninguna etiquetada" : features.recognizedPeople.joined(separator: ", "))
        Contexto visual de foto (Apple Vision + EXIF): \(features.photoScene?.displayName ?? "no aplica")\(features.hasGPSLocation ? " (con ubicación GPS)" : "")
        Etiquetas visuales (Apple Vision): \(features.visionLabels.joined(separator: ", "))
        Tipo de documento detectado (local/OCR): \(features.documentType?.displayName ?? "no identificado")
        Palabras extraídas del contenido/OCR: \(features.contentTokens.prefix(24).joined(separator: ", "))

        Nota importante: Si el nombre del archivo es genérico o solo una fecha (ej: 2026-08-03_014.pdf), NO te fíes ciegamente de la carpeta origen si el texto/OCR o la imagen adjunta muestran otra cosa \(Profile.aiDocumentExamples). Sugiere siempre un nombre descriptivo real de 2 a 5 palabras en español.

        Responde SOLO un JSON válido sin texto extra:
        {"category": "<nombre exacto de la categoría>", "subtopic": "<ruta exacta de subcarpeta o vacío>", "suggestedName": "<2 a 5 palabras descriptivas en español sin fecha ni extensión, ej: Comprobante Pago Wompi>", "confidence": 0.92, "reason": "<motivo breve en español>"}
        """

        let aiResult: PredictionResult?
        switch settings.aiProvider {
        case .none:
            aiResult = nil
        case .ollama:
            aiResult = await callOllama(
                baseURL: settings.ollamaBaseURL,
                model: settings.ollamaModel,
                apiKey: settings.ollamaKeyInUse,
                prompt: prompt,
                features: features,
                fileURL: fileURL,
                settings: settings,
                catNames: catNames,
                tagPrefix: "Ollama"
            )
        case .ollamaCloud:
            let effectiveBase = settings.ollamaCloudUseLocalProxy
                ? settings.ollamaBaseURL
                : settings.ollamaCloudBaseURL
            let effectiveKey = settings.ollamaCloudUseLocalProxy ? "" : settings.ollamaAPIKey
            aiResult = await callOllama(
                baseURL: effectiveBase,
                model: settings.ollamaCloudModel,
                apiKey: effectiveKey,
                prompt: prompt,
                features: features,
                fileURL: fileURL,
                settings: settings,
                catNames: catNames,
                tagPrefix: "Ollama Cloud"
            )
        case .gemini:
            aiResult = await callGemini(prompt: prompt, features: features, fileURL: fileURL, settings: settings, catNames: catNames)
        }

        if let res = aiResult {
            return features.safePrediction(res)
        }
        if !voiceTrimmed.isEmpty {
            return resolveVoiceInstructionLocally(voiceText: voiceTrimmed, features: features, fileURL: fileURL, settings: settings)
        }
        return nil
    }

    /// Instant offline fallback when routing a spoken user instruction without LLM
    func resolveVoiceInstructionLocally(
        voiceText: String,
        features: FileFeatures,
        fileURL: URL?,
        settings: AppSettings
    ) -> PredictionResult {
        let foldedVoice = voiceText
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .lowercased()
        let voiceTokens = Set(FeatureExtractor.shared.tokenize(voiceText))

        var bestCat = categories.first?.name ?? "Empresas"
        var bestSub: String? = nil
        var bestScore = -1.0

        for cat in categories {
            var catScore = 0.0
            let foldedCat = cat.name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current).lowercased()
            if foldedVoice.contains(foldedCat) { catScore += 6.0 }
            for kw in cat.keywords {
                if voiceTokens.contains(kw) || (kw.count >= 4 && foldedVoice.contains(kw)) {
                    catScore += 3.0
                }
            }
            var localBestSub: String? = nil
            var localBestSubScore = 0.0
            for sub in cat.subtopics {
                let foldedSub = sub.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current).lowercased()
                let subWords = foldedSub.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { $0.count >= 3 }
                var sScore = 0.0
                for w in subWords {
                    if foldedVoice.contains(w) || voiceTokens.contains(w) {
                        sScore += 4.0
                    }
                }
                if sScore > localBestSubScore {
                    localBestSubScore = sScore
                    localBestSub = sub
                }
            }
            let total = catScore + localBestSubScore
            if total > bestScore {
                bestScore = total
                bestCat = cat.name
                bestSub = localBestSubScore > 0 ? localBestSub : nil
            }
        }

        var suggestedName: String? = nil
        if let url = fileURL, SmartRenamer.shared.isSafeToAutoRename(features: features) {
            suggestedName = SmartRenamer.shared.formatFromAISuggestion(
                rawDescription: voiceText,
                url: url,
                features: features,
                style: settings.renameStyle
            )
        }

        return PredictionResult(
            category: bestCat,
            subtopic: bestSub ?? predictSubtopic(features: features, inCategory: bestCat),
            suggestedFilename: suggestedName,
            confidence: 0.92,
            source: .hybridAI,
            reasons: ["🎙 Voz: \"\(voiceText)\""],
            topCandidates: buildCandidateList(primary: bestCat, primaryScore: 0.92),
            supportingExamples: docCountByCategory[bestCat] ?? 0
        )
    }

    private func callOllama(
        baseURL: String,
        model: String,
        apiKey: String,
        prompt: String,
        features: FileFeatures,
        fileURL: URL?,
        settings: AppSettings,
        catNames: [String],
        tagPrefix: String
    ) async -> PredictionResult? {
        let trimmedBase = baseURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let isDirectCloudHost = trimmedBase.contains("ollama.com")
        let endpoint = isDirectCloudHost ? "\(trimmedBase)/api/chat" : "\(trimmedBase)/api/generate"
        guard let url = URL(string: endpoint) else { return nil }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 45
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let cleanKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanKey.isEmpty {
            req.setValue("Bearer \(cleanKey)", forHTTPHeaderField: "Authorization")
        }

        // Attach lightweight JPEG when using a Vision-Language model (for BOTH images AND page 1 of PDFs!)
        let lowerModel = model.lowercased()
        let isVisionModel = lowerModel.contains("vl") || lowerModel.contains("vision") || lowerModel.contains("llava") || lowerModel.contains("minicpm") || lowerModel.contains("gemma3") || lowerModel.contains("kimi")
        let supportsVisual = features.utiGroup == "image" || features.fileExtension == "pdf"
        let imageB64: String? = (isVisionModel && supportsVisual) ? fileURL.flatMap { Self.encodeLightweightVisualBase64(url: $0, ext: features.fileExtension) } : nil

        let body: [String: Any]
        if isDirectCloudHost {
            var userMsg: [String: Any] = ["role": "user", "content": prompt]
            if let b64 = imageB64 { userMsg["images"] = [b64] }
            body = [
                "model": model,
                "messages": [userMsg],
                "stream": false,
                "format": "json",
                "options": ["temperature": 0.1]
            ]
        } else {
            var genBody: [String: Any] = [
                "model": model,
                "prompt": prompt,
                "stream": false,
                "format": "json",
                "options": ["temperature": 0.1]
            ]
            if let b64 = imageB64 { genBody["images"] = [b64] }
            body = genBody
        }

        req.httpBody = try? JSONSerialization.data(withJSONObject: body)

        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return nil
            }
            let text: String?
            if let directResp = obj["response"] as? String {
                text = directResp
            } else if let msg = obj["message"] as? [String: Any], let content = msg["content"] as? String {
                text = content
            } else {
                text = nil
            }
            guard let rawText = text else { return nil }
            totalAICalls += 1
            return parseAIJSON(rawText, features: features, fileURL: fileURL, settings: settings, catNames: catNames, tag: "\(tagPrefix) (\(model))")
        } catch {
            return nil
        }
    }

    private static func encodeLightweightVisualBase64(url: URL, ext: String) -> String? {
        if ext.lowercased() == "pdf" {
            return FeatureExtractor.renderPDFFirstPageJPEG(url: url, maxDimension: 768)?.base64EncodedString()
        }
        guard let img = NSImage(contentsOf: url),
              let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let maxDim: CGFloat = 512
        let w = CGFloat(cg.width)
        let h = CGFloat(cg.height)
        let scale = min(1.0, maxDim / max(w, h))
        let tw = max(1, Int(w * scale))
        let th = max(1, Int(h * scale))
        guard let ctx = CGContext(
            data: nil,
            width: tw,
            height: th,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return nil }
        ctx.interpolationQuality = .medium
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: tw, height: th))
        guard let resized = ctx.makeImage() else { return nil }
        let rep = NSBitmapImageRep(cgImage: resized)
        guard let jpeg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.72]) else { return nil }
        return jpeg.base64EncodedString()
    }

    private func callGemini(prompt: String, features: FileFeatures, fileURL: URL?, settings: AppSettings, catNames: [String]) async -> PredictionResult? {
        let key = settings.geminiAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return nil }
        let model = settings.geminiModel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent?key=\(key)") else {
            return nil
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 18
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var partsPayload: [[String: Any]] = [["text": prompt]]
        if (features.utiGroup == "image" || features.fileExtension == "pdf"),
           let fURL = fileURL,
           let b64 = Self.encodeLightweightVisualBase64(url: fURL, ext: features.fileExtension) {
            partsPayload.append(["inline_data": ["mime_type": "image/jpeg", "data": b64]])
        }
        let body: [String: Any] = [
            "contents": [["parts": partsPayload]],
            "generationConfig": ["responseMimeType": "application/json", "temperature": 0.1]
        ]
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)

        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let candidates = obj["candidates"] as? [[String: Any]],
                  let content = candidates.first?["content"] as? [String: Any],
                  let parts = content["parts"] as? [[String: Any]],
                  let text = parts.first?["text"] as? String else {
                return nil
            }
            totalAICalls += 1
            return parseAIJSON(text, features: features, fileURL: fileURL, settings: settings, catNames: catNames, tag: "Gemini (\(model))")
        } catch {
            return nil
        }
    }

    private func parseAIJSON(
        _ raw: String,
        features: FileFeatures,
        fileURL: URL?,
        settings: AppSettings,
        catNames: [String],
        tag: String
    ) -> PredictionResult? {
        // Strip <think>...</think> blocks if reasoning cloud models emit them before JSON
        let stripped = raw.replacingOccurrences(of: #"<think>[\s\S]*?</think>"#, with: "", options: .regularExpression)
        guard let start = stripped.firstIndex(of: "{"),
              let end = stripped.lastIndex(of: "}") else { return nil }
        let jsonSlice = String(stripped[start...end])
        guard let data = jsonSlice.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let proposed = obj["category"] as? String else {
            return nil
        }
        let matchedCat = catNames.first(where: { $0.caseInsensitiveCompare(proposed) == .orderedSame })
            ?? catNames.first(where: { $0.lowercased().contains(proposed.lowercased()) })
            ?? "Otros"
        let rawSub = (obj["subtopic"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let subtopic = (rawSub?.isEmpty == true) ? nil : rawSub
        let rawSuggested = (obj["suggestedName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        var formattedRename: String? = nil
        if let desc = rawSuggested, !desc.isEmpty,
           SmartRenamer.shared.isSafeToAutoRename(features: features),
           let url = fileURL {
            formattedRename = SmartRenamer.shared.formatFromAISuggestion(
                rawDescription: desc,
                url: url,
                features: features,
                style: settings.renameStyle
            )
        }
        let conf = min(0.95, max(0.55, (obj["confidence"] as? Double) ?? 0.82))
        let reason = (obj["reason"] as? String) ?? "Sugerido por \(tag)"
        return PredictionResult(
            category: matchedCat,
            subtopic: subtopic,
            suggestedFilename: formattedRename,
            confidence: conf,
            source: .hybridAI,
            reasons: ["\(tag): \(reason)"],
            topCandidates: buildCandidateList(primary: matchedCat, primaryScore: conf),
            supportingExamples: docCountByCategory[matchedCat] ?? 0
        )
    }

    static func fetchLocalOllamaModels(baseURL: String, apiKey: String = "") async -> [String] {
        let trimmedBase = baseURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: "\(trimmedBase)/api/tags") else { return [] }
        var req = URLRequest(url: url)
        req.timeoutInterval = 5
        let cleanKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanKey.isEmpty {
            req.setValue("Bearer \(cleanKey)", forHTTPHeaderField: "Authorization")
        }
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let models = obj["models"] as? [[String: Any]] else {
            return []
        }
        return models.compactMap { $0["name"] as? String }
    }
}
