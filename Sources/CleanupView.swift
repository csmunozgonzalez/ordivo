import SwiftUI
import AppKit

struct CleanupView: View {
    @ObservedObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var items = [CleanupCandidate]()
    @State private var memory = CleanupMemory()
    @State private var selected = Set<String>()
    @State private var mode = 0
    @State private var kind = ""
    @State private var playback: Process?
    @State private var playing: URL?
    @State private var busy = true
    @State private var message = "Buscando frases breves y copias exactas locales…"
    @State private var pending = [CleanupCandidate]()
    @State private var trash: CleanupRecord?
    @State private var changed = false
    private let store = CleanupStore()

    private var filtered: [CleanupCandidate] {
        let source = mode == 1 ? items.filter { memory.protected($0) } : memory.suggestions(items)
        let scoped = source.filter { mode == 1 || ($0.kind == AudioReview.Topic.empty.rawValue) == (mode == 4) }
        return kind.isEmpty ? scoped : scoped.filter { $0.kind == kind }
    }

    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Text("Limpieza inteligente").font(.system(size: 24, weight: .bold))
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                Button("Cerrar") { dismiss() }.disabled(busy)
            }
            Picker("Vista",selection:$mode) {
                Text("Sugerencias").tag(0)
                Text("Por escuchar").tag(4)
                Text("Protegidos").tag(1)
                Text("Recuperación (\(memory.bin.count))").tag(2)
                Text("Preferencias").tag(3)
            }.pickerStyle(.segmented).labelsHidden()
            .onChange(of:mode) { _, _ in stopAudio(); selected.removeAll(); kind = "" }
            if mode <= 1 || mode == 4 {
                suggestions
            } else if mode == 2 {
                recovery
            } else {
                preferences
            }
            Text(message).font(.callout).foregroundStyle(.secondary).lineLimit(3)
        }
        .padding(20).frame(minWidth:730,idealWidth:820,minHeight:460,idealHeight:570)
        .disabled(busy).interactiveDismissDisabled(busy)
        .task {
            let rows = app.everyFile
            do {
                memory = try store.load()
                items = await Task.detached(priority:.utility) { CleanupCandidate.scan(rows) }.value
                message = "Solo se revisan audios analizados y copias exactas disponibles localmente. Nada se descarta automáticamente."
            } catch { message = "No se pudo leer el historial. \(error.localizedDescription)" }
            busy = false
        }
        .onDisappear { stopAudio(); if changed { app.scanExistingDownloads() } }
        .alert("¿Apartar \(pending.count) archivos?",isPresented:Binding(get:{ !pending.isEmpty },set:{ if !$0 { pending = [] } }),presenting:pending) { confirmed in
            Button("Apartar y aprender",role:.destructive) { stopAudio(); busy = true; Task { await park(confirmed) } }
            Button("Cancelar",role:.cancel) {}
        } message: { _ in
            Text("Saldrán de su ubicación actual y se guardarán en una carpeta oculta del mismo directorio. Drive puede sincronizar el cambio. Podrás restaurarlos desde Recuperación. No se libera espacio todavía.")
        }
        .confirmationDialog("¿Enviar a la papelera del sistema?",isPresented:Binding(get:{ trash != nil },set:{ if !$0 { trash = nil } }),titleVisibility:.visible) {
            if let record = trash {
                Button("Enviar \(record.original.lastPathComponent) a la papelera",role:.destructive) { recover(record,discard:true) }
            }
            Button("Cancelar",role:.cancel) {}
        } message: { Text("Ordivo dejará de gestionar su restauración. El cambio puede sincronizarse con Drive.") }
    }

    private var suggestions: some View {
        let rows = filtered
        let types = mode == 1 ? items.filter { memory.protected($0) } : memory.suggestions(items).filter { ($0.kind == AudioReview.Topic.empty.rawValue) == (mode == 4) }
        let chosen = rows.filter { selected.contains($0.id) }
        let size = chosen.reduce(Int64(0)) { $0 + $1.size }
        return VStack(alignment:.leading,spacing:8) {
            HStack {
                Picker("Tipo",selection:$kind) {
                    Text("Todos").tag("")
                    ForEach(Set(types.map(\.kind)).union(kind.isEmpty ? [] : [kind]).sorted(),id:\.self) { Text($0).tag($0) }
                }.frame(maxWidth:275).onChange(of:kind) { _, _ in stopAudio(); selected.removeAll() }
                Text("\(rows.count) archivos").foregroundStyle(.secondary)
                Spacer()
                if mode == 4 { Text("Sin voz reconocida. Revisa cada nota por separado.").font(.caption) }
                if mode == 0 {
                    Button("Marcar breves") { selected = Set(rows.filter { $0.priority && $0.witness == nil }.map(\.id)) }
                        .help("Frases claras de hasta cinco segundos. Comprueba el audio antes de descartar.")
                    Button("Marcar visibles") { selected = Set(rows.map(\.id)) }
                    Button("Ninguno") { selected.removeAll() }
                }
            }
            List(rows) { item in
                HStack {
                    if mode == 0 {
                        Toggle("",isOn:Binding(get:{ selected.contains(item.id) },set:{ on in
                            if on { selected.insert(item.id) } else { selected.remove(item.id) }
                        })).toggleStyle(DotCheck(showsLabel: false))
                    }
                    VStack(alignment:.leading,spacing:3) {
                        Text(item.url.lastPathComponent).font(.headline).lineLimit(1).help(item.url.path)
                        Text(item.kind + " · " + item.detail).font(.caption).foregroundStyle(.secondary)
                            .lineLimit(2).help(item.detail)
                    }
                    Spacer()
                    if item.url.pathExtension.lowercased() == "ogg" {
                        Button(playing == item.url ? "Detener" : "Escuchar") { play(item.url) }
                    } else {
                        Button("Abrir") { NSWorkspace.shared.open(item.url) }
                    }
                    if mode == 0 || mode == 4 {
                        if mode == 4 { Button("Descartar…") { pending = [item] } }
                        Button("Conservar") { keep([item]) }
                        Menu("Similares") {
                            Button("Conservar siempre este tipo") { rule(item.kind,.protect) }
                            Button("Sugerir limpieza de similares") { rule(item.kind,.suggest) }
                        }.fixedSize()
                    } else {
                        Button("Quitar protección") {
                            if memory.rules[item.kind] == .protect { message = "Cambia la regla de \(item.kind) en Preferencias." }
                            else { edit { $0.decisions[item.id] = nil } }
                        }
                    }
                }.padding(.vertical,4)
            }
            if mode == 0 {
                HStack {
                    Text("\(chosen.count) marcados · \(ByteCountFormatter.string(fromByteCount:size,countStyle:.file))")
                    Spacer()
                    Button("Conservar marcados") { keep(chosen) }.disabled(chosen.isEmpty)
                    Button("Descartar…",role:.destructive) { pending = chosen }.disabled(chosen.isEmpty)
                }
            }
        }
    }

    private var recovery: some View {
        VStack(alignment:.leading) {
            Text("Se pueden restaurar mientras sigan aquí. Tras 30 días podrás enviarlos a la papelera manualmente.").font(.callout)
            List(memory.bin.reversed()) { record in
                HStack {
                    VStack(alignment:.leading) {
                        Text(record.original.lastPathComponent).font(.headline)
                        Text(record.original.deletingLastPathComponent().path).lineLimit(1).truncationMode(.middle)
                        Text("Protegido hasta \(record.eligible.formatted(date:.abbreviated,time:.shortened))").font(.caption)
                    }
                    Spacer()
                    Button("Restaurar") { recover(record,discard:false) }
                    Button("Papelera…",role:.destructive) { trash = record }.disabled(Date() < record.eligible)
                }
            }
        }
    }

    private var preferences: some View {
        let kinds = Set(items.map(\.kind) + Array(memory.rules.keys) + memory.decisions.values.map(\.kind)).sorted()
        return VStack(alignment:.leading) {
            Text("Cada archivo cuenta una vez. Una diferencia de tres decisiones cambia la prioridad. Las reglas explícitas tienen preferencia y nunca autorizan un descarte.").font(.callout)
            List(kinds,id:\.self) { name in
                let votes = memory.decisions.values.filter { $0.kind == name }
                HStack {
                    VStack(alignment:.leading) {
                        Text(name)
                        Text("\(votes.filter(\.kept).count) conservados · \(votes.filter { !$0.kept }.count) apartados").font(.caption)
                    }
                    Spacer()
                    Menu(memory.rules[name] == .protect ? "Conservar siempre" : memory.rules[name] == .suggest ? "Sugerir limpieza" : "Aprender") {
                        Button("Conservar siempre") { rule(name,.protect) }
                        Button("Sugerir limpieza") { rule(name,.suggest) }
                        Button("Aprender de mis decisiones") { rule(name,nil) }
                    }.fixedSize()
                }
            }
        }
    }

    private func stopAudio() {
        if let playback, playback.isRunning { playback.terminate() }
        playback = nil
        playing = nil
    }
    private func play(_ url: URL) {
        let stop = playing == url
        stopAudio()
        guard !stop else { return }
        let player = Process()
        player.executableURL = URL(fileURLWithPath:"/opt/homebrew/bin/ffplay")
        player.arguments = ["-nostats","-loglevel","error","-nodisp","-autoexit","-protocol_whitelist","file","-f","ogg","-i",url.path]
        player.standardInput = FileHandle.nullDevice
        player.standardError = FileHandle.nullDevice
        player.terminationHandler = { finished in
            Task { @MainActor in
                guard playback === finished else { return }
                if finished.terminationStatus != 0 { message = "No se pudo reproducir. Comprueba la descarga del audio." }
                playback = nil
                playing = nil
            }
        }
        do {
            try player.run()
            playback = player
            playing = url
        } catch { NSWorkspace.shared.open(url) }
    }

    private func edit(_ block: (inout CleanupMemory) -> Void) {
        do {
            var copy = try store.load()
            block(&copy)
            try store.save(copy)
            memory = copy
            selected.removeAll()
            message = "Preferencia guardada en este Mac."
        } catch { message = error.localizedDescription }
    }
    private func rule(_ name:String,_ value:CleanupMemory.Rule?) { edit { $0.rules[name] = value } }
    private func keep(_ rows:[CleanupCandidate]) {
        edit { state in for row in rows { state.decisions[row.id] = .init(kind:row.kind,kept:true) } }
    }
    @MainActor private func park(_ rows:[CleanupCandidate]) async {
        let disk = store
        var done = Set<String>()
        for (index,item) in rows.enumerated() {
            message = "Comprobando \(index+1) de \(rows.count)…"
            do {
                try await Task.detached { try disk.park(item) }.value
                done.insert(item.id)
            } catch { continue }
        }
        changed = true
        items.removeAll { done.contains($0.id) }
        selected.removeAll()
        message = "\(done.count) apartados · \(rows.count - done.count) sin confirmar. Si hay errores, revisa el acceso, el archivo y la copia conservada."
        do { memory = try store.load() } catch { message = error.localizedDescription }
        busy = false
    }
    private func recover(_ record:CleanupRecord,discard:Bool) {
        busy = true
        let disk = store
        if !discard { app.prepareCleanupRestore(record.original) }
        Task { @MainActor in
            defer { busy = false }
            do {
                try await Task.detached { try disk.recover(record.id,trash:discard) }.value
                memory = try store.load()
                changed = true
                message = discard ? "Enviado a la papelera." : "Restaurado en su carpeta y protegido. Cierra para actualizar la lista."
            } catch { message = "Comprueba que el archivo esté disponible y el nombre original esté libre. \(error.localizedDescription)" }
        }
    }
}
