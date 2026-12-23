import SwiftUI
import AppKit

// The living folder of the home screen: three sheets inside a glass folder, with the real files floating around it.
// Everything is a function of the clock, so the same code draws the arrival, the flight into the folder and the undo.

// MARK: - What flies

struct SceneCard: Identifiable, Equatable {
    enum Kind { case text, photo, video, audio, sheet, package, folder, doubt }
    enum Group { case ready, doubt, discard }
    let id: Int
    let kind: Kind
    let url: URL?
    let group: Group
    var ready: Bool { group == .ready }

    /// Where the card floats: position from the center of the folder, tilt, size and distance (as blur).
    struct Place { let x, y, angle, scale, blur: Double }

    static let readyPlaces: [Place] = [
        (-452, -118, -14, 0.92, 0), (-372, -196, 9, 0.78, 1.2), (-300, -92, -6, 1.12, 0), (-415, 38, 11, 1.02, 0),
        (-318, 126, -12, 0.84, 0.6), (-268, -214, 16, 0.66, 1.8), (-488, 152, -8, 0.70, 1.6), (-150, -236, -9, 0.82, 0.8),
        (-28, -262, 7, 0.70, 1.4), (112, -246, -13, 0.86, 0.4), (250, -214, 10, 1.02, 0), (330, -136, -7, 0.94, 0),
        (438, -168, 14, 0.72, 1.5), (404, -60, -11, 1.08, 0), (318, 62, 8, 0.82, 0.8), (458, 104, -15, 0.90, 0),
        (352, 168, 12, 0.72, 1.5), (-304, 14, 9, 0.70, 1.2)
    ].map { Place(x: $0.0, y: $0.1, angle: $0.2, scale: $0.3, blur: $0.4) }
    static let doubtPlaces: [Place] = [
        (-505, -10, 8, 0.80, 0.8), (-210, -150, -16, 0.86, 0), (300, -34, 12, 0.78, 0.4),
        (492, 24, 9, 0.82, 0.6), (398, -232, -10, 0.78, 1.0), (-392, 206, 14, 0.82, 0.4)
    ].map { Place(x: $0.0, y: $0.1, angle: $0.2, scale: $0.3, blur: $0.4) }

    /// What can go waits in a row under the folder, next to the bin.
    static let discardPlaces: [Place] = [
        (128, 236, -9, 0.60, 0), (52, 247, 8, 0.56, 0), (-24, 238, -6, 0.60, 0), (-98, 248, 10, 0.54, 0), (-168, 239, -8, 0.56, 0)
    ].map { Place(x: $0.0, y: $0.1, angle: $0.2, scale: $0.3, blur: $0.4) }
    static let bin = CGPoint(x: 222, y: 232)

    /// Spread a few cards over both sides instead of filling the list in order.
    static let readyOrder = [2, 13, 3, 10, 0, 15, 7, 11, 4, 9, 14, 1, 16, 8, 5, 12, 17, 6]
    static let doubtOrder = [1, 3, 0, 2, 4, 5]

    var place: Place {
        switch group {
        case .ready: return Self.readyPlaces[id % 18]
        case .doubt: return Self.doubtPlaces[(id - 100) % 6]
        case .discard: return Self.discardPlaces[(id - 200) % 5]
        }
    }

    static func kind(of item: BatchTriageItem) -> Kind { item.isDirectory ? .folder : kind(of: item.url) }

    static func kind(of url: URL) -> Kind {
        switch url.pathExtension.lowercased() {
        case "jpg", "jpeg", "png", "heic", "gif", "webp", "tiff", "tif", "bmp", "svg", "raw", "dng", "psd", "ai": return .photo
        case "mov", "mp4", "m4v", "avi", "mkv", "webm": return .video
        case "mp3", "m4a", "wav", "ogg", "aac", "flac", "opus", "aiff": return .audio
        case "xls", "xlsx", "csv", "numbers", "tsv": return .sheet
        case "zip", "dmg", "pkg", "rar", "7z", "gz", "tar", "iso": return .package
        default: return .text
        }
    }
}

// MARK: - Model

@MainActor
final class FolderSceneModel: ObservableObject {
    enum Motion {
        case waiting                // inside the folder, unseen
        case resting
        case entering(Double)       // flying into the folder since…
        case leaving(Double)        // coming out of the folder since…
        case dropping(Double)       // falling into the bin since…
    }
    struct Pulse { let start: Double; let strong: Bool }

    static let enterTime = 1.25, leaveTime = 0.95, dropTime = 0.8

    @Published private(set) var cards: [SceneCard] = []
    @Published private(set) var thumbnails: [Int: NSImage] = [:]
    /// Ready cards already inside the folder.
    @Published private(set) var arrived = 0
    /// Something is flying: draw even if the window is in the background.
    @Published private(set) var isFlying = false

    // Read by the drawing on every frame; publishing them would only repeat the work.
    private(set) var motions: [Int: Motion] = [:]
    private(set) var pulses: [Pulse] = []
    private(set) var swallows: [Double] = []
    /// The bin is only there when something can go.
    @Published private(set) var hasBin = false
    let born = FolderSceneModel.now
    let gaze = Gaze()
    private var pictures: Task<Void, Never>?
    /// The picture stays with the card while its file travels to another folder.
    private var known: [URL: NSImage] = [:]
    private var flights = 0 { didSet { isFlying = flights > 0 } }
    private var generation = 0
    private var nextDrop = 0.0

    static var now: Double { Date.timeIntervalSinceReferenceDate }
    var readyCards: [SceneCard] { cards.filter(\.ready) }

    /// Puts real files around the folder. With `flyOut`, they come out of it one after the other.
    func show(ready: [BatchTriageItem], doubts: [BatchTriageItem], discards: [URL] = [], flyOut: Bool) {
        generation += 1
        flights = 0
        var next: [SceneCard] = []
        for (slot, item) in zip(SceneCard.readyOrder, ready) {
            next.append(SceneCard(id: slot, kind: SceneCard.kind(of: item), url: item.isDirectory ? nil : item.url, group: .ready))
        }
        for (slot, item) in zip(SceneCard.doubtOrder, doubts) {
            next.append(SceneCard(id: 100 + slot, kind: .doubt, url: item.url, group: .doubt))
        }
        for (slot, url) in discards.prefix(5).enumerated() {
            next.append(SceneCard(id: 200 + slot, kind: SceneCard.kind(of: url), url: url, group: .discard))
        }
        hasBin = !discards.isEmpty
        cards = next
        arrived = 0
        motions = Dictionary(uniqueKeysWithValues: next.map { ($0.id, flyOut ? Motion.waiting : .resting) })
        loadPictures()
        if flyOut { release(next, every: 0.045) }
    }

    /// Sends the next ready card into the folder. False when none is left outside.
    @discardableResult
    func sendNext() -> Bool {
        let outside = readyCards.first { if case .resting = motions[$0.id] { return true } else { return false } }
        guard let card = outside else { return false }
        let mine = generation
        motions[card.id] = .entering(Self.now)
        flights += 1
        Task {
            try? await Task.sleep(for: .seconds(Self.enterTime))
            guard mine == generation else { return }
            motions[card.id] = .waiting
            arrived += 1
            flights -= 1
            pulse(strong: false)
        }
        return true
    }

    /// The card of a file that just went to the Trash falls into the bin.
    func drop(_ url: URL) {
        guard let card = cards.first(where: { $0.group == .discard && $0.url == url }), case .resting = motions[card.id] ?? .waiting else { return }
        let mine = generation, start = max(Self.now, nextDrop)   // one after the other, however fast the disk is
        nextDrop = start + 0.13
        motions[card.id] = .dropping(start)
        flights += 1
        Task {
            try? await Task.sleep(for: .seconds(start - Self.now + Self.dropTime))
            guard mine == generation else { return }
            motions[card.id] = .waiting
            swallows = swallows.suffix(4) + [Self.now]
            try? await Task.sleep(for: .seconds(0.5))
            if mine == generation { flights -= 1 }
        }
    }

    /// Without animation (Reduce Motion).
    func storeAll() {
        for card in readyCards { motions[card.id] = .waiting }
        arrived = readyCards.count
    }

    func releaseAll(animated: Bool) {
        arrived = 0
        guard animated else { readyCards.forEach { motions[$0.id] = .resting }; return }
        release(readyCards, every: 0.045)
    }

    func celebrate() { pulse(strong: true) }

    private func release(_ list: [SceneCard], every gap: Double) {
        let mine = generation
        flights += 1
        Task {
            for card in list {
                guard mine == generation else { return }
                motions[card.id] = .leaving(Self.now)
                try? await Task.sleep(for: .seconds(gap))
            }
            try? await Task.sleep(for: .seconds(Self.leaveTime))
            guard mine == generation else { return }
            for card in list { motions[card.id] = .resting }
            flights -= 1
        }
    }

    private func pulse(strong: Bool) {
        let time = Self.now
        pulses = pulses.filter { time - $0.start < 1.4 } + [Pulse(start: time, strong: strong)]
        guard strong else { return }
        let mine = generation
        flights += 1
        Task {
            try? await Task.sleep(for: .seconds(1.4))
            if mine == generation { flights -= 1 }
        }
    }

    /// Photos, videos and PDFs show their own first page. Cloud files that are not on this Mac keep a drawing:
    /// a thumbnail would download them.
    private func loadPictures() {
        pictures?.cancel()
        let wanted = cards.filter { $0.group != .doubt && $0.url != nil && $0.kind != .audio && $0.kind != .package }
        let urls = Dictionary(uniqueKeysWithValues: wanted.map { ($0.id, $0.url!) })
        known = known.filter { urls.values.contains($0.key) }
        thumbnails = urls.compactMapValues { known[$0] }
        pictures = Task {
            for (id, url) in urls.sorted(by: { $0.key < $1.key }) where thumbnails[id] == nil {
                let local = await Task.detached { !FeatureExtractor.isCloudDatalessPlaceholder(url: url) }.value
                guard local, !Task.isCancelled else { continue }
                let image = await FileThumbnailView.generateThumbnail(for: url, size: 48)
                guard !Task.isCancelled else { return }
                if let image { thumbnails[id] = image; known[url] = image }
            }
        }
    }
}

/// Where the pointer is, followed with a little delay so the folder turns softly.
final class Gaze {
    var target = CGPoint.zero      // -0.5 … 0.5
    private(set) var current = CGPoint.zero
    private var last = 0.0

    func step(to time: Double) {
        let elapsed = min(max(time - last, 0), 0.1)
        last = time
        let pull = 1 - pow(0.0065, elapsed)
        current.x += (target.x - current.x) * pull
        current.y += (target.y - current.y) * pull
    }
}

// MARK: - Perspective

/// A plane of the folder: all share the same point of view and differ in how close they are.
private struct FolderPlane: GeometryEffect {
    var turn: Double      // degrees around the vertical axis
    var tip: Double       // degrees around the horizontal axis
    var depth: Double
    var open: Double = 0  // the front leaf leans towards the viewer, hinged at the bottom

    func effectValue(size: CGSize) -> ProjectionTransform {
        func rotation(_ degrees: Double, _ x: CGFloat, _ y: CGFloat, _ z: CGFloat) -> CATransform3D {
            CATransform3DMakeRotation(degrees * .pi / 180, x, y, z)
        }
        var t = CATransform3DMakeTranslation(-size.width / 2, -size.height / 2, 0)
        if open != 0 {
            t = CATransform3DConcat(t, CATransform3DMakeTranslation(0, -size.height / 2, 0))
            t = CATransform3DConcat(t, rotation(-open, 1, 0, 0))
            t = CATransform3DConcat(t, CATransform3DMakeTranslation(0, size.height / 2, 0))
        }
        t = CATransform3DConcat(t, CATransform3DMakeTranslation(0, 0, depth))
        t = CATransform3DConcat(t, rotation(5, 0, 0, 1))
        t = CATransform3DConcat(t, rotation(turn, 0, 1, 0))
        t = CATransform3DConcat(t, rotation(tip, 1, 0, 0))
        var eye = CATransform3DIdentity
        eye.m34 = -1 / 1500
        t = CATransform3DConcat(t, eye)
        t = CATransform3DConcat(t, CATransform3DMakeTranslation(size.width / 2, size.height / 2, 0))
        return ProjectionTransform(t)
    }
}

private struct FolderBackShape: Shape {
    func path(in rect: CGRect) -> Path {
        // The classic tab on the left, drawn for 440 × 330.
        var p = Path()
        p.move(to: CGPoint(x: 26, y: 0))
        p.addLine(to: CGPoint(x: 150, y: 0))
        p.addCurve(to: CGPoint(x: 171, y: 12), control1: CGPoint(x: 160, y: 0), control2: CGPoint(x: 166, y: 4))
        p.addLine(to: CGPoint(x: 183, y: 30))
        p.addCurve(to: CGPoint(x: 204, y: 42), control1: CGPoint(x: 188, y: 38), control2: CGPoint(x: 194, y: 42))
        p.addLine(to: CGPoint(x: 414, y: 42))
        p.addArc(center: CGPoint(x: 414, y: 68), radius: 26, startAngle: .degrees(-90), endAngle: .degrees(0), clockwise: false)
        p.addLine(to: CGPoint(x: 440, y: 304))
        p.addArc(center: CGPoint(x: 414, y: 304), radius: 26, startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
        p.addLine(to: CGPoint(x: 26, y: 330))
        p.addArc(center: CGPoint(x: 26, y: 304), radius: 26, startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false)
        p.addLine(to: CGPoint(x: 0, y: 26))
        p.addArc(center: CGPoint(x: 26, y: 26), radius: 26, startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
        p.closeSubpath()
        return p.applying(CGAffineTransform(scaleX: rect.width / 440, y: rect.height / 330))
    }
}

private struct SparkShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: 0, y: -28))
        p.addCurve(to: CGPoint(x: 28, y: 0), control1: CGPoint(x: 2.5, y: -8), control2: CGPoint(x: 8, y: -2.5))
        p.addCurve(to: CGPoint(x: 0, y: 28), control1: CGPoint(x: 8, y: 2.5), control2: CGPoint(x: 2.5, y: 8))
        p.addCurve(to: CGPoint(x: -28, y: 0), control1: CGPoint(x: -2.5, y: 8), control2: CGPoint(x: -8, y: 2.5))
        p.addCurve(to: CGPoint(x: 0, y: -28), control1: CGPoint(x: -8, y: -2.5), control2: CGPoint(x: -2.5, y: -8))
        return p.applying(CGAffineTransform(scaleX: rect.width / 56, y: rect.height / 56).concatenating(
            CGAffineTransform(translationX: rect.midX, y: rect.midY)))
    }
}

// MARK: - View

struct FolderScene: View {
    /// The drawing is designed at this size and scaled to the window.
    static let size = CGSize(width: 1120, height: 570)
    private static let center = CGPoint(x: 560, y: 296)
    private static let folder = CGSize(width: 440, height: 330)

    @ObservedObject var model: FolderSceneModel
    /// A light goes over the folder while Ordivo looks at the files.
    var isLooking = false
    /// The pointer is moving over the folder. At rest, half the frames are enough for a slow float.
    var isFollowed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.controlActiveState) private var activeState

    var body: some View {
        let still = reduceMotion || (activeState == .inactive && !model.isFlying && !isLooking)
        TimelineView(.animation(minimumInterval: model.isFlying || isFollowed ? 1 / 60 : 1 / 24, paused: still)) { timeline in
            frame(at: reduceMotion ? model.born + 60 : timeline.date.timeIntervalSinceReferenceDate)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .accessibilityHidden(true)
    }

    private func frame(at time: Double) -> some View {
        if !reduceMotion { model.gaze.step(to: time) }
        let gaze = model.gaze.current
        let turn = -23 + gaze.x * 22, tip = 9 - gaze.y * 14
        let glow = pulse(at: time, strong: 1.0, weak: 0.22)
        let breathe = reduceMotion ? 0 : sin(time * 0.9) * 4

        return ZStack {
            Ellipse()
                .fill(EllipticalGradient(stops: [
                    .init(color: Color(hex: "5C78FF").opacity(0.62), location: 0),
                    .init(color: Color(hex: "5A46DC").opacity(0.26), location: 0.48),
                    .init(color: .clear, location: 1)], center: .center, startRadiusFraction: 0, endRadiusFraction: 0.5))
                .frame(width: 920, height: 760)
                .scaleEffect(1 + glow * 0.30)
                .brightness(glow * 0.22)
                .position(Self.center)

            inside(time: time, turn: turn, tip: tip).offset(y: breathe)

            cards(at: time, gaze: gaze) { $0.group != .discard }

            front(time: time, turn: turn, tip: tip).offset(y: breathe)

            if model.hasBin {
                bin(at: time)
                cards(at: time, gaze: gaze) { $0.group == .discard }
            }

            spark(at: time).offset(y: breathe)
        }
    }

    // MARK: Folder

    private func inside(time: Double, turn: Double, tip: Double) -> some View {
        ZStack {
            FolderBackShape()
                .fill(LinearGradient(colors: [.white.opacity(0.34), .white.opacity(0.10)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(FolderBackShape().stroke(Color.white.opacity(0.55), lineWidth: 1.5))
                .frame(width: Self.folder.width, height: Self.folder.height)
                .modifier(FolderPlane(turn: turn, tip: tip, depth: -44))
            sheet(0, "FF6A5E", "FFA63D", depth: -26, x: 16, top: 22, time: time, turn: turn, tip: tip)
            sheet(1, "7A2BFF", "C63BFF", depth: -8, x: 4, top: 46, time: time, turn: turn, tip: tip)
            sheet(2, "1FE6F2", "4C8DF7", depth: 10, x: -8, top: 70, time: time, turn: turn, tip: tip)
        }
        .position(Self.center)
    }

    private func sheet(_ index: Int, _ from: String, _ to: String, depth: Double, x: Double, top: Double,
                       time: Double, turn: Double, tip: Double) -> some View {
        // They rise when the window opens and bounce when a file lands.
        let birth = reduceMotion ? 1 : min(max((time - model.born - 0.15 - Double(index) * 0.12) / 0.9, 0), 1)
        let rise = birth < 1 ? 70 * pow(1 - birth, 3) - sin(birth * .pi) * 12 : 0
        let bounce = pulse(at: time, strong: -20, weak: 5 + Double(index) * 2)
        return Color.clear
            .frame(width: Self.folder.width, height: Self.folder.height)
            .overlay(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(LinearGradient(colors: [Color(hex: from), Color(hex: to)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(LinearGradient(colors: [.white.opacity(0.65), .white.opacity(0.05)], startPoint: .top, endPoint: .center), lineWidth: 1.5))
                    .shadow(color: .black.opacity(0.28), radius: 16, y: 8)
                    .frame(width: 372, height: 306 - top)
                    .offset(x: 34 + x, y: top + rise + bounce)
            }
            .modifier(FolderPlane(turn: turn, tip: tip, depth: depth))
            .opacity(min(1, birth * 2))
    }

    /// Frosted glass: what is inside, blurred and cut with the shape of the leaf, under a cold reflection.
    private func front(time: Double, turn: Double, tip: Double) -> some View {
        let leaf = RoundedRectangle(cornerRadius: 26, style: .continuous)
        func placed<V: View>(_ content: V) -> some View {
            Color.clear
                .frame(width: Self.folder.width, height: Self.folder.height)
                .overlay(alignment: .topLeading) { content.frame(width: 448, height: 248).offset(x: -4, y: 84) }
                .modifier(FolderPlane(turn: turn, tip: tip, depth: 30, open: 20))
                .position(Self.center)
        }
        let sweep = isLooking && !reduceMotion ? (time.truncatingRemainder(dividingBy: 1.9)) / 1.9 : -1
        return ZStack {
            placed(leaf.fill(Color.black.opacity(0.5))).blur(radius: 34).offset(y: 40).opacity(0.75)
            ZStack {
                Color(hex: "3A4FA8").opacity(0.35)
                inside(time: time, turn: turn, tip: tip).blur(radius: 15).saturation(1.35)
            }
            .mask { placed(leaf) }
            placed(
                leaf.fill(LinearGradient(stops: [
                    .init(color: Color(hex: "D6F6FF").opacity(0.46), location: 0),
                    .init(color: Color(hex: "78BEFF").opacity(0.24), location: 0.48),
                    .init(color: Color(hex: "B0A8FF").opacity(0.34), location: 1)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay(alignment: .topLeading) {
                        VStack(alignment: .leading, spacing: 23) {
                            Capsule().fill(Color.white.opacity(0.30)).frame(width: 196, height: 11)
                            Capsule().fill(Color.white.opacity(0.24)).frame(width: 244, height: 11)
                            Capsule().fill(Color.white.opacity(0.20)).frame(width: 150, height: 11)
                        }
                        .blur(radius: 2)
                        .offset(x: 92, y: 62)
                    }
                    .overlay {
                        if sweep >= 0 {
                            LinearGradient(colors: [.clear, .white.opacity(0.55), .clear], startPoint: .leading, endPoint: .trailing)
                                .frame(width: 150).blur(radius: 10).rotationEffect(.degrees(14))
                                .offset(x: -340 + sweep * 680)
                                .frame(width: 448, height: 248).clipShape(leaf)
                        }
                    }
                    .overlay(leaf.strokeBorder(LinearGradient(colors: [.white.opacity(0.85), .white.opacity(0.30)], startPoint: .top, endPoint: .bottom), lineWidth: 1.5))
            )
        }
    }

    /// A small glass bin that opens its mouth a little every time it swallows.
    private func bin(at time: Double) -> some View {
        let gulp = reduceMotion ? 0 : model.swallows.reduce(0.0) { total, start in
            let t = (time - start) / 0.45
            return t > 0 && t < 1 ? total + sin(t * .pi) : total
        }
        return Image(systemName: "trash")
            .font(.system(size: 25, weight: .medium))
            .foregroundStyle(Color(hex: "D9DDF2"))
            .frame(width: 62, height: 62)
            .background(Circle().fill(LinearGradient(colors: [.white.opacity(0.26), .white.opacity(0.07)], startPoint: .top, endPoint: .bottom)))
            .overlay(Circle().strokeBorder(LinearGradient(colors: [.white.opacity(0.7), .white.opacity(0.15)], startPoint: .top, endPoint: .bottom), lineWidth: 1.5))
            .shadow(color: Color(hex: "9AA4FF").opacity(0.25 + min(gulp, 1) * 0.6), radius: 16)
            .scaleEffect(1 + min(gulp, 1.4) * 0.16)
            .position(x: Self.center.x + SceneCard.bin.x, y: Self.center.y + SceneCard.bin.y)
            .transition(.scale.combined(with: .opacity))
    }

    private func spark(at time: Double) -> some View {
        var grow = 1.0, angle = reduceMotion ? 0 : sin(time * 0.7) * 8
        if let last = model.pulses.last(where: \.strong), time - last.start < 1.3, time >= last.start {
            let t = (time - last.start) / 1.3
            grow = t < 0.35 ? 1 + 2.2 * ease(t / 0.35) : 3.2 - 2.2 * ease((t - 0.35) / 0.65)
            angle += 180 * ease(t)
        }
        return SparkShape()
            .fill(Color(hex: "E9FEFF"))
            .frame(width: 56, height: 56)
            .shadow(color: Color(hex: "8CF0FF").opacity(0.95), radius: 14)
            .scaleEffect(grow * (reduceMotion ? 1 : 1 + sin(time * 2.1) * 0.05))
            .rotationEffect(.degrees(angle))
            .position(x: Self.center.x + 220, y: Self.center.y - 152)
    }

    // MARK: Files

    private func cards(at time: Double, gaze: CGPoint, where included: @escaping (SceneCard) -> Bool) -> some View {
        Canvas { context, _ in
            // Small ones are further away: they go first.
            for card in model.cards.filter(included).sorted(by: { $0.place.scale < $1.place.scale }) {
                guard let pose = pose(of: card, at: time, gaze: gaze), pose.opacity > 0.01,
                      let picture = context.resolveSymbol(id: card.id) else { continue }
                var layer = context
                layer.translateBy(x: Self.center.x + pose.x, y: Self.center.y + pose.y)
                layer.rotate(by: .degrees(pose.angle))
                layer.scaleBy(x: pose.scale, y: pose.scale)
                layer.opacity = pose.opacity
                layer.draw(picture, at: .zero)
            }
        } symbols: {
            ForEach(model.cards.filter(included)) { card in
                SceneCardView(kind: card.kind, picture: model.thumbnails[card.id], type: card.url?.pathExtension.uppercased() ?? "")
                    .saturation(card.group == .discard ? 0.25 : 1)
                    .brightness(card.group == .discard ? -0.12 : 0)
                    .padding(26)   // room for the shadow
                    .blur(radius: card.place.blur)
                    .tag(card.id)
            }
        }
        .padding(.bottom, -70)   // the row of what can go casts its shadow below the scene
    }

    private struct Pose { var x, y, angle, scale, opacity: Double }

    private func pose(of card: SceneCard, at time: Double, gaze: CGPoint) -> Pose? {
        let place = card.place
        let seed = Double(card.id)
        let wave = reduceMotion ? 0 : sin(time * 2 * .pi / (9 + (seed * 37).truncatingRemainder(dividingBy: 23) / 4) + seed * 1.7)
        let near = place.scale * 34
        var pose = Pose(x: place.x - gaze.x * near, y: place.y - gaze.y * near * 0.6 + wave * 8,
                        angle: place.angle + wave * 1.6, scale: place.scale, opacity: 1)
        switch model.motions[card.id] ?? .resting {
        case .waiting: return nil
        case .resting: return pose
        case .entering(let start):
            return flight(card, from: pose, progress: (time - start) / FolderSceneModel.enterTime)
        case .leaving(let start):
            if card.group == .discard {   // these never were in the folder: they rise in their place
                let t = ease(min(max((time - start) / FolderSceneModel.leaveTime, 0), 1))
                pose.y += (1 - t) * 34
                pose.opacity = t
                return pose
            }
            pose = flight(card, from: pose, progress: 1 - ease(min(max((time - start) / FolderSceneModel.leaveTime, 0), 1)))
            return pose
        case .dropping(let start):
            return fall(from: pose, progress: (time - start) / FolderSceneModel.dropTime)
        }
    }

    /// A little hop and down into the bin, turning and shrinking.
    private func fall(from rest: Pose, progress: Double) -> Pose {
        let p = min(max(progress, 0), 1), across = ease(p)
        let hop = sin(p * .pi) * (34 + abs(SceneCard.bin.x - rest.x) * 0.10)
        return Pose(x: rest.x + (SceneCard.bin.x - rest.x) * across,
                    y: rest.y + (SceneCard.bin.y - 10 - rest.y) * across - hop,
                    angle: rest.angle + 70 * across,
                    scale: rest.scale * (1 - 0.72 * p * p),
                    opacity: p > 0.88 ? (1 - p) / 0.12 : 1)
    }

    /// Up in an arc, over the mouth of the folder and down behind its front leaf.
    private func flight(_ card: SceneCard, from rest: Pose, progress: Double) -> Pose {
        let p = min(max(progress, 0), 1)
        let mouth = Double((card.id * 47) % 190) - 95
        let side: Double = rest.x < 0 ? -1 : 1
        let top = Pose(x: mouth + side * 70, y: -236, angle: side * 16, scale: 0.98, opacity: 1)
        let end = Pose(x: mouth * 0.8, y: 96, angle: 5, scale: 0.80, opacity: 1)
        func mix(_ a: Pose, _ b: Pose, _ x: Double, _ y: Double) -> Pose {
            Pose(x: a.x + (b.x - a.x) * x, y: a.y + (b.y - a.y) * y, angle: a.angle + (b.angle - a.angle) * x,
                 scale: a.scale + (b.scale - a.scale) * x, opacity: 1)
        }
        if p < 0.5 {
            let u = p / 0.5
            return mix(rest, top, ease(u), 1 - pow(1 - ease(u), 1.6))
        }
        let u = (p - 0.5) / 0.5
        var pose = mix(top, end, 1 - pow(1 - u, 2), u * u)
        pose.opacity = u > 0.86 ? (1 - u) / 0.14 : 1
        return pose
    }

    // MARK: Curves

    private func ease(_ t: Double) -> Double {
        let x = min(max(t, 0), 1)
        return x < 0.5 ? 4 * x * x * x : 1 - pow(-2 * x + 2, 3) / 2
    }

    /// Sum of the recent landings, each one a soft bump.
    private func pulse(at time: Double, strong: Double, weak: Double) -> Double {
        guard !reduceMotion else { return 0 }
        return model.pulses.reduce(0) { total, pulse in
            let length = pulse.strong ? 1.0 : 0.3
            let t = (time - pulse.start) / length
            return t > 0 && t < 1 ? total + sin(t * .pi) * (pulse.strong ? strong : weak) : total
        }
    }
}

/// A file as a small sheet: its own picture when there is one, a simple drawing otherwise.
struct SceneCardView: View {
    let kind: SceneCard.Kind
    let picture: NSImage?
    let type: String

    /// Pages are white: a colored label tells them apart from afar.
    private var labelColor: String? {
        switch kind {
        case .text: return type == "PDF" ? "E4564B" : "4F7BF0"
        case .sheet: return "2FB28A"
        default: return nil
        }
    }

    var body: some View {
        ZStack {
            if let picture {
                Image(nsImage: picture).resizable().scaledToFill().frame(width: 64, height: 80)
                    .overlay(alignment: .bottomLeading) {
                        if let labelColor, !type.isEmpty {
                            Text(type.prefix(4)).font(.system(size: 10, weight: .heavy)).foregroundStyle(.white)
                                .padding(.horizontal, 5).padding(.vertical, 2.5)
                                .background(Color(hex: labelColor), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                                .padding(6)
                        }
                    }
            } else {
                drawing
            }
        }
        .frame(width: 64, height: 80)
        .background(Color(hex: "F6F8FC"))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.white.opacity(0.7), lineWidth: 1))
        .shadow(color: Color(hex: "04081E").opacity(0.42), radius: 14, y: 10)
    }

    @ViewBuilder private var drawing: some View {
        switch kind {
        case .text:
            VStack(alignment: .leading, spacing: 6) {
                Capsule().fill(Color(hex: "4F7BF0")).frame(width: 24, height: 6).padding(.bottom, 3)
                ForEach([42, 37, 42, 26], id: \.self) { Capsule().fill(Color(hex: "C6CCDB")).frame(width: $0, height: 4) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(.leading, 11).padding(.top, 13)
        case .photo:
            ZStack {
                LinearGradient(colors: [Color(hex: "8FD3F4"), Color(hex: "C9E6F5")], startPoint: .top, endPoint: .bottom)
                Circle().fill(Color(hex: "FFF3D6")).frame(width: 16, height: 16).offset(x: 14, y: -18)
                symbol("mountain.2.fill", "3B7EA8", 34).offset(y: 18)
            }
        case .video: ZStack { Color(hex: "2B2F4A"); symbol("play.circle.fill", "FFFFFF", 28).opacity(0.92) }
        case .audio: ZStack { Color(hex: "E9E3FF"); symbol("waveform", "6D52E0", 28) }
        case .sheet: ZStack { Color(hex: "EAF6F1"); symbol("tablecells.fill", "2FB28A", 30) }
        case .package: ZStack { Color(hex: "FFF1DA"); symbol("shippingbox.fill", "C98A3C", 28) }
        case .folder: ZStack { Color(hex: "DDF3FB"); symbol("folder.fill", "2F9DC9", 30) }
        case .doubt: ZStack { Color(hex: "FFE3DA"); symbol("questionmark", "C9452A", 28) }
        }
    }

    private func symbol(_ name: String, _ hex: String, _ size: CGFloat) -> some View {
        Image(systemName: name).font(.system(size: size, weight: .semibold)).foregroundStyle(Color(hex: hex))
    }
}
