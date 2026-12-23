// Run with: Tests/run.sh ConfirmedLearning
import Foundation

@main
struct ConfirmedLearningTests {
    static func main() throws {
        let brain = HybridClassifier()
        let file = FileFeatures(filename: "factura.pdf", fileExtension: "pdf",
            isDirectory: false, fileSize: 7, sourceDomain: nil, tokens: ["factura"],
            contentTokens: [], devSignals: [], utiGroup: "document")
        let category = brain.categories[0].name
        func learn(_ id: UUID) -> Bool {
            brain.learnConfirmed(decisionID: id, features: file, chosenCategory: category)
        }
        let batch = HybridClassifier()
        var move = MoveRecord(filename: file.filename, sourcePath: "/source/factura.pdf",
            destinationPath: "/dest/factura.pdf", category: category,
            wasAutoMoved: false, wasStaged: false)
        func example() -> HybridClassifier.Confirmation {
            .init(record: move, features: file, topic: "Cursos", fromAI: false)
        }
        move.wasDeduplicated = true
        precondition(batch.learnBatch([example()]) == 0)
        move.wasDeduplicated = false
        move.undone = true
        precondition(batch.learnBatch([example()]) == 0)
        move.undone = false
        move.wasAutoMoved = true
        precondition(batch.learnBatch([example()]) == 0)
        move.wasAutoMoved = false
        move.wasStaged = true
        precondition(batch.learnBatch([example()]) == 0)
        move.wasStaged = false
        precondition(batch.learnBatch([example(), example()]) == 1)
        precondition(batch.samples.first?.subtopic == "Cursos")
        batch.unlearnConfirmed(decisionID: move.id)
        precondition(batch.samples.isEmpty && batch.learnBatch([example()]) == 0)
        let first = UUID(), second = UUID()
        precondition(!brain.learnConfirmed(decisionID: first, features: file, chosenCategory: " "))
        precondition(learn(first) && !learn(first) && learn(second))
        brain.unlearnConfirmed(decisionID: first)
        precondition(brain.samples.count == 1 && brain.samples[0].decisionID == second)
        precondition(!learn(first))
        let encoder = JSONEncoder(), decoder = JSONDecoder()
        var legacy = brain.samples[0]
        legacy.decisionID = nil
        let decoded = try decoder.decode(TrainingSample.self, from: encoder.encode(legacy))
        precondition(decoded.decisionID == nil)
        for _ in 0..<1200 { precondition(learn(UUID())) }
        precondition(brain.samples.count == 1200 && !learn(second))
        let snapshot = BrainSnapshot(processedDecisions: brain.processedDecisions,
            categories: brain.categories, samples: brain.samples, explicitRules: [],
            moveHistory: [], stagedItems: [], totalAutoMoves: 0, totalAICalls: 0,
            totalUndos: 1, settings: AppSettings.makeDefault())
        let restored = HybridClassifier()
        restored.reloadFromSnapshot(try decoder.decode(BrainSnapshot.self, from: encoder.encode(snapshot)))
        for id in [first, second] {
            precondition(!restored.learnConfirmed(decisionID: id, features: file, chosenCategory: category))
        }
        print("OK")
    }
}
