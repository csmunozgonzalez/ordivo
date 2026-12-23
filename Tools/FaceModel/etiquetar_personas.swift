// Reconoce a las personas guardadas en Ordivo en todas las fotos de una carpeta y les pone su nombre como
// etiqueta de Finder, sin quitar las etiquetas que ya tengan.
//
//   Tools/FaceModel/etiquetar_personas.sh <carpeta> <informe.tsv> [--muestras <carpeta>] [--aplicar]
//
// Sin --aplicar no cambia nada: solo escribe el informe (foto, caras, personas y distancia).
// Con --muestras guarda, por persona, una hoja con hasta 40 caras reconocidas para revisarlas a ojo.
// Usa el mismo motor y las mismas reglas que la app (FaceRecognitionService) y tu faces.json real, sin modificarlo.
import AppKit
import Foundation

let args = Array(CommandLine.arguments.dropFirst())
guard args.count >= 2 else {
    print("Uso: etiquetar_personas <carpeta> <informe.tsv> [--muestras <carpeta>] [--aplicar]")
    exit(2)
}
let root = URL(fileURLWithPath: args[0])
let reportURL = URL(fileURLWithPath: args[1])
let apply = args.contains("--aplicar")
let samplesDir = args.firstIndex(of: "--muestras").flatMap { $0 + 1 < args.count ? URL(fileURLWithPath: args[$0 + 1]) : nil }
let imageExtensions: Set<String> = ["jpg", "jpeg", "png", "heic", "tif", "tiff", "bmp", "webp"]

let service = FaceRecognitionService.shared
guard service.isAvailable else { print("❌ Falta el modelo SFace"); exit(1) }
print("Personas: \(service.allProfiles().map(\.name).joined(separator: ", ")) · umbral \(service.currentThreshold())")

var photos: [URL] = []
let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
while let url = walker?.nextObject() as? URL {
    if imageExtensions.contains(url.pathExtension.lowercased()) { photos.append(url) }
}
photos.sort { $0.path < $1.path }
print("Fotos: \(photos.count)\(apply ? " · se aplicarán etiquetas" : " · solo informe")")

var report = "foto\tcaras\tpersonas\n"
var perPerson: [String: Int] = [:]
var thumbs: [String: [Data]] = [:]
var withFaces = 0, tagged = 0, changed = 0
let start = Date()
for (i, url) in photos.enumerated() {
    let crops = autoreleasepool { service.detectAndMatchFaces(url: url) }
    if !crops.isEmpty { withFaces += 1 }
    var names: [String] = []
    var shown: [String] = []
    for c in crops {
        guard let name = c.matchedPersonName else { continue }
        shown.append(String(format: "%@ %.2f", name, c.matchDistance ?? 0))
        if !names.contains(name) {
            names.append(name)
            if (thumbs[name]?.count ?? 0) < 400 { thumbs[name, default: []].append(c.thumbnailJPEG) }
        }
    }
    for n in names { perPerson[n, default: 0] += 1 }
    if !names.isEmpty { tagged += 1 }
    report += "\(url.path)\t\(crops.count)\t\(shown.joined(separator: ", "))\n"

    if apply && !names.isEmpty {
        let current = (try? url.resourceValues(forKeys: [.tagNamesKey]).tagNames) ?? []
        let merged = current + names.filter { !current.contains($0) }
        if merged != current {
            do {
                try (url as NSURL).setResourceValue(merged, forKey: .tagNamesKey)
                changed += 1
            } catch {
                report += "# no se pudo etiquetar \(url.path): \(error.localizedDescription)\n"
            }
        }
    }
    if (i + 1) % 250 == 0 {
        print("  \(i + 1)/\(photos.count) · \(Int(Date().timeIntervalSince(start))) s")
    }
}
try report.write(to: reportURL, atomically: true, encoding: .utf8)

print("\nCon caras: \(withFaces) · con alguien reconocido: \(tagged)\(apply ? " · etiquetas cambiadas: \(changed)" : "")")
for (name, n) in perPerson.sorted(by: { $0.value > $1.value }) { print("  \(name): \(n) fotos") }
print("Informe: \(reportURL.path) · \(Int(Date().timeIntervalSince(start))) s")

// Hojas de revisión: hasta 40 caras por persona, repartidas entre todas las que se reconocieron.
if let samplesDir {
    try? FileManager.default.createDirectory(at: samplesDir, withIntermediateDirectories: true)
    for (name, list) in thumbs {
        let step = max(1, list.count / 40)
        let picked = stride(from: 0, to: list.count, by: step).prefix(40).map { list[$0] }
        let cols = 8, side = 112, rows = (picked.count + cols - 1) / cols
        guard let ctx = CGContext(data: nil, width: cols * side, height: rows * side, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { continue }
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: cols * side, height: rows * side))
        for (i, jpeg) in picked.enumerated() {
            guard let img = NSBitmapImageRep(data: jpeg)?.cgImage else { continue }
            ctx.draw(img, in: CGRect(x: (i % cols) * side, y: (rows - 1 - i / cols) * side, width: side, height: side))
        }
        if let sheet = ctx.makeImage(), let png = NSBitmapImageRep(cgImage: sheet).representation(using: .png, properties: [:]) {
            try? png.write(to: samplesDir.appendingPathComponent("\(name).png"))
        }
    }
    print("Hojas de revisión en \(samplesDir.path)")
}
