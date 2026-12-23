// Pasa las caras guardadas en faces.json del motor viejo (Vision FeaturePrint) al nuevo (SFace),
// y mide los dos con las mismas caras.
//
//   Tools/FaceModel/migrar_caras.sh <faces.json> <salida.json> <carpeta de fotos>...
//
// Para cada muestra vieja busca su foto por nombre en las carpetas dadas, repite la detección vieja para
// saber exactamente qué cara era (la huella vieja coincide), y saca la huella nueva de esa misma cara.
// No modifica faces.json: escribe el resultado en <salida.json>.
import AppKit
import Foundation
import ImageIO
import Vision

let args = CommandLine.arguments
guard args.count >= 4 else {
    print("Uso: migrar_caras <faces.json> <salida.json> <carpeta de fotos>...")
    exit(2)
}
let facesURL = URL(fileURLWithPath: args[1])
let outURL = URL(fileURLWithPath: args[2])
let roots = args.dropFirst(3).map { URL(fileURLWithPath: $0) }

func loadImage(_ url: URL) -> CGImage? {   // igual que FaceRecognitionService.loadOrientedCGImage
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
    let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                 kCGImageSourceCreateThumbnailWithTransform: true,
                                 kCGImageSourceShouldCacheImmediately: true,
                                 kCGImageSourceThumbnailMaxPixelSize: 1600]
    return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
}

/// La detección vieja: rectángulo (píxeles, origen arriba) y huella de Vision de cada cara.
func oldFaces(_ cg: CGImage) -> [(rect: CGRect, print: VNFeaturePrintObservation)] {
    let w = CGFloat(cg.width), h = CGFloat(cg.height)
    let req = VNDetectFaceRectanglesRequest()
    try? VNImageRequestHandler(cgImage: cg, options: [:]).perform([req])
    let faces = (req.results ?? [])
        .filter { $0.boundingBox.width * w >= 36 && $0.boundingBox.height * h >= 36 }
        .sorted { $0.boundingBox.width * $0.boundingBox.height > $1.boundingBox.width * $1.boundingBox.height }
        .prefix(6)
    var out: [(CGRect, VNFeaturePrintObservation)] = []
    for face in faces {
        let bb = face.boundingBox
        let padX = bb.width * 0.18, padY = bb.height * 0.22
        let x = max(0, (bb.origin.x - padX) * w), yBottom = max(0, (bb.origin.y - padY) * h)
        let cw = min(w - x, (bb.width + padX * 2) * w), ch = min(h - yBottom, (bb.height + padY * 2) * h)
        let crop = CGRect(x: x, y: max(0, h - yBottom - ch), width: cw, height: ch).integral
        guard crop.width >= 32, crop.height >= 32, let faceCG = cg.cropping(to: crop) else { continue }
        let fp = VNGenerateImageFeaturePrintRequest()
        try? VNImageRequestHandler(cgImage: faceCG, options: [:]).perform([fp])
        guard let obs = fp.results?.first else { continue }
        let rect = CGRect(x: bb.minX * w, y: (1 - bb.maxY) * h, width: bb.width * w, height: bb.height * h)
        out.append((rect, obs))
    }
    return out
}

func iou(_ a: CGRect, _ b: CGRect) -> CGFloat {
    let i = a.intersection(b)
    guard !i.isNull else { return 0 }
    let inter = i.width * i.height
    return inter / (a.width * a.height + b.width * b.height - inter)
}

// Índice de fotos por nombre.
var byName: [String: [URL]] = [:]
for root in roots {
    let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
    while let url = e?.nextObject() as? URL { byName[url.lastPathComponent, default: []].append(url) }
}

guard FaceEmbedder.shared.isAvailable else { print("❌ Falta el modelo SFace (ORDIVO_FACE_MODEL)"); exit(1) }
var root = try JSONSerialization.jsonObject(with: Data(contentsOf: facesURL)) as! [String: Any]
var profiles = root["profiles"] as! [[String: Any]]

struct Labeled { let person: String; let key: String; let old: VNFeaturePrintObservation; let new: FaceEmbedding; let aligned: CGImage }
let debugDir = ProcessInfo.processInfo.environment["FACE_DEBUG_DIR"].map { URL(fileURLWithPath: $0) }
var labeled: [Labeled] = []
var problems: [String] = []
var faceOwners: [String: Set<String>] = [:]

for (pi, profile) in profiles.enumerated() {
    let name = profile["name"] as! String
    var newSamples: [[String: Any]] = []
    var seenKeys: Set<String> = []
    for sample in profile["samples"] as! [[String: Any]] {
        let file = sample["sourceFilename"] as! String
        guard let printData = Data(base64Encoded: sample["featurePrintData"] as! String),
              let stored = try? NSKeyedUnarchiver.unarchivedObject(ofClass: VNFeaturePrintObservation.self, from: printData) else {
            problems.append("\(name): \(file) sin huella vieja legible"); continue
        }
        var best: (dist: Float, url: URL, rect: CGRect, cg: CGImage)?
        for url in byName[file] ?? [] {
            guard let cg = loadImage(url) else { continue }
            for face in oldFaces(cg) {
                var d: Float = 9
                try? face.print.computeDistance(&d, to: stored)
                if d < (best?.dist ?? 9) { best = (d, url, face.rect, cg) }
            }
        }
        guard let best, best.dist < 0.05 else {
            problems.append("\(name): no encontré la cara de \(file) (mejor distancia \(best.map { String(format: "%.2f", $0.dist) } ?? "–"))")
            continue
        }
        let newFaces = FaceEmbedder.shared.faces(in: best.cg)
        guard let match = newFaces.max(by: { iou($0.rect, best.rect) < iou($1.rect, best.rect) }),
              iou(match.rect, best.rect) > 0.3 else {
            problems.append("\(name): \(file) — el motor nuevo no pudo alinear esa cara"); continue
        }
        let faceKey = "\(best.url.path)#\(Int(best.rect.midX))x\(Int(best.rect.midY))"
        faceOwners[faceKey, default: []].insert(name)
        guard !seenKeys.contains(faceKey) else { continue }   // la misma cara enseñada dos veces
        seenKeys.insert(faceKey)
        labeled.append(Labeled(person: name, key: faceKey, old: stored, new: match.embedding, aligned: match.aligned))
        var s = sample
        s["featurePrintData"] = match.embedding.data.base64EncodedString()
        s["sourcePath"] = best.url.path
        newSamples.append(s)
    }
    profiles[pi]["samples"] = newSamples
    profiles[pi]["rejectedFeaturePrints"] = []   // las de rechazo viejas no tienen foto de origen
}
for (key, owners) in faceOwners where owners.count > 1 {
    problems.append("la misma cara está enseñada como \(owners.sorted().joined(separator: " y ")): \((key as NSString).lastPathComponent)")
}

// Medición: cada cara única contra todas las demás.
func report(_ title: String, _ dist: (Int, Int) -> Float, threshold: Float) {
    var same: [Float] = [], diff: [Float] = [], hits = 0, judged = 0
    for i in labeled.indices {
        var best: (Float, String)?
        var hasSame = false
        for j in labeled.indices where j != i {
            let d = dist(i, j)
            if labeled[i].person == labeled[j].person { hasSame = true; if i < j { same.append(d) } } else if i < j { diff.append(d) }
            if d < (best?.0 ?? 9) { best = (d, labeled[j].person) }
        }
        if hasSame { judged += 1; if best?.1 == labeled[i].person { hits += 1 } }
    }
    func med(_ a: [Float]) -> Float { let s = a.sorted(); return s.isEmpty ? .nan : s[s.count / 2] }
    let ok = same.filter { $0 <= threshold }.count, bad = diff.filter { $0 <= threshold }.count
    print(title)
    print(String(format: "  distancia típica: misma persona %.2f · personas distintas %.2f", med(same), med(diff)))
    print("  la cara más parecida es de la misma persona: \(hits) de \(judged)")
    print(String(format: "  con umbral %.2f: reconoce %d de %d pares iguales y confunde %d de %d distintos",
                 threshold, ok, same.count, bad, diff.count))
    let maxSame = same.max() ?? 0, minDiff = diff.min() ?? 0
    print(String(format: "  par igual más lejano %.2f · par distinto más cercano %.2f", maxSame, minDiff))
}
print("caras únicas medidas: \(labeled.count) de \(Set(labeled.map(\.person)).count) personas\n")
report("Motor viejo (Vision FeaturePrint)", { i, j in
    var d: Float = 9; try? labeled[i].old.computeDistance(&d, to: labeled[j].old); return d }, threshold: 0.62)
report("Motor nuevo (SFace)", { i, j in labeled[i].new.distance(to: labeled[j].new) }, threshold: 0.50)
if !problems.isEmpty { print("\nAvisos:"); problems.forEach { print("  · \($0)") } }

// Depuración: caras alineadas en una hoja de contactos y los pares distintos más cercanos.
if let debugDir {
    try? FileManager.default.createDirectory(at: debugDir, withIntermediateDirectories: true)
    let cols = 8, side = 112, rows = (labeled.count + cols - 1) / cols
    let sheet = CGContext(data: nil, width: cols * side, height: rows * side, bitsPerComponent: 8, bytesPerRow: 0,
                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    for (i, l) in labeled.enumerated() {
        sheet.draw(l.aligned, in: CGRect(x: (i % cols) * side, y: (rows - 1 - i / cols) * side, width: side, height: side))
    }
    let rep = NSBitmapImageRep(cgImage: sheet.makeImage()!)
    try? rep.representation(using: .png, properties: [:])?.write(to: debugDir.appendingPathComponent("caras.png"))
    print("\nOrden de la hoja (izq→der, arriba→abajo):")
    for (i, l) in labeled.enumerated() { print("  \(i): \(l.person) · \((l.key as NSString).lastPathComponent)") }
    var pairs: [(Float, Int, Int)] = []
    for i in labeled.indices { for j in labeled.indices where i < j && labeled[i].person != labeled[j].person {
        pairs.append((labeled[i].new.distance(to: labeled[j].new), i, j)) } }
    print("\nPares de personas distintas más cercanos:")
    for (d, i, j) in pairs.sorted(by: { $0.0 < $1.0 }).prefix(10) {
        print(String(format: "  %.2f  %d %@  ↔  %d %@", d, i, labeled[i].person, j, labeled[j].person))
    }
}

root["profiles"] = profiles
root["embeddingEngine"] = "sface-v1"
root["matchThreshold"] = 0.50   // FaceRecognitionService.defaultThreshold
try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys]).write(to: outURL)
print("\nEscrito: \(outURL.path)")
