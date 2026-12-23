import Foundation
import CryptoKit

struct VoiceBatchError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

struct VoiceSource {
    let url: URL
    let fingerprint: String
    init(_ url: URL) throws {
        guard url.pathExtension.lowercased() == "ogg", !url.pathComponents.contains(CleanupRecord.folder),
              let id = DocumentAnalysis.fingerprint(url) else {
            throw VoiceBatchError("No se pudo identificar \(url.lastPathComponent). Actualiza la carpeta.")
        }
        self.url = url
        fingerprint = id
    }
    func check() throws {
        guard DocumentAnalysis.fingerprint(url) == fingerprint else {
            throw VoiceBatchError("Cambió \(url.lastPathComponent). Vuelve a analizar la carpeta.")
        }
    }
}

enum VoiceAnalysis {
    static var cache: URL { FileOrganizerService.shared.appSupportDir.appendingPathComponent("voice-current.json") }
    static var model: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/superwhisper/models/argmaxinc/ctckit-pro/canary-1b-v2_474MB")
    }
    static func analyze(_ sources: [VoiceSource], bundle: URL = Bundle.main.bundleURL,
                        progress: @escaping (Int) -> Void) throws -> [String:AudioReview] {
        let fm = FileManager.default
        let py = "/opt/homebrew/bin/python3"
        let runner = bundle.appendingPathComponent("Contents/Resources/Audio/batch.py")
        let engine = bundle.appendingPathComponent("Contents/Helpers/VoiceEngine")
        guard fm.isExecutableFile(atPath:py), fm.isExecutableFile(atPath:"/opt/homebrew/bin/ffmpeg"),
              fm.isExecutableFile(atPath:engine.path), fm.fileExists(atPath:runner.path),
              fm.fileExists(atPath:model.appendingPathComponent("vocab.json").path) else {
            throw VoiceBatchError("Faltan herramientas de voz. Comprueba Python 3.11+, FFmpeg de Homebrew y el modelo local Canary de Superwhisper.")
        }
        let scratch = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at:scratch,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        defer { try? fm.removeItem(at:scratch) }
        let jobs = sources.map { [$0.fingerprint,$0.url.path] }
        try JSONEncoder().encode(jobs).write(to:scratch.appendingPathComponent("input.json"))
        let worker = Process()
        worker.executableURL = URL(fileURLWithPath:py)
        worker.arguments = ["-E","-s","-B",runner.path,engine.path,model.path]
        worker.currentDirectoryURL = scratch
        worker.standardOutput = FileHandle.nullDevice
        worker.standardError = FileHandle.nullDevice
        try worker.run()
        var last = -1
        while worker.isRunning {
            if Task.isCancelled {
                worker.terminate()
                worker.waitUntilExit()
                throw CancellationError()
            }
            if let text = try? String(contentsOf:scratch.appendingPathComponent("progress"),encoding:.utf8),
               let n = Int(text), n != last { last = n; progress(n) }
            Thread.sleep(forTimeInterval:0.3)
        }
        worker.waitUntilExit()
        guard worker.terminationStatus == 0 else {
            throw VoiceBatchError("No se completó el análisis. Revisa el acceso a los audios, la descarga de Drive y el modelo local.")
        }
        let data = try Data(contentsOf:scratch.appendingPathComponent("output.json"))
        let index = try JSONDecoder().decode([String:AudioReview].self,from:data)
        guard index.count == sources.count else { throw VoiceBatchError("El índice está incompleto.") }
        for source in sources {
            try source.check()
            guard index[source.fingerprint]?.digest.count == 64 else { throw VoiceBatchError("Falta una huella de audio.") }
        }
        return index
    }
}

extension AudioReview {
    var folderForAll: String {
        if duplicate { return "Copias adicionales" }
        if seconds == 0 { return "Sin transcripción/Duración desconocida" }
        if [.brief,.unknown,.empty].contains(topic) {
            let band = seconds <= 10 ? "Hasta 10 s" : seconds <= 30 ? "11 a 30 s" : seconds <= 60 ? "31 a 60 s" : "Más de 1 min"
            return (topic == .empty ? "Sin transcripción/" : "Por duración/") + band
        }
        return (ready ? "Por tema/" : "Tema por confirmar/") + topic.rawValue
    }
}

struct VoiceBatch {
    struct Entry: Identifiable {
        let source: VoiceSource
        let review: AudioReview
        let target: URL
        var id: String { source.fingerprint }
    }
    let entries: [Entry]
    let destination: URL
    let root: URL
    let sourceRoot: URL
    var counts: [String:Int] {
        Dictionary(grouping:entries,by: { String($0.review.folderForAll.split(separator:"/")[0]) }).mapValues(\.count)
    }
    init(sources:[VoiceSource], index:[String:AudioReview], folder:URL, destinationRoot:URL) throws {
        guard !sources.isEmpty, sources.count <= 10000 else { throw VoiceBatchError("Elige una carpeta con entre 1 y 10.000 audios OGG.") }
        let origin = folder.standardizedFileURL.resolvingSymlinksInPath()
        let base = destinationRoot.standardizedFileURL.resolvingSymlinksInPath()
        var dest = base.appendingPathComponent("Personal y Formación/Archivo Digital Personal/Notas de Voz")
        let parts = origin.pathComponents
        if let pos = parts.lastIndex(of:"Audios_Voz") {
            for part in parts.dropFirst(pos+1) { dest.appendPathComponent(part) }
        }
        dest.appendPathComponent("Ordivo")
        let a = origin.path.lowercased()+"/", b = dest.path.lowercased()+"/"
        guard !a.hasPrefix(b), !b.hasPrefix(a) else { throw VoiceBatchError("El destino y el origen deben estar en carpetas independientes.") }
        var seen = Set<String>(), inputs = Set<String>(), planned = [Entry]()
        for source in sources {
            try source.check()
            let resolved = source.url.resolvingSymlinksInPath()
            guard resolved.path.hasPrefix(origin.path+"/"), inputs.insert(resolved.path).inserted,
                  let review = index[source.fingerprint] else { throw VoiceBatchError("Hay audios sin analizar o fuera de la carpeta seleccionada.") }
            let relative = String(resolved.path.dropFirst(origin.path.count+1))
            let target = dest.appendingPathComponent(review.folderForAll).appendingPathComponent(relative)
            guard seen.insert(target.path.lowercased()).inserted else { throw VoiceBatchError("Dos archivos tienen la misma ruta de destino.") }
            planned.append(Entry(source:source,review:review,target:target))
        }
        entries = planned
        destination = dest
        root = base
        sourceRoot = origin
    }

    private func validate(_ e: Entry) throws {
        let fm = FileManager.default
        guard FileOrganizerService.shared.isDestinationAvailable(rootPath:root.path),
              fm.fileExists(atPath:root.path),
              e.target.resolvingSymlinksInPath().path == e.target.path,
              e.source.url.resolvingSymlinksInPath().path.hasPrefix(sourceRoot.path+"/") else {
            throw VoiceBatchError("Destino desconectado o ruta modificada. Comprueba el disco y las carpetas.")
        }
        try e.source.check()
    }

    private func verify(_ file:URL, against hash:String) throws {
        guard let id = DocumentAnalysis.fingerprint(file),
              FileOrganizerService.shared.sha256Hex(of:file) == hash,
              DocumentAnalysis.fingerprint(file) == id else {
            throw VoiceBatchError("Contenido diferente o inaccesible en \(file.lastPathComponent). No se sobrescribió.")
        }
    }

    private func copyOne(_ e:Entry) throws {
        try validate(e)
        let fm = FileManager.default
        let parent = e.target.deletingLastPathComponent()
        try fm.createDirectory(at:parent,withIntermediateDirectories:true)
        try validate(e)
        if fm.fileExists(atPath:e.target.path) {
            try verify(e.target,against:e.review.digest)
            return
        }
        let temp = parent.appendingPathComponent(".ordivo-\(UUID().uuidString).part")
        defer { try? fm.removeItem(at:temp) }
        try fm.copyItem(at:e.source.url,to:temp)
        try verify(temp,against:e.review.digest)
        try validate(e)
        guard renamex_np(temp.path,e.target.path,UInt32(RENAME_EXCL)) == 0 else {
            throw VoiceBatchError("No se pudo crear \(e.target.lastPathComponent) sin sobrescribir. Revisa el destino.")
        }
        try verify(e.target,against:e.review.digest)
    }

    // Each run can reuse complete copies. No source is removed during this phase.
    func copyAll(_ progress:(Int)->Void) throws {
        for (i,e) in entries.enumerated() {
            try Task.checkCancellation()
            try copyOne(e)
            progress(i+1)
        }
    }

    func saveVerifiedIndex(to url:URL) throws {
        var labels = [String:AudioReview]()
        for entry in entries {
            guard let key = DocumentAnalysis.fingerprint(entry.target) else { throw VoiceBatchError("No se pudo guardar el índice de destino.") }
            labels[entry.id] = entry.review
            labels[key] = entry.review
        }
        try JSONEncoder().encode(labels).write(to:url,options:.atomic)
    }

    func retire(progress:(Int)->Void, trash:(URL)throws->Void = { url in
        try FileManager.default.trashItem(at:url,resultingItemURL:nil)
    }) throws {
        // Verify the entire batch before the first removal, then recheck each pair at action time.
        for (i,e) in entries.enumerated() {
            try Task.checkCancellation()
            try validate(e)
            try verify(e.target,against:e.review.digest)
            try verify(e.source.url,against:e.review.digest)
            progress(i+1)
        }
        for (i,e) in entries.enumerated() {
            try Task.checkCancellation()
            try validate(e)
            try verify(e.target,against:e.review.digest)
            try e.source.check()
            try trash(e.source.url)
            progress(entries.count+i+1)
        }
    }
}
