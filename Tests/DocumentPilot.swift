import Foundation

// Read-only pilot. No AppState, watcher, moves, AI requests, cache writes or training.
@main
struct DocumentPilot {
    static func main() throws {
        guard CommandLine.arguments.count == 2 else { print("Indica una carpeta"); return }
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        let files = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles])
            .filter { FileFeatures.documentExtensions.contains($0.pathExtension.lowercased()) && DocumentAnalysis.fingerprint($0) != nil }
        let pilot = DocumentAnalysis.sample(files)
        let brain = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Ordivo/brain.json")
        let snapshot = try JSONDecoder().decode(BrainSnapshot.self, from: Data(contentsOf: brain))
        let classifier = HybridClassifier()
        classifier.reloadFromSnapshot(snapshot)
        var states: [String:Int] = [:], types: [String:Int] = [:], names = 0, review = 0, subs = 0
        for (i,url) in pilot.enumerated() {
            let result = DocumentAnalysis.read(url, download: true, cacheRoot: nil)
            let f = result.features
            let p = classifier.predictLocal(features: f)
            let name = SmartRenamer.shared.suggestLocalFilename(url: url, features: f, category: p.category, subtopic: p.subtopic, settings: snapshot.settings)
            precondition(f.hasEvidence || (name == nil && p.confidence <= 0.5 && p.subtopic == nil))
            if name != nil { names += 1 }
            if p.subtopic != nil { subs += 1 }
            if !f.hasEvidence || p.confidence < 0.65 || (f.subtopicScore(p.subtopic) ?? 1) < 0.65 { review += 1 }
            states[result.state.rawValue, default: 0] += 1
            types[f.fileExtension, default: 0] += 1
            if (i+1) % DocumentAnalysis.batchSize == 0 { print(i+1,states); fflush(stdout) }
        }
        print("Formatos",types,"Nombres",names,"Subcarpetas",subs,"Revisión",review)
    }
}
