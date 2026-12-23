import CoreGraphics
import Foundation

// Motor de caras: huellas SFace, alineación, el modelo Core ML y las reglas para reconocer a alguien.
// Sin fotos de personas: las huellas de "personas" son vectores inventados.
@main
struct FaceEngineWorkflow {
    static func main() throws {
        // 0. Un faces.json del motor viejo (Vision FeaturePrint), escrito antes de abrir el servicio.
        let storeDir = AppPaths.applicationSupport.appendingPathComponent("Ordivo", isDirectory: true)
        try FileManager.default.createDirectory(at: storeDir, withIntermediateDirectories: true)
        let oldPrint = Data("bplist00".utf8) + Data(repeating: 7, count: 600)
        let oldStore: [String: Any] = [
            "matchThreshold": 0.62,
            "profiles": [[
                "id": UUID().uuidString, "name": "Vieja", "targetCategory": "Personal y Formación",
                "targetSubtopic": "Viajes y Fotos Personales/Vieja", "createdAt": 0,
                "samples": [["id": UUID().uuidString, "featurePrintData": oldPrint.base64EncodedString(),
                             "sourceFilename": "vieja.jpg", "addedAt": 0]],
                "rejectedFeaturePrints": []
            ]]
        ]
        try JSONSerialization.data(withJSONObject: oldStore).write(to: storeDir.appendingPathComponent("faces.json"))

        // 1. Formato de la huella.
        var rng = SeededRandom(seed: 42)
        let a = randomEmbedding(&rng)
        precondition(abs(a.vector.reduce(0) { $0 + $1 * $1 } - 1) < 1e-4, "la huella debe tener longitud 1")
        precondition(FaceEmbedding(data: a.data) == a, "guardar y leer la huella debe dar lo mismo")
        precondition(FaceEmbedding(data: oldPrint) == nil, "una huella vieja de Vision no es una huella SFace")
        precondition(FaceEmbedding(data: a.data.dropLast()) == nil)
        precondition(abs(a.distance(to: a)) < 1e-5)
        print("OK · formato de la huella")

        // 2. La semejanza que alinea recupera un giro, una escala y un desplazamiento conocidos.
        let template = [CGPoint(x: 38.29, y: 51.70), CGPoint(x: 73.53, y: 51.50), CGPoint(x: 56.03, y: 71.74),
                        CGPoint(x: 41.55, y: 92.37), CGPoint(x: 70.73, y: 92.20)]
        let known = CGAffineTransform(rotationAngle: 0.5).scaledBy(x: 2.5, y: 2.5).translatedBy(x: 40, y: -12)
        let photoPoints = template.map { $0.applying(known) }
        guard let back = FaceEmbedder.similarity(from: photoPoints, to: template) else { preconditionFailure() }
        for (p, q) in zip(photoPoints, template) {
            let r = p.applying(back)
            precondition(abs(r.x - q.x) < 1e-6 && abs(r.y - q.y) < 1e-6, "la alineación no devuelve la cara a la plantilla")
        }
        let picture = gradientImage(width: 400, height: 300, seed: 1)
        guard let aligned = FaceEmbedder.align(picture, points: photoPoints) else { preconditionFailure() }
        precondition(aligned.width == 112 && aligned.height == 112)
        print("OK · alineación")

        // 3. El modelo: misma imagen, misma huella; imagen distinta, huella distinta; sin caras, nada.
        let embedder = FaceEmbedder.shared
        precondition(embedder.isAvailable, "no se cargó el modelo SFace (ORDIVO_FACE_MODEL)")
        let crop1 = gradientImage(width: 112, height: 112, seed: 1), crop2 = gradientImage(width: 112, height: 112, seed: 9)
        guard let e1 = embedder.embed(crop1), let e1b = embedder.embed(crop1), let e2 = embedder.embed(crop2) else {
            preconditionFailure("el modelo no devolvió huella")
        }
        precondition(e1.vector.count == 128)
        precondition(e1.distance(to: e1b) < 1e-3, "la misma imagen debe dar la misma huella")
        precondition(e1.distance(to: e2) > 0.01, "dos imágenes distintas no deben dar la misma huella")
        precondition(embedder.faces(in: picture).isEmpty, "en un degradado no hay caras")
        print("OK · modelo SFace")

        // 4. Reglas para reconocer a alguien.
        let service = FaceRecognitionService.shared
        precondition(service.currentThreshold() == FaceRecognitionService.defaultThreshold,
                     "el umbral del motor viejo no debe pasar al nuevo")
        precondition(service.match(a) == nil, "las huellas viejas no se comparan con las nuevas")

        let ana = randomEmbedding(&rng), beto = randomEmbedding(&rng)
        for i in 0..<3 { register(near(ana, 0.25, &rng), as: "Ana", file: "ana\(i).jpg") }
        for i in 0..<3 { register(near(beto, 0.25, &rng), as: "Beto", file: "beto\(i).jpg") }
        precondition(service.match(near(ana, 0.2, &rng))?.profile.name == "Ana")
        precondition(service.match(near(beto, 0.2, &rng))?.profile.name == "Beto")
        precondition(service.match(randomEmbedding(&rng)) == nil, "una cara desconocida no debe recibir nombre")

        // Empate: alguien igual de cerca que Ana no se adivina.
        for i in 0..<3 { register(near(ana, 0.25, &rng), as: "Ana Gemela", file: "gemela\(i).jpg") }
        let between = near(ana, 0.2, &rng)
        if let m = service.match(between) {
            let names = ["Ana", "Ana Gemela"]
            precondition(names.contains(m.profile.name))
        }
        let anaID = service.profile(named: "Ana")!.id
        let gemelaID = service.profile(named: "Ana Gemela")!.id
        service.deletePerson(id: gemelaID)

        // Rechazo: "esta no es Ana" bloquea a Ana para caras así de parecidas.
        let notAna = near(ana, 0.2, &rng)
        precondition(service.match(notAna)?.profile.id == anaID)
        service.rejectFaceMatch(crop: crop(notAna), sourceFilename: "no-ana.jpg", wrongPersonId: anaID)
        precondition(service.match(notAna)?.profile.id != anaID, "después de rechazarla no debe volver a ser Ana")

        // Lo guardado se marca con el motor nuevo y conserva la ruta de la foto.
        let saved = try JSONSerialization.jsonObject(with: Data(contentsOf: storeDir.appendingPathComponent("faces.json"))) as! [String: Any]
        precondition(saved["embeddingEngine"] as? String == FaceRecognitionService.engine)
        let anaSaved = (saved["profiles"] as! [[String: Any]]).first { $0["name"] as? String == "Ana" }!
        precondition(((anaSaved["samples"] as! [[String: Any]]).first?["sourcePath"] as? String)?.hasSuffix("ana0.jpg") == true)
        print("OK · reconocer, empates, rechazos y huellas viejas")
    }

    static func register(_ e: FaceEmbedding, as name: String, file: String) {
        var c = crop(e)
        c.sourcePath = "/fotos/\(file)"
        FaceRecognitionService.shared.registerFace(crop: c, sourceFilename: file, personName: name)
    }

    static func crop(_ e: FaceEmbedding) -> DetectedFaceCrop {
        DetectedFaceCrop(thumbnailJPEG: Data(), featurePrintData: e.data)
    }

    static func randomEmbedding(_ rng: inout SeededRandom) -> FaceEmbedding {
        FaceEmbedding(vector: (0..<128).map { _ in rng.gaussian() })!
    }

    /// Una huella a más o menos `spread` de distancia de `base`.
    static func near(_ base: FaceEmbedding, _ spread: Float, _ rng: inout SeededRandom) -> FaceEmbedding {
        let noise = randomEmbedding(&rng).vector
        let k = sqrt(spread * 2)   // con ruido ortogonal ~k, 1 − coseno ≈ k²/2
        return FaceEmbedding(vector: zip(base.vector, noise).map { $0 + k * $1 })!
    }

    static func gradientImage(width: Int, height: Int, seed: Int) -> CGImage {
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        for y in 0..<height {
            for x in stride(from: 0, to: width, by: 4) {
                let r = CGFloat((x * 7 + seed * 31) % 255) / 255, g = CGFloat((y * 5 + seed * 17) % 255) / 255
                ctx.setFillColor(CGColor(red: r, green: g, blue: CGFloat(seed % 7) / 7, alpha: 1))
                ctx.fill(CGRect(x: x, y: y, width: 4, height: 1))
            }
        }
        return ctx.makeImage()!
    }
}

struct SeededRandom {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
    mutating func gaussian() -> Float {
        let u1 = max(Float(next() % 1_000_000) / 1_000_000, 1e-6), u2 = Float(next() % 1_000_000) / 1_000_000
        return sqrt(-2 * log(u1)) * cos(2 * .pi * u2)
    }
}
