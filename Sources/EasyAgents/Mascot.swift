import SwiftUI

/// Meu querido, the EasyAgents mascot: a kind little robot in a hard hat, with a hammer in one
/// hand and a roll of electrical tape in the other. Drawn on a 240 × 240 grid, the same drawing
/// as `docs/assets/meu-querido.svg`. Shared by the Mac app and the iPhone app.
struct Mascot: View {
    enum Mood: Equatable {
        /// Nothing needs you: smiles and blinks.
        case calm
        /// A session waits on you: hammer up, wide eyes, an orange "!".
        case alert
        /// Sessions are working: focused, hammering.
        case focus
        /// A session just finished: happy eyes and sparkles.
        case happy
    }

    var mood: Mood = .calm
    /// Blinking, hammering and the beating heart. Off for still images (the app icon).
    var animated = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if animated && !reduceMotion {
            TimelineView(.animation(minimumInterval: 1 / 20)) { context in
                MascotDrawing(mood: mood, time: context.date.timeIntervalSinceReferenceDate)
            }
        } else {
            MascotDrawing(mood: mood, time: nil)
        }
    }
}

/// The drawing itself. `time` drives the animation; nil draws the resting frame.
struct MascotDrawing: View {
    let mood: Mascot.Mood
    let time: TimeInterval?

    static let ink = Color(red: 0.133, green: 0.188, blue: 0.302)
    static let body = Color(red: 0.933, green: 0.949, blue: 0.976)
    static let shade = Color(red: 0.812, green: 0.847, blue: 0.918)
    static let screen = Color(red: 0.106, green: 0.145, blue: 0.251)
    static let glow = Color(red: 0.624, green: 0.878, blue: 1.0)
    static let hat = Color(red: 0.965, green: 0.725, blue: 0.220)
    static let hatLight = Color(red: 1.0, green: 0.820, blue: 0.400)
    static let blue = Color(red: 0.435, green: 0.608, blue: 0.961)
    static let cheek = Color(red: 1.0, green: 0.561, blue: 0.659)
    static let tape = Color(red: 0.169, green: 0.188, blue: 0.231)
    static let wood = Color(red: 0.725, green: 0.467, blue: 0.231)
    static let steel = Color(red: 0.604, green: 0.651, blue: 0.741)
    static let warning = Color(red: 0.953, green: 0.647, blue: 0.231)

    var body: some View {
        Canvas { context, size in
            let scale = min(size.width, size.height) / 240
            context.translateBy(x: (size.width - 240 * scale) / 2, y: (size.height - 240 * scale) / 2)
            context.scaleBy(x: scale, y: scale)
            draw(in: &context)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityLabel(Text("Meu querido"))
    }

    // MARK: - Animation

    /// 1 = eyes open, close to 0 during a blink (every 4.2 s).
    private var eyeOpen: CGFloat {
        guard let time = time, mood == .calm || mood == .alert else { return 1 }
        let phase = time.truncatingRemainder(dividingBy: 4.2) / 4.2
        guard phase > 0.9, phase < 0.98 else { return 1 }
        return CGFloat(max(0.08, abs(phase - 0.94) / 0.04))
    }

    /// Degrees the hammer arm turns around the shoulder.
    private var hammerAngle: Double {
        switch mood {
        case .alert: return 26
        case .focus:
            guard let time = time else { return 20 }
            return 22 + 26 * sin(time * 2 * .pi / 0.9)
        default: return 0
        }
    }

    private var heartOpacity: Double {
        guard let time = time else { return 1 }
        return 0.72 + 0.28 * cos(time * 2 * .pi / 1.6)
    }

    // MARK: - Drawing

    private func stroke(_ path: Path, _ context: inout GraphicsContext, width: CGFloat = 4, color: Color = ink) {
        context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
    }

    private func fillStroke(_ path: Path, _ fill: Color, _ context: inout GraphicsContext, width: CGFloat = 4) {
        context.fill(path, with: .color(fill))
        stroke(path, &context, width: width)
    }

    private func rounded(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> Path {
        Path(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: r, style: .continuous)
    }

    private func circle(_ cx: CGFloat, _ cy: CGFloat, _ r: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: cx - r, y: cy - r, width: 2 * r, height: 2 * r))
    }

    private func arm(from: CGPoint, control: CGPoint, to: CGPoint) -> Path {
        var path = Path()
        path.move(to: from)
        path.addQuadCurve(to: to, control: control)
        return path
    }

    private func draw(in context: inout GraphicsContext) {
        // Shadow and legs
        context.fill(Path(ellipseIn: CGRect(x: 64, y: 219, width: 112, height: 14)), with: .color(.black.opacity(0.22)))
        for x in [94.0, 128.0] {
            fillStroke(rounded(x, 192, 18, 28, 8), Self.shade, &context)
        }

        // Hammer arm, turning around the shoulder
        var hammerArm = context
        hammerArm.translateBy(x: 84, y: 150)
        hammerArm.rotate(by: .degrees(hammerAngle))
        hammerArm.translateBy(x: -84, y: -150)
        let leftArm = arm(from: CGPoint(x: 84, y: 150), control: CGPoint(x: 58, y: 154), to: CGPoint(x: 48, y: 176))
        stroke(leftArm, &hammerArm, width: 13)
        stroke(leftArm, &hammerArm, width: 5, color: Self.shade)
        var hammer = hammerArm
        hammer.translateBy(x: 48, y: 176)
        hammer.rotate(by: .degrees(-24))
        hammer.translateBy(x: -48, y: -176)
        fillStroke(rounded(43, 112, 10, 70, 4), Self.wood, &hammer)
        fillStroke(rounded(22, 102, 52, 20, 5), Self.steel, &hammer)
        hammer.fill(rounded(26, 106, 16, 5, 2.5), with: .color(.white.opacity(0.55)))
        fillStroke(circle(48, 176, 11), Self.body, &hammerArm)

        // Tape arm
        let rightArm = arm(from: CGPoint(x: 156, y: 150), control: CGPoint(x: 182, y: 154), to: CGPoint(x: 190, y: 174))
        stroke(rightArm, &context, width: 13)
        stroke(rightArm, &context, width: 5, color: Self.shade)
        fillStroke(circle(198, 186, 19), Self.tape, &context)
        fillStroke(circle(198, 186, 8), Self.body, &context, width: 3)
        var strip = Path()
        strip.move(to: CGPoint(x: 212, y: 196))
        strip.addLine(to: CGPoint(x: 218, y: 214))
        strip.addLine(to: CGPoint(x: 208, y: 212))
        strip.closeSubpath()
        fillStroke(strip, Self.tape, &context, width: 3)
        fillStroke(circle(190, 174, 11), Self.body, &context)

        // Body and heart
        fillStroke(rounded(78, 128, 84, 70, 22), Self.body, &context)
        context.fill(rounded(100, 146, 40, 28, 9), with: .color(Self.shade))
        context.fill(circle(120, 160, 6.5), with: .color(Self.blue.opacity(heartOpacity)))

        // Head, ear bolts and screen
        fillStroke(rounded(56, 58, 128, 76, 30), Self.body, &context)
        for cx in [56.0, 184.0] {
            fillStroke(circle(cx, 96, 8), Self.blue, &context)
        }
        context.fill(rounded(70, 72, 100, 50, 21), with: .color(Self.screen))
        drawFace(in: &context)

        // Hard hat
        var dome = Path()
        dome.move(to: CGPoint(x: 66, y: 64))
        dome.addCurve(to: CGPoint(x: 174, y: 64), control1: CGPoint(x: 66, y: 22), control2: CGPoint(x: 174, y: 22))
        dome.closeSubpath()
        fillStroke(dome, Self.hat, &context)
        fillStroke(rounded(111, 27, 18, 36, 7), Self.hatLight, &context, width: 3.5)
        var shine = Path()
        shine.move(to: CGPoint(x: 80, y: 50))
        shine.addCurve(to: CGPoint(x: 104, y: 30), control1: CGPoint(x: 84, y: 38), control2: CGPoint(x: 94, y: 32))
        stroke(shine, &context, color: .white.opacity(0.55))
        fillStroke(rounded(48, 58, 144, 13, 6.5), Self.hat, &context)

        // Extras by mood
        if mood == .alert {
            fillStroke(circle(206, 40, 17), Self.warning, &context)
            context.fill(rounded(203.5, 29, 5, 14, 2.5), with: .color(.white))
            context.fill(circle(206, 49, 2.8), with: .color(.white))
        }
        if mood == .happy {
            for (x, y, r) in [(216.0, 150.0, 7.0), (226.0, 132.0, 4.5), (36.0, 74.0, 5.0)] {
                context.fill(sparkle(x, y, r), with: .color(Self.hatLight))
            }
        }
    }

    private func drawFace(in context: inout GraphicsContext) {
        var face = context
        // Blink: squash the eyes vertically around their middle.
        face.translateBy(x: 0, y: 93)
        face.scaleBy(x: 1, y: eyeOpen)
        face.translateBy(x: 0, y: -93)
        switch mood {
        case .calm:
            for cx in [100.0, 140.0] {
                face.fill(Path(ellipseIn: CGRect(x: cx - 7, y: 84, width: 14, height: 18)), with: .color(Self.glow))
                face.fill(circle(cx + 2.5, 89.5, 2.4), with: .color(.white))
            }
        case .alert:
            for cx in [100.0, 140.0] {
                face.fill(Path(ellipseIn: CGRect(x: cx - 8.5, y: 81, width: 17, height: 22)), with: .color(Self.glow))
                face.fill(circle(cx + 3, 88, 3), with: .color(.white))
            }
        case .focus:
            for cx in [100.0, 140.0] {
                var line = Path()
                line.move(to: CGPoint(x: cx - 8, y: 94))
                line.addLine(to: CGPoint(x: cx + 8, y: 94))
                stroke(line, &context, width: 5, color: Self.glow)
            }
        case .happy:
            for cx in [100.0, 140.0] {
                var arc = Path()
                arc.move(to: CGPoint(x: cx - 8, y: 96))
                arc.addQuadCurve(to: CGPoint(x: cx + 8, y: 96), control: CGPoint(x: cx, y: 84))
                stroke(arc, &context, width: 5, color: Self.glow)
            }
        }
        // Mouth
        switch mood {
        case .alert:
            context.fill(Path(ellipseIn: CGRect(x: 115, y: 103.5, width: 10, height: 11)), with: .color(Self.glow))
        case .focus:
            var mouth = Path()
            mouth.move(to: CGPoint(x: 112, y: 108))
            mouth.addQuadCurve(to: CGPoint(x: 128, y: 108), control: CGPoint(x: 120, y: 112))
            stroke(mouth, &context, color: Self.glow)
        case .happy:
            var mouth = Path()
            mouth.move(to: CGPoint(x: 104, y: 104))
            mouth.addQuadCurve(to: CGPoint(x: 136, y: 104), control: CGPoint(x: 120, y: 120))
            mouth.closeSubpath()
            context.fill(mouth, with: .color(Self.glow))
        case .calm:
            var mouth = Path()
            mouth.move(to: CGPoint(x: 107, y: 105))
            mouth.addQuadCurve(to: CGPoint(x: 133, y: 105), control: CGPoint(x: 120, y: 115))
            stroke(mouth, &context, color: Self.glow)
        }
        for cx in [84.0, 156.0] {
            context.fill(circle(cx, 106, 4.5), with: .color(Self.cheek.opacity(0.75)))
        }
    }

    private func sparkle(_ x: Double, _ y: Double, _ r: Double) -> Path {
        var path = Path()
        let k = r * 0.3
        path.move(to: CGPoint(x: x, y: y - r))
        path.addLine(to: CGPoint(x: x + k, y: y - k))
        path.addLine(to: CGPoint(x: x + r, y: y))
        path.addLine(to: CGPoint(x: x + k, y: y + k))
        path.addLine(to: CGPoint(x: x, y: y + r))
        path.addLine(to: CGPoint(x: x - k, y: y + k))
        path.addLine(to: CGPoint(x: x - r, y: y))
        path.addLine(to: CGPoint(x: x - k, y: y - k))
        path.closeSubpath()
        return path
    }
}

/// The app icon: Meu querido's head, winking, on the blue tile. `fullBleed` fills the whole
/// square (iOS masks it); otherwise it follows the macOS icon grid, with margins and a shadow.
struct MascotIcon: View {
    var fullBleed = false

    var body: some View {
        GeometryReader { geometry in
            let side = min(geometry.size.width, geometry.size.height)
            let tile = fullBleed ? side : side * 824 / 1024
            ZStack {
                RoundedRectangle(cornerRadius: fullBleed ? 0 : tile * 0.225, style: .continuous)
                    .fill(LinearGradient(colors: [Color(red: 0.494, green: 0.659, blue: 1.0),
                                                  Color(red: 0.227, green: 0.388, blue: 0.816)],
                                         startPoint: .top, endPoint: .bottom))
                    .frame(width: tile, height: tile)
                    .shadow(color: .black.opacity(fullBleed ? 0 : 0.3), radius: side * 0.02, y: side * 0.012)
                MascotHead()
                    .frame(width: tile * 0.86, height: tile * 0.86)
                    .offset(y: tile * 0.03)
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
    }
}

/// The head with the hard hat, winking: the part of Meu querido that fits an icon.
struct MascotHead: View {
    var body: some View {
        Canvas { context, size in
            let s = min(size.width, size.height) / 150
            context.scaleBy(x: s, y: s)
            context.translateBy(x: -45, y: -10)
            let ink = MascotDrawing.ink
            func fs(_ path: Path, _ fill: Color, _ width: CGFloat = 4) {
                context.fill(path, with: .color(fill))
                context.stroke(path, with: .color(ink), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
            }
            func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> Path {
                Path(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: r, style: .continuous)
            }
            context.fill(Path(ellipseIn: CGRect(x: 66, y: 146, width: 108, height: 10)), with: .color(.black.opacity(0.18)))
            fs(rect(56, 58, 128, 76, 30), MascotDrawing.body)
            for cx in [56.0, 184.0] { fs(Path(ellipseIn: CGRect(x: cx - 8, y: 88, width: 16, height: 16)), MascotDrawing.blue) }
            context.fill(rect(70, 72, 100, 50, 21), with: .color(MascotDrawing.screen))
            context.fill(Path(ellipseIn: CGRect(x: 93, y: 84, width: 14, height: 18)), with: .color(MascotDrawing.glow))
            context.fill(Path(ellipseIn: CGRect(x: 100.1, y: 87.1, width: 4.8, height: 4.8)), with: .color(.white))
            var wink = Path()
            wink.move(to: CGPoint(x: 133, y: 95))
            wink.addQuadCurve(to: CGPoint(x: 147, y: 95), control: CGPoint(x: 140, y: 86))
            context.stroke(wink, with: .color(MascotDrawing.glow), style: StrokeStyle(lineWidth: 5, lineCap: .round))
            var mouth = Path()
            mouth.move(to: CGPoint(x: 107, y: 105))
            mouth.addQuadCurve(to: CGPoint(x: 133, y: 105), control: CGPoint(x: 120, y: 115))
            context.stroke(mouth, with: .color(MascotDrawing.glow), style: StrokeStyle(lineWidth: 4, lineCap: .round))
            var dome = Path()
            dome.move(to: CGPoint(x: 66, y: 64))
            dome.addCurve(to: CGPoint(x: 174, y: 64), control1: CGPoint(x: 66, y: 22), control2: CGPoint(x: 174, y: 22))
            dome.closeSubpath()
            fs(dome, MascotDrawing.hat)
            fs(rect(111, 27, 18, 36, 7), MascotDrawing.hatLight, 3.5)
            fs(rect(48, 58, 144, 13, 6.5), MascotDrawing.hat)
        }
        .aspectRatio(1, contentMode: .fit)
    }
}
