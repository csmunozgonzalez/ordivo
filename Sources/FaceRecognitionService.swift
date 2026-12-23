import Foundation
import AppKit
import CoreGraphics
import ImageIO
import Vision

struct FaceEmbeddingSample: Codable, Hashable, Identifiable {
    var id: UUID = UUID()
    /// Huella SFace (FaceEmbedding.data). Las de versiones viejas (Vision FeaturePrint) se ignoran.
    var featurePrintData: Data
    var sourceFilename: String
    /// Ruta completa de la foto, para poder recalcular la huella si cambia el motor.
    var sourcePath: String? = nil
    var addedAt: Date = Date()
}

struct PersonProfile: Codable, Hashable, Identifiable {
    var id: UUID = UUID()
    var name: String
    var targetCategory: String
    var targetSubtopic: String
    var avatarJPEGData: Data?
    var samples: [FaceEmbeddingSample] = []
    var rejectedFeaturePrints: [Data] = []
    var createdAt: Date = Date()

    init(
        id: UUID = UUID(),
        name: String,
        targetCategory: String,
        targetSubtopic: String,
        avatarJPEGData: Data? = nil,
        samples: [FaceEmbeddingSample] = [],
        rejectedFeaturePrints: [Data] = [],
        createdAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.targetCategory = targetCategory
        self.targetSubtopic = targetSubtopic
        self.avatarJPEGData = avatarJPEGData
        self.samples = samples
        self.rejectedFeaturePrints = rejectedFeaturePrints
        self.createdAt = createdAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decode(String.self, forKey: .name)
        targetCategory = try c.decodeIfPresent(String.self, forKey: .targetCategory) ?? "Personal y Formación"
        targetSubtopic = try c.decodeIfPresent(String.self, forKey: .targetSubtopic) ?? "Viajes y Fotos Personales/\(name)"
        avatarJPEGData = try c.decodeIfPresent(Data.self, forKey: .avatarJPEGData)
        samples = try c.decodeIfPresent([FaceEmbeddingSample].self, forKey: .samples) ?? []
        rejectedFeaturePrints = try c.decodeIfPresent([Data].self, forKey: .rejectedFeaturePrints) ?? []
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
    }
}

struct DetectedFaceCrop: Identifiable, Hashable {
    var id: UUID = UUID()
    var thumbnailJPEG: Data
    /// Huella SFace de la cara (FaceEmbedding.data).
    var featurePrintData: Data
    var matchedPersonId: UUID?
    var matchedPersonName: String?
    var matchDistance: Float?
    var sourcePath: String? = nil
}

struct FaceStoreSnapshot: Codable {
    var profiles: [PersonProfile] = []
    var matchThreshold: Float = FaceRecognitionService.defaultThreshold
    /// Motor con el que se calcularon las huellas. Sin valor: el motor viejo de Vision.
    var embeddingEngine: String? = FaceRecognitionService.engine
}

/// Reconocimiento facial 100 % en el Mac: Vision detecta y alinea, SFace (Core ML) saca la huella de identidad.
final class FaceRecognitionService {
    static let shared = FaceRecognitionService()
    static let engine = "sface-v1"
    /// Distancia (1 − coseno) máxima para dar una cara por reconocida. Calibrado con caras de la familia:
    /// a 0,50 acertó 18 de 23, dejó 2 sin etiquetar y sus 3 fallos venían de una muestra mal etiquetada.
    static let defaultThreshold: Float = 0.50
    /// Por debajo de esto es la misma foto de la misma cara: gana sin mezclar.
    static let exactDistance: Float = 0.12
    /// Si dos personas quedan a menos de esto, no se adivina.
    static let tieMargin: Float = 0.04
    /// Una cara rechazada para alguien bloquea a esa persona en caras así de parecidas.
    static let rejectionDistance: Float = 0.25

    private let lock = NSLock()
    private var profiles: [PersonProfile] = []
    private var matchThreshold: Float = FaceRecognitionService.defaultThreshold
    private var cachedObservations: [UUID: [FaceEmbedding]] = [:]
    private var cachedRejectedObservations: [UUID: [FaceEmbedding]] = [:]
    private let embedder: FaceEmbedder

    private var storeURL: URL {
        let dir = AppPaths.applicationSupport.appendingPathComponent("Ordivo", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("faces.json")
    }

    private init(embedder: FaceEmbedder = .shared) {
        self.embedder = embedder
        loadFromDisk()
    }

    /// Falso si falta el modelo SFace: entonces no se detecta ni reconoce ninguna cara.
    var isAvailable: Bool { embedder.isAvailable }

    func allProfiles() -> [PersonProfile] {
        lock.lock()
        defer { lock.unlock() }
        return profiles
    }

    func profile(named name: String) -> PersonProfile? {
        let needle = name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current).lowercased()
        lock.lock()
        defer { lock.unlock() }
        return profiles.first {
            $0.name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current).lowercased() == needle
        }
    }

    func currentThreshold() -> Float {
        lock.lock()
        defer { lock.unlock() }
        return matchThreshold
    }

    func setThreshold(_ newValue: Float) {
        lock.lock()
        matchThreshold = min(0.95, max(0.30, newValue))
        lock.unlock()
        saveToDisk()
    }

    /// Loads an EXIF-orientation-corrected CGImage (safe on background threads, handles HEIC/JPEG/PNG/WebP)
    static func loadOrientedCGImage(url: URL, maxPixelSize: Int = 1600) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
    }

    /// Hasta 6 caras de la foto: cada una alineada, con su huella SFace y la persona guardada que más se le parece.
    func detectAndMatchFaces(url: URL) -> [DetectedFaceCrop] {
        guard let cg = Self.loadOrientedCGImage(url: url, maxPixelSize: 1600) else { return [] }
        let imgW = CGFloat(cg.width)
        let imgH = CGFloat(cg.height)
        guard imgW >= 64 && imgH >= 64 else { return [] }

        var crops: [DetectedFaceCrop] = []
        for face in embedder.faces(in: cg) {
            // Miniatura con margen (frente, barbilla y pelo) para mostrarla en la app.
            let r = face.rect
            let padX = r.width * 0.18, padY = r.height * 0.22
            let cropRect = CGRect(x: r.minX - padX, y: r.minY - padY, width: r.width + padX * 2, height: r.height + padY * 2)
                .intersection(CGRect(x: 0, y: 0, width: imgW, height: imgH)).integral
            guard cropRect.width >= 32, cropRect.height >= 32,
                  let faceCG = cg.cropping(to: cropRect),
                  let thumbJPEG = Self.encodeSquareThumbnailJPEG(cgImage: faceCG, size: 112) else { continue }

            let match = match(face.embedding)
            crops.append(DetectedFaceCrop(
                thumbnailJPEG: thumbJPEG,
                featurePrintData: face.embedding.data,
                matchedPersonId: match?.profile.id,
                matchedPersonName: match?.profile.name,
                matchDistance: match?.distance,
                sourcePath: url.path
            ))
        }
        return crops
    }

    /// Fast helper returning deduplicated recognized people names in a photo
    func recognizePeopleNames(url: URL) -> [String] {
        lock.lock()
        let hasProfiles = !profiles.isEmpty
        lock.unlock()
        guard hasProfiles else { return [] }

        let crops = detectAndMatchFaces(url: url)
        var names: [String] = []
        var seen: Set<String> = []
        for c in crops {
            if let name = c.matchedPersonName, !seen.contains(name.lowercased()) {
                seen.insert(name.lowercased())
                names.append(name)
            }
        }
        return names
    }

    /// Saves a labeled face crop to an existing or new PersonProfile (up to 16 diverse reference angles per person).
    /// If `replacingWrongPersonId` is provided, also records a negative rejection sample on the misidentified person
    /// and removes any accidental sample from that same photo!
    @discardableResult
    func registerFace(
        crop: DetectedFaceCrop,
        sourceFilename: String,
        personName: String,
        targetCategory: String = "Personal y Formación",
        targetSubtopic: String? = nil,
        replacingWrongPersonId: UUID? = nil
    ) -> PersonProfile {
        let cleanName = personName.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedSub = (targetSubtopic?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
            ?? "Viajes y Fotos Personales/\(cleanName)"
        let sample = FaceEmbeddingSample(
            featurePrintData: crop.featurePrintData,
            sourceFilename: sourceFilename,
            sourcePath: crop.sourcePath
        )

        lock.lock()
        // If correcting a wrong match, store negative rejection on the wrong person & drop any bad sample from this file
        if let wrongId = replacingWrongPersonId,
           let wrongIdx = profiles.firstIndex(where: { $0.id == wrongId && $0.name.caseInsensitiveCompare(cleanName) != .orderedSame }) {
            profiles[wrongIdx].samples.removeAll { $0.sourceFilename == sourceFilename }
            profiles[wrongIdx].rejectedFeaturePrints.append(crop.featurePrintData)
            if profiles[wrongIdx].rejectedFeaturePrints.count > 24 {
                profiles[wrongIdx].rejectedFeaturePrints.removeFirst(profiles[wrongIdx].rejectedFeaturePrints.count - 24)
            }
        }

        let resultProfile: PersonProfile
        if let idx = profiles.firstIndex(where: { $0.name.caseInsensitiveCompare(cleanName) == .orderedSame }) {
            profiles[idx].samples.append(sample)
            if profiles[idx].samples.count > 16 {
                profiles[idx].samples.removeFirst(profiles[idx].samples.count - 16)
            }
            if profiles[idx].avatarJPEGData == nil {
                profiles[idx].avatarJPEGData = crop.thumbnailJPEG
            }
            // Clear matching negative rejection if user explicitly confirms this person
            profiles[idx].rejectedFeaturePrints.removeAll { $0 == crop.featurePrintData }
            resultProfile = profiles[idx]
        } else {
            let created = PersonProfile(
                name: cleanName,
                targetCategory: targetCategory,
                targetSubtopic: resolvedSub,
                avatarJPEGData: crop.thumbnailJPEG,
                samples: [sample]
            )
            profiles.append(created)
            resultProfile = created
        }
        rebuildObservationCacheLocked()
        lock.unlock()

        saveToDisk()
        return resultProfile
    }

    /// Marks a detected face crop as NOT belonging to `wrongPersonId` (negative feedback so it won't falsely match again)
    func rejectFaceMatch(crop: DetectedFaceCrop, sourceFilename: String, wrongPersonId: UUID) {
        lock.lock()
        if let idx = profiles.firstIndex(where: { $0.id == wrongPersonId }) {
            profiles[idx].samples.removeAll { $0.sourceFilename == sourceFilename }
            profiles[idx].rejectedFeaturePrints.append(crop.featurePrintData)
            if profiles[idx].rejectedFeaturePrints.count > 24 {
                profiles[idx].rejectedFeaturePrints.removeFirst(profiles[idx].rejectedFeaturePrints.count - 24)
            }
            rebuildObservationCacheLocked()
        }
        lock.unlock()
        saveToDisk()
    }

    func updatePersonRouting(id: UUID, name: String, category: String, subtopic: String) {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty else { return }
        lock.lock()
        if let idx = profiles.firstIndex(where: { $0.id == id }) {
            profiles[idx].name = cleanName
            profiles[idx].targetCategory = category
            profiles[idx].targetSubtopic = subtopic.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        lock.unlock()
        saveToDisk()
    }

    func deletePerson(id: UUID) {
        lock.lock()
        profiles.removeAll { $0.id == id }
        cachedObservations.removeValue(forKey: id)
        cachedRejectedObservations.removeValue(forKey: id)
        lock.unlock()
        saveToDisk()
    }

    // MARK: - Internal Matching & Persistence

    /// La persona guardada más parecida a esta huella, o nada si no hay ninguna clara.
    func match(_ query: FaceEmbedding) -> (profile: PersonProfile, distance: Float)? {
        lock.lock()
        let snapshotProfiles = profiles
        let snapshotObs = cachedObservations
        let snapshotRejected = cachedRejectedObservations
        let threshold = matchThreshold
        lock.unlock()

        var scored: [(profile: PersonProfile, distance: Float)] = []
        for profile in snapshotProfiles {
            // Si dijiste "no es esta persona" para una cara muy parecida, no se propone.
            if let rejected = snapshotRejected[profile.id],
               rejected.contains(where: { query.distance(to: $0) <= Self.rejectionDistance }) {
                continue
            }
            guard let refs = snapshotObs[profile.id], !refs.isEmpty else { continue }
            let distances = refs.map { query.distance(to: $0) }.sorted()
            // La misma foto gana tal cual; si no, se mezclan las dos más cercanas para que un ángulo raro no decida.
            let effective: Float
            if distances[0] <= Self.exactDistance {
                effective = distances[0]
            } else if distances.count >= 3 {
                effective = distances[0] * 0.65 + distances[1] * 0.35
            } else {
                effective = distances[0]
            }
            scored.append((profile, effective))
        }

        scored.sort { $0.distance < $1.distance }
        guard let winner = scored.first, winner.distance <= threshold else { return nil }
        // Dos familiares casi empatados (hermanos de niños, por ejemplo): mejor no adivinar.
        if scored.count >= 2 && winner.distance > Self.exactDistance
            && scored[1].distance - winner.distance < Self.tieMargin {
            return nil
        }
        return winner
    }

    private func rebuildObservationCacheLocked() {
        cachedObservations = [:]
        cachedRejectedObservations = [:]
        for p in profiles {
            // Las huellas del motor viejo no se pueden comparar con las nuevas: se ignoran.
            cachedObservations[p.id] = p.samples.compactMap { FaceEmbedding(data: $0.featurePrintData) }
            cachedRejectedObservations[p.id] = p.rejectedFeaturePrints.compactMap { FaceEmbedding(data: $0) }
        }
    }

    private func loadFromDisk() {
        guard let data = try? Data(contentsOf: storeURL),
              let snap = try? JSONDecoder().decode(FaceStoreSnapshot.self, from: data) else {
            return
        }
        lock.lock()
        self.profiles = snap.profiles
        // El umbral guardado solo vale para el motor con el que se eligió.
        self.matchThreshold = snap.embeddingEngine == Self.engine ? snap.matchThreshold : Self.defaultThreshold
        rebuildObservationCacheLocked()
        lock.unlock()
    }

    private func saveToDisk() {
        lock.lock()
        let snap = FaceStoreSnapshot(profiles: profiles, matchThreshold: matchThreshold, embeddingEngine: Self.engine)
        lock.unlock()
        if let data = try? JSONEncoder().encode(snap) {
            try? data.write(to: storeURL, options: .atomic)
        }
    }

    private static func encodeSquareThumbnailJPEG(cgImage: CGImage, size: Int) -> Data? {
        guard let ctx = CGContext(
            data: nil,
            width: size,
            height: size,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return nil }
        ctx.interpolationQuality = .high
        let w = CGFloat(cgImage.width)
        let h = CGFloat(cgImage.height)
        let side = min(w, h)
        let srcRect = CGRect(x: (w - side) / 2, y: (h - side) / 2, width: side, height: side)
        guard let squareCG = cgImage.cropping(to: srcRect) else { return nil }
        ctx.draw(squareCG, in: CGRect(x: 0, y: 0, width: size, height: size))
        guard let scaled = ctx.makeImage() else { return nil }
        let rep = NSBitmapImageRep(cgImage: scaled)
        return rep.representation(using: .jpeg, properties: [.compressionFactor: 0.78])
    }
}
