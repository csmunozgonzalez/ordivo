import AppKit
import SwiftUI

// Search of organized files: accents and ñ in any encoding, dates, filters, people, code projects,
// text of documents, a missing disk, and tens of thousands of files without blocking the window.
@main
struct FileSearchWorkflow {
    static let fm = FileManager.default

    static func tag(_ url: URL, _ tags: [String]) throws {
        try (url as NSURL).setResourceValue(tags, forKey: .tagNamesKey)
    }

    @discardableResult
    static func make(_ path: String, in root: URL, tags: [String] = []) throws -> URL {
        let url = root.appendingPathComponent(path)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: url)
        if !tags.isEmpty { try tag(url, tags) }
        return url
    }

    static func names(_ hits: [SearchHit]) -> [String] {
        hits.map { $0.file.name.precomposedStringWithCanonicalMapping }
    }

    @MainActor
    static func main() async throws {
        let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let root = base.appendingPathComponent("Organizado")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }

        // 1. Dates: the name first, then the folder, then the system.
        let moved = ISO8601DateFormatter().date(from: "2026-08-03T12:00:00Z")
        func date(_ name: String, _ folders: [String] = []) -> SearchDate? {
            SearchDate.of(name: name, folders: folders, modified: moved)
        }
        precondition(date("2019-05-02_Contrato.pdf") == SearchDate(year: 2019, month: 5, day: 2))
        precondition(date("IMG_20190502_101010.jpg") == SearchDate(year: 2019, month: 5, day: 2))
        precondition(date("foto.jpg", ["Fotos", "2009", "2009-01-Enero"]) == SearchDate(year: 2009, month: 1))
        precondition(date("foto.jpg", ["2009", "2009-05-02 paseo", "copia"]) == SearchDate(year: 2009, month: 5, day: 2))
        precondition(date("foto.jpg", ["2016 12 amigos"]) == SearchDate(year: 2016))
        precondition(date("2038-01-18_Copia.pdf")?.year == 2026 && date("foto.jpg", ["2009", "2038"])?.year == 2009)
        precondition(date("2019-13-45.pdf")?.year == 2026 && date("141144482804.pdf")?.year == 2026)
        precondition(date("foto.jpg", ["2009b", "20091"])?.year == 2026)
        precondition(SearchDate.of(name: "sin fecha", folders: [], modified: nil) == nil)
        precondition(SearchDate(year: 2009, month: 1).display == "enero de 2009")
        precondition(SearchDate(year: 2019, month: 5, day: 2).display == "2 may 2019")
        print("OK · fechas")

        // 2. The same name in NFC and NFD, found with and without accents, in upper and lower case.
        let composed = "Año señalización".precomposedStringWithCanonicalMapping
        let decomposed = "Camión pequeño".decomposedStringWithCanonicalMapping
        precondition(Array(composed.utf8) != Array(composed.decomposedStringWithCanonicalMapping.utf8))
        try make("Documentos/Planos/\(composed).pdf", in: root)
        try make("Documentos/Planos/\(decomposed).pdf", in: root)
        let person = "Begoña"
        try make("Fotos/Álbum/2009/2009-01-Enero/2009-01-15_Paseo.jpg", in: root,
                 tags: ["Fotos", "Álbum", person.decomposedStringWithCanonicalMapping])
        try make("Fotos/Álbum/2012/2012-07-01_Playa.mov", in: root, tags: [person.precomposedStringWithCanonicalMapping])
        try make("Fotos/Álbum/2012/2012-07-02_Playa.jpg", in: root)
        try make("Documentos/Contratos/2021-03-04_Declaracion_De_Renta.pdf", in: root)
        try make("Documentos/Contratos/Resumen semanal.docx", in: root)
        try make("Documentos/Contratos/Ana.docx", in: root)
        // Not results: hidden files, locks, generated folders, links.
        try make("Documentos/.oculto.pdf", in: root)
        try make("Documentos/~$Resumen.docx", in: root)
        try make("Documentos/node_modules/paquete/indice.js", in: root)
        try fm.createSymbolicLink(at: root.appendingPathComponent("Documentos/enlace.pdf"),
                                  withDestinationURL: root.appendingPathComponent("Documentos/Contratos/Ana.docx"))
        // A code project is one result. A stray package.json in Ordivo's own tree hides nothing.
        try make("Codigo/Apps/tienda/package.json", in: root)
        try make("Codigo/Apps/tienda/src/pagina.tsx", in: root)
        try make("Codigo/Apps/package.json", in: root)
        try make("Codigo/Apps/notas.md", in: root)

        let index = try FileSearchScanner.scan(rootPath: root.path, structure: ["Codigo", "Codigo/Apps"])
        precondition(index.files.count == 11, "\(index.files.map(\.path))")
        func find(_ query: String, _ filter: SearchFilter = SearchFilter()) -> [String] { names(index.search(query, filter: filter)) }

        for query in ["año señalización", "ANO SENALIZACION", composed, composed.decomposedStringWithCanonicalMapping, "señaliz"] {
            precondition(find(query) == [composed + ".pdf"], query)
        }
        for query in ["camión pequeño", "camion pequeno", decomposed, decomposed.precomposedStringWithCanonicalMapping] {
            precondition(find(query) == ["Camión pequeño.pdf"], query)
        }
        print("OK · tildes y ñ en NFC y NFD")

        // 3. Words in any order, across name, folder, type and date.
        precondition(find("declaración de renta") == ["2021-03-04_Declaracion_De_Renta.pdf"])
        precondition(find("2021-03-04_Declaracion_De_Renta.pdf") == ["2021-03-04_Declaracion_De_Renta.pdf"])
        precondition(find("renta marzo contratos pdf") == ["2021-03-04_Declaracion_De_Renta.pdf"])
        precondition(Set(find("playa 2012")) == ["2012-07-01_Playa.mov", "2012-07-02_Playa.jpg"])
        precondition(find("video playa") == ["2012-07-01_Playa.mov"])
        precondition(find("renta inexistente").isEmpty)
        // A whole word goes before a piece of another one.
        precondition(find("ana").first == "Ana.docx" && find("ana").contains("Resumen semanal.docx"))
        // Without words: everything, most recent first.
        precondition(index.search("").count == 11 && index.search("   ").count == 11)
        let ordered = index.search("").compactMap(\.file.date)
        precondition(ordered == ordered.sorted(by: >))
        // One project, with its code out of the way, and the note next to the stray package.json.
        precondition(find("tienda") == ["tienda"] && find("pagina").isEmpty)
        precondition(index.search("tienda")[0].file.kind == .project && find("notas") == ["notas.md"])
        precondition(find("oculto").isEmpty && find("indice").isEmpty && find("enlace").isEmpty)
        print("OK · palabras, orden y proyectos")

        // 4. Filters by type, year and person.
        precondition(index.people(among: ["Begoña", "Nadie", ""]) == ["Begoña"])
        precondition(index.kinds.contains(.video) && !index.kinds.contains(.audio))
        precondition(index.years.contains(2009) && index.years == index.years.sorted(by: >))
        let name = person.decomposedStringWithCanonicalMapping
        precondition(Set(find("", SearchFilter(person: name))) == ["2009-01-15_Paseo.jpg", "2012-07-01_Playa.mov"])
        precondition(find("", SearchFilter(year: 2012, person: person)) == ["2012-07-01_Playa.mov"])
        precondition(find("", SearchFilter(kind: .image, person: person)) == ["2009-01-15_Paseo.jpg"])
        precondition(find("playa", SearchFilter(kind: .image)) == ["2012-07-02_Playa.jpg"])
        precondition(find("begona") == find("Begoña") && find("begoña").count == 2)
        print("OK · filtros")

        // 5. Text of documents (Spotlight's answer is simulated: the test folder is not indexed).
        let ana = index.search("ana")[0].file.path
        let composedPath = index.search(composed)[0].file.path
        let text = ["clausula": Set([ana, "/otra/carpeta.pdf"]),
                    "obra": Set([composedPath.decomposedStringWithCanonicalMapping])]
        let byText = index.search("clausula", textHits: text)
        precondition(names(byText) == ["Ana.docx"] && byText[0].onlyInText)
        precondition(index.search("clausula").isEmpty)
        // One word in the text and the other in the folder, and a path in the other encoding.
        precondition(names(index.search("clausula contratos", textHits: text)) == ["Ana.docx"])
        precondition(index.search("obra", textHits: text).count == 1)
        precondition(DocumentTextSearch.condition(for: "a\"b\\c*") == #"kMDItemTextContent == "a\"b\\c\**"cdw"#)
        print("OK · texto de los documentos")

        // 6. A disk that is not connected and a folder that does not exist are not an empty list.
        func problem(_ path: String) -> FileSearchScanner.Problem? {
            do { _ = try FileSearchScanner.scan(rootPath: path); return nil } catch { return error as? FileSearchScanner.Problem }
        }
        let missingDisk = "/Volumes/Disco de prueba \(UUID().uuidString)/Organizado"
        precondition(problem(missingDisk) == .diskMissing)
        precondition(problem(base.appendingPathComponent("nada").path) == .folderMissing && problem("") == .folderMissing)

        // The screen's model: reads, searches as you type, and drops the list when the disk goes away.
        func wait(_ what: String, _ ready: () -> Bool) async {
            for _ in 0..<400 where !ready() { try? await Task.sleep(for: .milliseconds(25)) }
            precondition(ready(), what)
        }
        let model = FileSearchModel()
        model.refresh(rootPath: root.path, structure: ["Codigo/Apps"], people: ["Begoña", "Nadie"])
        // The first list arrives with "ready": never a moment of "no results" in between.
        while model.status != .ready { await Task.yield() }
        precondition(model.hits.count == 11, "\(model.hits.count)")
        precondition(model.people == ["Begoña"] && !model.isRefreshing)
        model.query = "ren"
        model.query = "renta"
        await wait("búsqueda") { model.hits.count == 1 }
        model.query = ""
        model.filter.person = "Begoña"
        await wait("persona") { model.hits.count == 2 }
        // A moved file shows up after reading again; a filter that no longer applies goes away.
        try fm.removeItem(at: root.appendingPathComponent("Fotos"))
        model.refresh(rootPath: root.path, structure: ["Codigo/Apps"], people: ["Begoña"])
        await wait("lectura nueva") { model.status == .ready && model.filter.isEmpty && model.hits.count == 8 }
        model.refresh(rootPath: missingDisk, structure: [], people: [])
        await wait("disco desconectado") { model.status == .diskMissing }
        precondition(model.hits.isEmpty && model.index == nil && !model.isRefreshing)
        print("OK · disco desconectado y cambios")

        // 7. Tens of thousands of files: the main thread keeps answering while it searches.
        let words = ["informe", "Señal", "cuenta", "Reunión", "plano", "año"]
        let many = (0..<60_000).map { i in
            let file = "20\(10 + i % 15)-0\(1 + i % 9)-1\(i % 10)_\(words[i % 6])_\(i).pdf"
            return SearchFile(path: "/x/\(file)", name: file, folders: ["Categoría \(i % 7)", "Subtema \(i % 40)"], tags: ["Categoría"])
        }
        let big = FileSearchIndex(files: many)
        var longest = Duration.zero, done = false
        let clock = ContinuousClock()
        let search = Task.detached { () -> (Int, Duration) in
            var count = 0
            let time = ContinuousClock().measure { count = big.search("senal subtema categoria").count }
            return (count, time)
        }
        let heartbeat = Task { @MainActor in
            while !done {
                let start = clock.now
                try? await Task.sleep(for: .milliseconds(5))
                longest = max(longest, clock.now - start)
            }
        }
        let (count, time) = await search.value
        done = true
        await heartbeat.value
        precondition(count == 10_000, "\(count)")
        precondition(time < .seconds(5), "\(time)")   // without optimizing; the app is far faster
        precondition(longest < .milliseconds(500), "\(longest)")
        // A search that is no longer wanted stops.
        let cancelled = Task.detached { () -> Int in
            while !Task.isCancelled { await Task.yield() }
            return big.search("senal").count
        }
        cancelled.cancel()
        let left = await cancelled.value
        precondition(left == 0)
        print("OK · 60.000 archivos en \(time)")

        // 8. In Ordivo's own window, ⌘F opens the search with the cursor in the field, and the field
        // stays in view with results, without them and without the disk.
        try make("Documentos/Contratos/Contrato.pdf", in: root)
        var snapshot = FileOrganizerService.shared.loadSnapshot()   // empty: the tests have their own home
        snapshot.settings.destinationRootPath = root.path
        snapshot.settings.watchFolderPath = base.appendingPathComponent("Descargas").path
        let state = AppState(testSnapshot: snapshot, documentCache: nil)
        state.needsSetup = false
        _ = NSApplication.shared
        let window = NSWindow(contentViewController: NSHostingController(rootView: MainWindowView(appState: state)))
        window.styleMask = [.titled, .resizable, .fullSizeContentView]
        window.setContentSize(NSSize(width: 1240, height: 740))
        func find<V: NSView>(_ type: V.Type, in view: NSView?, where match: (V) -> Bool) -> V? {
            guard let view else { return nil }
            if let found = view as? V, match(found) { return found }
            for child in view.subviews { if let found = find(type, in: child, where: match) { return found } }
            return nil
        }
        func field() -> NSTextField? { find(NSTextField.self, in: window.contentView) { $0.isEditable } }
        func expectFieldInView(_ what: String) async {
            try? await Task.sleep(for: .milliseconds(600))
            window.contentView?.layoutSubtreeIfNeeded()
            let frame = field().map { $0.convert($0.bounds, to: nil) } ?? .zero
            precondition(!frame.isEmpty && window.contentLayoutRect.contains(frame), "\(what): \(frame) \(window.frame.size)")
        }
        try? await Task.sleep(for: .milliseconds(300))
        let commandF = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
                                        windowNumber: window.windowNumber, context: nil, characters: "f",
                                        charactersIgnoringModifiers: "f", isARepeat: false, keyCode: 3)!
        precondition(window.performKeyEquivalent(with: commandF))
        await wait("campo de búsqueda") { field()?.currentEditor() != nil }
        for (query, what) in [("contrato", "con resultados"), ("zzzz", "sin resultados"), ("", "sin búsqueda")] {
            let editor = field()!.currentEditor()!
            editor.selectAll(nil)
            editor.insertText(query)
            await expectFieldInView(what)
        }
        state.settings.destinationRootPath = missingDisk
        await expectFieldInView("sin disco")
        print("OK · ventana de Ordivo")
    }
}
