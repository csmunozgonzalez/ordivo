import Foundation

// Uses a temporary folder. The "Trash" is simulated: nothing reaches the real Trash.
@main
struct DuplicateSafetyWorkflow {
    static func main() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let bin = root.appendingPathComponent("papelera")
        let docs = root.appendingPathComponent("Organizado/Docs")
        let photos = root.appendingPathComponent("Organizado/Fotos")
        for dir in [bin, docs, photos] { try fm.createDirectory(at: dir, withIntermediateDirectories: true) }
        defer { try? fm.removeItem(at: root) }

        let content = Data(repeating: 42, count: 20_000)
        let keep = docs.appendingPathComponent("a.pdf")
        let copy = docs.appendingPathComponent("b.pdf")
        let edited = docs.appendingPathComponent("c.pdf")
        for url in [keep, copy, edited] { try content.write(to: url) }
        let photo = Data(repeating: 7, count: 30_000)
        let lostKeep = photos.appendingPathComponent("a.jpg")
        let photoCopy = photos.appendingPathComponent("b.jpg")
        for url in [lostKeep, photoCopy] { try photo.write(to: url) }

        let cleaner = CacheCleanerService.shared
        let groups = cleaner.scanExactDuplicates(under: root.appendingPathComponent("Organizado").path)
        precondition(groups.count == 2)
        // The scan may spell the temporary folder differently (/private/var vs /var): compare names.
        func name(_ path: String) -> String { URL(fileURLWithPath: path).lastPathComponent }
        let docGroup = groups.first { name($0.keepPath) == "a.pdf" }!
        precondition(Set(docGroup.duplicatePaths.map(name)) == ["b.pdf", "c.pdf"])

        // After the scan: one copy is edited (same size) and the kept photo disappears.
        var changed = content
        changed[0] = 1
        try changed.write(to: edited)
        try fm.removeItem(at: lostKeep)

        var trashed: [String] = []
        let result = cleaner.trashRedundantDuplicates(groups) { url in
            try fm.moveItem(at: url, to: bin.appendingPathComponent(UUID().uuidString))
            trashed.append(url.lastPathComponent)
        }
        precondition(trashed == ["b.pdf"] && result.trashedCount == 1, "Enviados: \(trashed)")
        precondition(fm.fileExists(atPath: keep.path) && fm.fileExists(atPath: edited.path) && fm.fileExists(atPath: photoCopy.path))
        precondition(result.errors.count == 2)
        print("OK · solo copias idénticas al análisis, original modificado o ausente protegido")
    }
}
