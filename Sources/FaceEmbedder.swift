import Foundation
import CoreGraphics
import CoreML
import Vision

/// Huella de identidad de una cara: 128 números del modelo SFace, normalizados (longitud 1).
/// Se guarda como "SFC1" + 128 Float32. Las huellas viejas de Vision (bplist) no se leen como esta.
struct FaceEmbedding: Hashable {
    static let dimension = 128
    private static let magic = Data("SFC1".utf8)

    let vector: [Float]

    init?(vector raw: [Float]) {
        guard raw.count == Self.dimension else { return nil }
        let norm = sqrt(raw.reduce(0) { $0 + $1 * $1 })
        guard norm.isFinite, norm > 0 else { return nil }
        vector = raw.map { $0 / norm }
    }

    init?(data: Data) {
        let expected = Self.magic.count + Self.dimension * MemoryLayout<Float32>.size
        guard data.count == expected, data.prefix(Self.magic.count) == Self.magic else { return nil }
        var values = [Float](repeating: 0, count: Self.dimension)
        _ = values.withUnsafeMutableBytes { data.dropFirst(Self.magic.count).copyBytes(to: $0) }
        // Se guardó ya normalizada: se lee tal cual, para que guardar y leer dé exactamente lo mismo.
        guard values.allSatisfy(\.isFinite) else { return nil }
        vector = values
    }

    var data: Data {
        var out = Self.magic
        vector.withUnsafeBytes { out.append(contentsOf: $0) }
        return out
    }

    /// 0 = la misma cara; ~1 = nada que ver. Es 1 − coseno.
    func distance(to other: FaceEmbedding) -> Float {
        var dot: Float = 0
        for i in 0..<Self.dimension { dot += vector[i] * other.vector[i] }
        return 1 - dot
    }
}

/// Detecta caras con Vision, las alinea con ojos, nariz y boca, y saca su huella con SFace (Core ML).
/// Todo en el Mac: sin internet ni Python.
final class FaceEmbedder {
    struct Face {
        /// Rectángulo de la cara en píxeles de la imagen, origen arriba a la izquierda.
        let rect: CGRect
        let embedding: FaceEmbedding
        /// La cara alineada de 112×112 que vio el modelo.
        let aligned: CGImage
    }

    static let shared = FaceEmbedder()
    static let inputSide = 112

    /// Posiciones de ojos, nariz y comisuras en una cara alineada de 112×112 (plantilla de ArcFace/SFace).
    private static let template: [CGPoint] = [
        CGPoint(x: 38.2946, y: 51.6963), CGPoint(x: 73.5318, y: 51.5014), CGPoint(x: 56.0252, y: 71.7366),
        CGPoint(x: 41.5493, y: 92.3655), CGPoint(x: 70.7299, y: 92.2041)
    ]

    private let model: MLModel?
    private let lock = NSLock()

    var isAvailable: Bool { model != nil }

    /// El modelo compilado: dentro de Ordivo.app, o donde diga ORDIVO_FACE_MODEL (tests y herramientas).
    static var modelURL: URL? {
        if let path = ProcessInfo.processInfo.environment["ORDIVO_FACE_MODEL"], !path.isEmpty {
            return URL(fileURLWithPath: path)
        }
        #if ORDIVO_TESTS
        return nil
        #else
        return Bundle.main.url(forResource: "SFace", withExtension: "mlmodelc")
        #endif
    }

    init(modelURL: URL? = FaceEmbedder.modelURL) {
        guard let modelURL else { model = nil; return }
        let config = MLModelConfiguration()
        config.computeUnits = .all
        model = try? MLModel(contentsOf: modelURL, configuration: config)
    }

    /// Las caras de la imagen, de la más grande a la más pequeña.
    func faces(in image: CGImage, maxFaces: Int = 6, minSide: CGFloat = 36) -> [Face] {
        guard model != nil else { return [] }
        let width = CGFloat(image.width), height = CGFloat(image.height)
        let request = VNDetectFaceLandmarksRequest()
        do {
            try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        } catch {
            return []
        }
        let observations = (request.results ?? [])
            .filter { $0.boundingBox.width * width >= minSide && $0.boundingBox.height * height >= minSide }
            .sorted { $0.boundingBox.width * $0.boundingBox.height > $1.boundingBox.width * $1.boundingBox.height }
            .prefix(maxFaces)

        var result: [Face] = []
        for face in observations {
            let box = face.boundingBox
            let rect = CGRect(x: box.minX * width, y: (1 - box.maxY) * height,
                              width: box.width * width, height: box.height * height)
            guard let points = Self.keyPoints(face, width: width, height: height),
                  let aligned = Self.align(image, points: points),
                  let embedding = embed(aligned) else { continue }
            result.append(Face(rect: rect, embedding: embedding, aligned: aligned))
        }
        return result
    }

    /// Huella de una cara ya alineada de 112×112.
    func embed(_ aligned: CGImage) -> FaceEmbedding? {
        guard let model, let input = Self.pixels(aligned) else { return nil }
        lock.lock()
        defer { lock.unlock() }
        guard let provider = try? MLDictionaryFeatureProvider(dictionary: ["data": MLFeatureValue(multiArray: input)]),
              let output = try? model.prediction(from: provider),
              let array = output.featureValue(for: "embedding")?.multiArrayValue,
              array.count == FaceEmbedding.dimension else { return nil }
        var values = [Float](repeating: 0, count: array.count)
        for i in 0..<array.count { values[i] = array[i].floatValue }
        return FaceEmbedding(vector: values)
    }

    // MARK: - Alineación

    /// Ojo izquierdo y derecho de la imagen, nariz, comisura izquierda y derecha (píxeles, origen arriba).
    static func keyPoints(_ face: VNFaceObservation, width: CGFloat, height: CGFloat) -> [CGPoint]? {
        guard let marks = face.landmarks else { return nil }
        let size = CGSize(width: width, height: height)
        func points(_ region: VNFaceLandmarkRegion2D?) -> [CGPoint]? {
            guard let region, region.pointCount > 0 else { return nil }
            return region.pointsInImage(imageSize: size).map { CGPoint(x: $0.x, y: height - $0.y) }
        }
        func center(_ pts: [CGPoint]) -> CGPoint {
            CGPoint(x: pts.map(\.x).reduce(0, +) / CGFloat(pts.count), y: pts.map(\.y).reduce(0, +) / CGFloat(pts.count))
        }
        let eyeA = points(marks.leftPupil).map(center) ?? points(marks.leftEye).map(center)
        let eyeB = points(marks.rightPupil).map(center) ?? points(marks.rightEye).map(center)
        guard let eyeA, let eyeB, let nose = points(marks.nose).map(center),
              let lips = points(marks.outerLips), lips.count >= 2,
              let mouthLeft = lips.min(by: { $0.x < $1.x }), let mouthRight = lips.max(by: { $0.x < $1.x }) else { return nil }
        let (eyeLeft, eyeRight) = eyeA.x <= eyeB.x ? (eyeA, eyeB) : (eyeB, eyeA)
        return [eyeLeft, eyeRight, nose, mouthLeft, mouthRight]
    }

    /// Semejanza (giro, escala y desplazamiento) que lleva `from` a `to` por mínimos cuadrados.
    static func similarity(from: [CGPoint], to: [CGPoint]) -> CGAffineTransform? {
        guard from.count == to.count, from.count >= 2 else { return nil }
        let n = CGFloat(from.count)
        let fx = from.map(\.x).reduce(0, +) / n, fy = from.map(\.y).reduce(0, +) / n
        let tx = to.map(\.x).reduce(0, +) / n, ty = to.map(\.y).reduce(0, +) / n
        var a: CGFloat = 0, b: CGFloat = 0, norm: CGFloat = 0
        for (p, q) in zip(from, to) {
            let px = p.x - fx, py = p.y - fy, qx = q.x - tx, qy = q.y - ty
            a += px * qx + py * qy
            b += px * qy - py * qx
            norm += px * px + py * py
        }
        guard norm > 0 else { return nil }
        let c = a / norm, s = b / norm
        // x' = c·x − s·y + dx ; y' = s·x + c·y + dy
        return CGAffineTransform(a: c, b: s, c: -s, d: c, tx: tx - (c * fx - s * fy), ty: ty - (s * fx + c * fy))
    }

    /// Recorta y endereza la cara a 112×112 según la plantilla.
    static func align(_ image: CGImage, points: [CGPoint]) -> CGImage? {
        guard let toTemplate = similarity(from: points, to: template) else { return nil }
        let side = inputSide
        guard let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: side, height: side))
        // El contexto tiene el origen abajo; los puntos, arriba. Se voltea a la entrada y a la salida.
        let flipSource = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: CGFloat(image.height))
        let flipOutput = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: CGFloat(side))
        ctx.concatenate(flipSource.concatenating(toTemplate).concatenating(flipOutput))
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return ctx.makeImage()
    }

    /// [1, 3, 112, 112] con R, G, B de 0 a 255, como espera SFace.
    static func pixels(_ aligned: CGImage) -> MLMultiArray? {
        let side = inputSide
        var rgba = [UInt8](repeating: 0, count: side * side * 4)
        let drawn: Bool = rgba.withUnsafeMutableBytes { buffer in
            guard let ctx = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                      bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            ctx.draw(aligned, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn, let array = try? MLMultiArray(shape: [1, 3, NSNumber(value: side), NSNumber(value: side)],
                                                   dataType: .float32) else { return nil }
        let plane = side * side
        let out = array.dataPointer.bindMemory(to: Float32.self, capacity: 3 * plane)
        for i in 0..<plane {
            out[i] = Float32(rgba[i * 4])
            out[plane + i] = Float32(rgba[i * 4 + 1])
            out[2 * plane + i] = Float32(rgba[i * 4 + 2])
        }
        return array
    }
}
