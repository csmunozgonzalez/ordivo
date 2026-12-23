import Foundation
@main struct VoiceBatchWorkflow {
    static func reject(_ work: () throws -> Void) {
        do { try work(); fatalError("Unexpected success") } catch {}
    }
    static func main() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at:root) }
        let src = root.appendingPathComponent("Audios_Voz/2026/2026-08-Agosto")
        let dest = root.appendingPathComponent("dest")
        let bin = root.appendingPathComponent("bin")
        for dir in [src,dest,bin] { try fm.createDirectory(at:dir,withIntermediateDirectories:true) }
        let sample = URL(fileURLWithPath:CommandLine.arguments[1])
        let sources = try ["a/nota.ogg","b/nota.ogg","c/otro.OGG"].map { name -> VoiceSource in
            let url = src.appendingPathComponent(name)
            try fm.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true)
            try fm.copyItem(at:sample,to:url)
            return try VoiceSource(url)
        }
        let bundle = URL(fileURLWithPath:CommandLine.arguments[2])
        let idx = try VoiceAnalysis.analyze(sources,bundle:bundle) { _ in }
        precondition(idx.count == 3 && idx.values.filter(\.duplicate).count == 2)
        let plan = try VoiceBatch(sources:sources,index:idx,folder:src,destinationRoot:dest)
        precondition(plan.entries.count == 3 && plan.destination.path.hasSuffix("2026/2026-08-Agosto/Ordivo"))
        reject { _ = try VoiceBatch(sources:sources,index:idx,folder:src,destinationRoot:src) }
        reject { _ = try VoiceBatch(sources:sources,index:[:],folder:src,destinationRoot:dest) }
        try plan.copyAll { _ in }
        try plan.copyAll { _ in }
        precondition(Set(plan.entries.map(\.target)).count == 3)
        let last = plan.entries.last!.target
        try Data("conflict".utf8).write(to:last)
        reject { try plan.copyAll { _ in } }
        let conflict = try String(contentsOf:last,encoding:.utf8)
        precondition(conflict=="conflict")
        var removed = 0
        reject { try plan.retire(progress:{_ in},trash:{ _ in removed += 1 }) }
        precondition(removed == 0)
        try fm.removeItem(at:last)
        try plan.copyAll { _ in }
        try plan.retire(progress:{_ in},trash:{ url in
            try fm.moveItem(at:url,to:bin.appendingPathComponent(UUID().uuidString))
            removed += 1
        })
        precondition(removed==3 && plan.entries.allSatisfy { fm.fileExists(atPath:$0.target.path) && !fm.fileExists(atPath:$0.source.url.path) })
        let large = root.appendingPathComponent("muestra")
        try fm.createDirectory(at:large,withIntermediateDirectories:true)
        var labels = [String:AudioReview]()
        var all = [VoiceSource]()
        for i in 0..<3091 {
            let url = large.appendingPathComponent("nota-\(i).ogg")
            try fm.copyItem(at:sample,to:url)
            let item = try VoiceSource(url)
            let topic: AudioReview.Topic = i<230 ? .work : i<780 ? .family : i<3037 ? .unknown : .empty
            labels[item.fingerprint] = AudioReview(topic:topic,seconds:1,duplicate:false,strong:i<230,digest:plan.entries[0].review.digest)
            all.append(item)
        }
        let big = try VoiceBatch(sources:all,index:labels,folder:large,destinationRoot:dest)
        precondition(big.counts == ["Por tema":230,"Tema por confirmar":550,"Por duración":2257,"Sin transcripción":54])
        try big.copyAll { _ in }
        let cache = root.appendingPathComponent("verified.json")
        try big.saveVerifiedIndex(to:cache)
        let both = try JSONDecoder().decode([String:AudioReview].self,from:Data(contentsOf:cache))
        precondition(both.count == 6182)
        var archived = 0
        try big.retire(progress:{_ in},trash:{ url in
            try fm.moveItem(at:url,to:bin.appendingPathComponent(url.lastPathComponent))
            archived += 1
        })
        precondition(archived == 3091)
        print("OK · 3091 audios de prueba, cuatro grupos y 6182 huellas")
        print("OK · modelo, duplicados, nombres, reintento, conflicto, verificación completa y retiro simulado")
    }
}
