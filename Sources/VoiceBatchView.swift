import SwiftUI
import AppKit

struct VoiceBatchView: View {
    @ObservedObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var batch: VoiceBatch?
    @State private var job: Task<Void,Never>?
    @State private var status = "Se procesan todos los OGG del análisis actual, incluidos los que estén sin marcar o fuera del filtro."
    @State private var completed = 0
    @State private var total = 0
    @State private var copied = false
    @State private var retired = false
    @State private var confirm = false
    @State private var refresh = false
    @State private var version = UUID()
    @State private var group = ""
    private var busy: Bool { job != nil }
    private var rows: [BatchTriageItem] {
        app.batchItems.filter { !$0.isDirectory && $0.url.pathExtension.lowercased() == "ogg" }
    }
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Text("Organizar todos los audios").font(.system(size: 24, weight: .bold))
                Spacer()
                if busy { Button("Detener") { job?.cancel(); status = "Deteniendo al terminar el paso actual…" } }
                Button("Cerrar") { dismiss() }.disabled(busy)
            }
            Text("Origen · \(app.batchSourcePath)").textSelection(.enabled)
            Text("Destino · \(batch?.destination.path ?? app.settings.destinationRootPath)").textSelection(.enabled)
            Text("Se conservan los nombres, las subcarpetas y las copias repetidas. Se usa el modelo de voz local. Drive puede descargar archivos para leerlos.")
                .foregroundStyle(.secondary)
            if let batch {
                Picker("Grupo",selection:$group) {
                    Text("Todos (\(batch.entries.count))").tag("")
                    ForEach(batch.counts.keys.sorted(),id:\.self) { key in
                        Text("\(key) (\(batch.counts[key] ?? 0))").tag(key)
                    }
                }.pickerStyle(.menu)
                List(batch.entries.filter { group.isEmpty || $0.review.folderForAll.hasPrefix(group+"/") }) { entry in
                    HStack {
                        Text(entry.source.url.lastPathComponent).lineLimit(1).help(entry.source.url.path)
                        Spacer()
                        Text(entry.review.duration).monospacedDigit()
                        Text(entry.review.folderForAll).foregroundStyle(.secondary).help(entry.target.path)
                    }
                }
            } else {
                Spacer()
                Text("\(rows.count) audios OGG en la lista").font(.title3.bold())
                Text("Las propuestas dudosas se separan por tema provisional o por duración. Los audios sin transcripción se conservan en su propio grupo.").foregroundStyle(.secondary)
                Spacer()
            }
            if busy {
                ProgressView(value:Double(completed),total:Double(max(1,total)))
                Text("\(completed) de \(total)").monospacedDigit()
            }
            Text(status).textSelection(.enabled).lineLimit(4)
            HStack {
                if !copied && !retired {
                    Button(batch == nil ? "Analizar todos" : "Volver a analizar") { analyze(force:batch != nil) }
                    if let batch {
                        Button("Copiar y verificar los \(batch.entries.count)") { transfer(batch,remove:false) }.buttonStyle(PrimaryPill())
                    }
                }
                if copied, let batch {
                    Button("Ver en Finder") { NSWorkspace.shared.open(batch.destination) }
                    Spacer()
                    if !retired {
                        Button("Conservar ambas copias") { dismiss() }
                        Button("Retirar originales…",role:.destructive) { confirm = true }
                    }
                }
            }.disabled(busy)
        }
        .frame(minWidth:680,idealWidth:810,minHeight:430,idealHeight:560).padding(20)
        .interactiveDismissDisabled(busy)
        .onDisappear { if refresh { app.scanExistingDownloads() } }
        .alert("¿Enviar los \(batch?.entries.count ?? 0) originales a la papelera?",isPresented:$confirm) {
            Button("Retirar originales verificados",role:.destructive) { if let batch { transfer(batch,remove:true) } }
            Button("Cancelar",role:.cancel) {}
        } message: {
            Text("Afecta a todo el lote, aunque hayas filtrado la vista. Se volverán a comprobar las copias. Si el origen está en Drive, el cambio se sincroniza. La papelera no se vaciará.")
        }
    }

    @MainActor private func start(_ n:Int,_ text:String) -> (Int)->Void {
        total = n
        completed = 0
        status = text
        let token = UUID()
        version = token
        return { count in
            Task { @MainActor in
                if version == token && busy { completed = count }
            }
        }
    }
    @MainActor private func analyze(force:Bool) {
        let urls = rows.map(\.url)
        let folder = URL(fileURLWithPath:app.batchSourcePath)
        let destination = URL(fileURLWithPath:app.settings.destinationRootPath)
        let report = start(urls.count,"Analizando en el Mac. Puedes seguir trabajando mientras termina.")
        group = ""
        batch = nil
        job = Task.detached(priority:.utility) {
            do {
                let sources = try urls.map { try VoiceSource($0) }
                var index = force ? [:] : AudioReview.load()
                if !sources.allSatisfy({ index[$0.fingerprint] != nil }) {
                    index = try VoiceAnalysis.analyze(sources,progress:report)
                }
                try Task.checkCancellation()
                let plan = try VoiceBatch(sources:sources,index:index,folder:folder,destinationRoot:destination)
                let subset = Dictionary(uniqueKeysWithValues:plan.entries.map { ($0.id,$0.review) })
                try JSONEncoder().encode(subset).write(to:VoiceAnalysis.cache,options:.atomic)
                await MainActor.run {
                    refresh = true
                    batch = plan
                    status = "Revisa los grupos. Copiar incluye todos los audios y deja intactos los originales."
                    job = nil
                }
            } catch {
                let text = error is CancellationError ? "Análisis cancelado." : error.localizedDescription
                await MainActor.run { status = text; job = nil }
            }
        }
    }

    @MainActor private func transfer(_ plan:VoiceBatch,remove:Bool) {
        let n = plan.entries.count
        let report = start(remove ? 2*n : n,remove ? "Comprobando el lote y retirando los originales verificados…" : "Copiando y comprobando el contenido con SHA-256…")
        if remove { refresh = true }
        job = Task.detached(priority:.utility) {
            var count = 0
            func update(_ value:Int) { count = value; report(value) }
            do {
                if remove { try plan.retire(progress:update) }
                else { try plan.copyAll(update); try plan.saveVerifiedIndex(to:VoiceAnalysis.cache) }
                await MainActor.run {
                    copied = true
                    retired = remove
                    status = remove ? "\(n) originales enviados a la papelera. Las copias están en el destino." :
                        "\(n) copias verificadas. Todos los originales siguen en su ubicación."
                    job = nil
                }
            } catch {
                let done = remove ? max(0,count-n) : count
                let reason = error is CancellationError ? "Detenido." : error.localizedDescription
                await MainActor.run {
                    if remove && done > 0 { retired = true }
                    status = reason + (remove ? " \(done) de \(n) retirados. Cierra y revisa el origen antes de continuar." : " \(done) de \(n) verificados. Ningún original retirado. Puedes reintentar.")
                    job = nil
                }
            }
        }
    }
}
