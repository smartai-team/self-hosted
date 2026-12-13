import SwiftUI

/// Native Canvas versions of the web profile picker (`ProfileAgentGlyphs.tsx`).
/// Body color and background are independent for saved character variant ids.
struct SATProfileAgentGlyph: View {
    var character: SATProfileIcon.AgentCharacter
    var fillHex: String
    var background: Color = Color(hex: "#edf1f7")

    var body: some View {
        Canvas { context, size in
            switch character {
            case .cloud:
                CloudMark.draw(context: context, size: size, fillHex: fillHex, background: background)
            case .bean:
                BeanMark.draw(context: context, size: size, fillHex: fillHex, background: background)
            case .screen:
                ScreenMark.draw(context: context, size: size, fillHex: fillHex, background: background)
            case .bunny, .cat, .bear, .axolotl, .sprout:
                CompanionMark.draw(character: character, context: context, size: size, fillHex: fillHex, background: background)
            }
        }
        .accessibilityHidden(true)
    }
}

private enum CloudMark {
    static let viewBox = CGRect(x: 0, y: 0, width: 500, height: 500)
    static let body = "M105 333 C69 327 48 297 56 262 C61 238 79 220 103 212 C94 167 122 127 166 118 C184 82 229 67 265 88 C303 67 349 88 359 126 C405 126 434 160 428 201 C458 214 469 247 457 276 C445 303 420 319 394 320 C384 356 350 378 316 373 C291 394 250 397 222 379 C190 394 152 382 136 357 C124 355 113 347 105 333 Z"

    static func draw(context: GraphicsContext, size: CGSize, fillHex: String, background: Color) {
        let frame = CGRect(origin: .zero, size: size)
        context.fill(Path(frame), with: .color(background))
        let cloud = SATSVGPath.path(body, viewBox: viewBox, in: frame)

        context.fill(SATSVGPath.rect(x: 244, y: 58, width: 12, height: 46, radius: 6, viewBox: viewBox, in: frame), with: .color(Color(hex: "#26375D")))
        context.fill(
            SATSVGPath.circle(cx: 250, cy: 52, r: 19, viewBox: viewBox, in: frame),
            with: radial(
                stops: [(0, "#E8FFFF"), (0.43, "#57DDEB"), (1, "#526CFF")],
                center: CGPoint(x: 0.35, y: 0.25),
                radius: 0.8,
                in: SATSVGPath.circle(cx: 250, cy: 52, r: 19, viewBox: viewBox, in: frame).boundingRect
            )
        )
        context.fill(SATSVGPath.circle(cx: 243, cy: 45, r: 5, viewBox: viewBox, in: frame), with: .color(.white.opacity(0.7)))

        let foot = radial(
            stops: [(0, "#354B74"), (1, "#1D2D4A")],
            center: CGPoint(x: 0.5, y: 0),
            radius: 1,
            in: SATSVGPath.ellipse(cx: 180, cy: 367, rx: 39, ry: 28, viewBox: viewBox, in: frame).boundingRect
        )
        context.fill(SATSVGPath.ellipse(cx: 180, cy: 367, rx: 39, ry: 28, viewBox: viewBox, in: frame), with: foot)
        context.fill(SATSVGPath.ellipse(cx: 320, cy: 367, rx: 39, ry: 28, viewBox: viewBox, in: frame), with: foot)
        context.fill(SATSVGPath.ellipse(cx: 178, cy: 358, rx: 22, ry: 7, viewBox: viewBox, in: frame), with: .color(.white.opacity(0.12)))
        context.fill(SATSVGPath.ellipse(cx: 318, cy: 358, rx: 22, ry: 7, viewBox: viewBox, in: frame), with: .color(.white.opacity(0.12)))

        context.fill(
            cloud,
            with: radial(
                stops: [(0, tone(fillHex, 0.2)), (0.36, fillHex), (0.68, fillHex), (1, tone(fillHex, -0.15))],
                center: CGPoint(x: 0.72, y: 0.18),
                radius: 0.95,
                in: cloud.boundingRect
            )
        )

        context.drawLayer { layer in
            layer.clip(to: cloud)
            layer.fill(
                SATSVGPath.path("M70 286 C88 329 119 356 158 369 C194 381 225 387 266 387 C221 372 190 347 173 315 C136 304 104 295 70 286 Z", viewBox: viewBox, in: frame),
                with: .linearGradient(
                    Gradient(stops: [
                        .init(color: Color(hex: "#657796").opacity(0.34), location: 0),
                        .init(color: Color(hex: "#8998B3").opacity(0.13), location: 0.48),
                        .init(color: .white.opacity(0), location: 1),
                    ]),
                    startPoint: CGPoint(x: frame.minX, y: frame.maxY),
                    endPoint: CGPoint(x: frame.maxX, y: frame.minY)
                )
            )
            layer.fill(
                SATSVGPath.ellipse(cx: 322, cy: 122, rx: 99, ry: 54, viewBox: viewBox, in: frame),
                with: .color(.white.opacity(0.42))
            )
        }

        context.fill(SATSVGPath.path("M181 112 C208 87 246 77 279 91 C247 94 221 106 203 126 C192 124 184 120 181 112 Z", viewBox: viewBox, in: frame), with: .color(.white.opacity(0.68)))
        context.fill(SATSVGPath.path("M306 99 C338 96 366 109 383 131 C354 119 330 120 310 132 C301 120 300 108 306 99 Z", viewBox: viewBox, in: frame), with: .color(.white.opacity(0.8)))
        for x in [CGFloat(194), 306] {
            let eye = SATSVGPath.ellipse(cx: x, cy: 230, rx: 19, ry: 27, viewBox: viewBox, in: frame)
            let whiteCloud = fillHex.lowercased() == "#f4f5f7"
            let eyeFill: GraphicsContext.Shading = whiteCloud ? .color(Color(hex: "#11203d")) : radial(
                stops: [(0, "#bdfbff"), (0.55, "#78dcf4"), (1, "#489bdc")],
                center: CGPoint(x: 0.32, y: 0.22), radius: 0.85, in: eye.boundingRect
            )
            context.fill(eye, with: eyeFill)
            context.stroke(eye, with: .color(Color(hex: "#203956")), lineWidth: size.width * 4 / viewBox.width)
            if !whiteCloud {
                context.fill(SATSVGPath.ellipse(cx: x, cy: 230, rx: 10, ry: 18, viewBox: viewBox, in: frame), with: .color(Color(hex: "#11203d")))
            }
            context.fill(SATSVGPath.circle(cx: x - 5, cy: 221, r: 6, viewBox: viewBox, in: frame), with: .color(.white))
        }
        context.fill(SATSVGPath.ellipse(cx: 156, cy: 270, rx: 23, ry: 10, viewBox: viewBox, in: frame), with: .color(Color(hex: "#F3AABD").opacity(0.23)))
        context.fill(SATSVGPath.ellipse(cx: 344, cy: 270, rx: 23, ry: 10, viewBox: viewBox, in: frame), with: .color(Color(hex: "#F3AABD").opacity(0.23)))
        let darkMouth = ["#ef5363", "#65a8f3"].contains(fillHex.lowercased())
        let mouth = !darkMouth && SATProfileIcon.foregroundHex(for: fillHex) == "#f8fafc" ? "#fffdf6" : "#21365f"
        context.fill(SATSVGPath.path("M232 263 C242 259 258 259 268 263 C266 277 259 284 250 284 C241 284 234 277 232 263 Z", viewBox: viewBox, in: frame), with: .color(Color(hex: mouth)))
        context.fill(SATSVGPath.path("M240 274 C246 278 254 278 260 274 C258 280 255 282 250 282 C245 282 242 280 240 274 Z", viewBox: viewBox, in: frame), with: .color(Color(hex: "#58CBE8")))
    }
}

private enum BeanMark {
    static let viewBox = CGRect(x: 10, y: 0, width: 480, height: 480)
    static let body = "M250 377 C177 377 134 333 134 254 C134 176 179 109 250 109 C321 109 366 176 366 254 C366 333 323 377 250 377 Z"

    static func draw(context: GraphicsContext, size: CGSize, fillHex: String, background: Color) {
        let frame = CGRect(origin: .zero, size: size)
        context.fill(Path(frame), with: .color(background))
        let bodyPath = SATSVGPath.path(body, viewBox: viewBox, in: frame)
        let bodyFill = radial(
            stops: [(0, tone(fillHex, 0.2)), (0.5, fillHex), (0.8, fillHex), (1, tone(fillHex, -0.15))],
            center: CGPoint(x: 0.35, y: 0.18),
            radius: 0.88,
            in: bodyPath.boundingRect
        )
        context.fill(SATSVGPath.rect(x: 244, y: 58, width: 12, height: 38, radius: 6, viewBox: viewBox, in: frame), with: .color(Color(hex: "#26375d")))
        context.fill(
            SATSVGPath.circle(cx: 250, cy: 51, r: 18, viewBox: viewBox, in: frame),
            with: radial(stops: [(0, "#dffcff"), (0.45, "#79b7ff"), (1, "#5277e8")], center: CGPoint(x: 0.35, y: 0.25), radius: 0.8, in: SATSVGPath.circle(cx: 250, cy: 51, r: 18, viewBox: viewBox, in: frame).boundingRect)
        )
        context.fill(SATSVGPath.circle(cx: 243, cy: 44, r: 5, viewBox: viewBox, in: frame), with: .color(.white.opacity(0.72)))
        context.fill(SATSVGPath.ellipse(cx: 183, cy: 374, rx: 34, ry: 24, viewBox: viewBox, in: frame), with: .color(Color(hex: "#274269")))
        context.fill(SATSVGPath.ellipse(cx: 317, cy: 374, rx: 34, ry: 24, viewBox: viewBox, in: frame), with: .color(Color(hex: "#274269")))
        context.fill(bodyPath, with: bodyFill)
        let highlight = SATSVGPath.ellipse(cx: 292, cy: 164, rx: 94, ry: 66, viewBox: viewBox, in: frame)
        context.fill(highlight, with: .radialGradient(
            Gradient(stops: [.init(color: .white.opacity(0.76), location: 0), .init(color: .white.opacity(0.16), location: 0.55), .init(color: .clear, location: 1)]),
            center: CGPoint(x: highlight.boundingRect.minX + highlight.boundingRect.width * 0.7, y: highlight.boundingRect.minY + highlight.boundingRect.height * 0.16),
            startRadius: 0, endRadius: highlight.boundingRect.width * 0.72
        ))
        context.fill(SATSVGPath.ellipse(cx: 121, cy: 292, rx: 31, ry: 23, viewBox: viewBox, in: frame), with: bodyFill)
        context.fill(SATSVGPath.ellipse(cx: 379, cy: 219, rx: 31, ry: 23, viewBox: viewBox, in: frame), with: bodyFill)
        context.fill(SATSVGPath.rect(x: 164, y: 165, width: 172, height: 132, radius: 52, viewBox: viewBox, in: frame), with: .color(Color(hex: "#17263d")))
        for x in [CGFloat(214), 286] {
            let eye = SATSVGPath.ellipse(cx: x, cy: 225, rx: 13, ry: 21, viewBox: viewBox, in: frame)
            context.fill(eye, with: radial(stops: [(0, "#bdfbff"), (0.55, "#78dcf4"), (1, "#489bdc")], center: CGPoint(x: 0.32, y: 0.22), radius: 0.85, in: eye.boundingRect))
            context.fill(SATSVGPath.circle(cx: x - 4, cy: 217, r: 3.5, viewBox: viewBox, in: frame), with: .color(.white.opacity(0.85)))
        }
        context.fill(SATSVGPath.path("M232 263 C242 259 258 259 268 263 C266 277 259 284 250 284 C241 284 234 277 232 263 Z", viewBox: viewBox, in: frame), with: .color(Color(hex: "#21365f")))
        context.fill(SATSVGPath.path("M240 274 C246 278 254 278 260 274 C258 280 255 282 250 282 C245 282 242 280 240 274 Z", viewBox: viewBox, in: frame), with: .color(Color(hex: "#58cbe8")))
        context.fill(SATSVGPath.path("M224 316 C224 305 232 298 243 298 H257 C268 298 276 305 276 316 V340 C276 351 268 358 257 358 H243 C232 358 224 351 224 340 Z", viewBox: viewBox, in: frame), with: .color(.white.opacity(0.92)))
        for center in [CGPoint(x: 250, y: 316), CGPoint(x: 235, y: 326), CGPoint(x: 265, y: 326)] {
            context.fill(SATSVGPath.circle(cx: center.x, cy: center.y, r: center.x == 250 ? 7 : 6, viewBox: viewBox, in: frame), with: .color(Color(hex: "#5d8ee5")))
        }
        context.fill(SATSVGPath.path("M230 344 C234 335 242 332 250 332 C258 332 266 335 270 344", viewBox: viewBox, in: frame), with: .color(Color(hex: "#5d8ee5")))
    }
}

private enum ScreenMark {
    static let viewBox = CGRect(x: 40, y: 10, width: 420, height: 420)

    static func draw(context: GraphicsContext, size: CGSize, fillHex: String, background: Color) {
        let frame = CGRect(origin: .zero, size: size)
        context.fill(Path(frame), with: .color(background))
        let body = SATSVGPath.circle(cx: 250, cy: 252, r: 120, viewBox: viewBox, in: frame)
        let bodyFill = radial(
            stops: [(0, tone(fillHex, 0.2)), (0.5, fillHex), (0.8, fillHex), (1, tone(fillHex, -0.15))],
            center: CGPoint(x: 0.34, y: 0.18),
            radius: 0.88,
            in: body.boundingRect
        )
        context.fill(SATSVGPath.rect(x: 244, y: 84, width: 12, height: 30, radius: 6, viewBox: viewBox, in: frame), with: .color(Color(hex: "#3b5b6d")))
        context.fill(
            SATSVGPath.circle(cx: 250, cy: 77, r: 16, viewBox: viewBox, in: frame),
            with: radial(stops: [(0, "#e6fffd"), (0.46, "#6eefe8"), (1, "#53d9e7")], center: CGPoint(x: 0.35, y: 0.25), radius: 0.75, in: SATSVGPath.circle(cx: 250, cy: 77, r: 16, viewBox: viewBox, in: frame).boundingRect)
        )
        context.fill(SATSVGPath.circle(cx: 244, cy: 71, r: 4.5, viewBox: viewBox, in: frame), with: .color(.white.opacity(0.76)))
        context.fill(SATSVGPath.ellipse(cx: 127, cy: 251, rx: 22, ry: 34, viewBox: viewBox, in: frame), with: bodyFill)
        context.fill(SATSVGPath.ellipse(cx: 373, cy: 251, rx: 22, ry: 34, viewBox: viewBox, in: frame), with: bodyFill)
        context.fill(body, with: bodyFill)
        let highlight = SATSVGPath.ellipse(cx: 292, cy: 180, rx: 92, ry: 66, viewBox: viewBox, in: frame)
        context.fill(highlight, with: .radialGradient(
            Gradient(stops: [.init(color: .white.opacity(0.8), location: 0), .init(color: .white.opacity(0.2), location: 0.52), .init(color: .clear, location: 1)]),
            center: CGPoint(x: highlight.boundingRect.minX + highlight.boundingRect.width * 0.68, y: highlight.boundingRect.minY + highlight.boundingRect.height * 0.16),
            startRadius: 0, endRadius: highlight.boundingRect.width * 0.7
        ))
        context.fill(SATSVGPath.rect(x: 164, y: 187, width: 172, height: 116, radius: 46, viewBox: viewBox, in: frame), with: .color(Color(hex: "#101f38")))
        context.fill(SATSVGPath.ellipse(cx: 214, cy: 244, rx: 12, ry: 20, viewBox: viewBox, in: frame), with: .color(Color(hex: "#aaf4ed")))
        context.fill(SATSVGPath.ellipse(cx: 286, cy: 244, rx: 12, ry: 20, viewBox: viewBox, in: frame), with: .color(Color(hex: "#aaf4ed")))
        context.stroke(
            SATSVGPath.path("M233 274 C241 284 259 284 267 274", viewBox: viewBox, in: frame),
            with: .color(Color(hex: "#79efe4")),
            lineWidth: max(1.5, size.width * 0.018)
        )
        context.fill(SATSVGPath.circle(cx: 230, cy: 331, r: 4.5, viewBox: viewBox, in: frame), with: .color(Color(hex: "#8cf5ec")))
        context.fill(SATSVGPath.circle(cx: 250, cy: 331, r: 4.5, viewBox: viewBox, in: frame), with: .color(Color(hex: "#8cf5ec")))
        context.fill(SATSVGPath.circle(cx: 270, cy: 331, r: 4.5, viewBox: viewBox, in: frame), with: .color(Color(hex: "#8cf5ec")))
        context.fill(SATSVGPath.ellipse(cx: 372, cy: 251, rx: 16, ry: 25, viewBox: viewBox, in: frame), with: .color(Color(hex: "#d9e1ec")))
        context.fill(SATSVGPath.ellipse(cx: 372, cy: 251, rx: 12, ry: 20, viewBox: viewBox, in: frame), with: .color(Color(hex: "#b8c5d8").opacity(0.5)))
        context.fill(SATSVGPath.ellipse(cx: 372, cy: 251, rx: 10, ry: 17, viewBox: viewBox, in: frame), with: .color(Color(hex: "#62e5e7").opacity(0.78)))
    }
}

/// The five companions share the visor and illuminated hardware from the web picker.
private enum CompanionMark {
    static func draw(
        character: SATProfileIcon.AgentCharacter,
        context source: GraphicsContext,
        size: CGSize,
        fillHex: String,
        background: Color
    ) {
        var context = source
        context.scaleBy(x: size.width / 200, y: size.height / 200)
        let frame = CGRect(x: 0, y: 0, width: 200, height: 200)
        let metal = "#273c59"
        let light = "#aaf4ed"

        func path(_ data: String) -> Path { SATSVGPath.path(data, viewBox: frame, in: frame) }
        func ellipse(_ x: CGFloat, _ y: CGFloat, _ rx: CGFloat, _ ry: CGFloat) -> Path {
            SATSVGPath.ellipse(cx: x, cy: y, rx: rx, ry: ry, viewBox: frame, in: frame)
        }
        func circle(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat) -> Path { ellipse(x, y, radius, radius) }
        func rect(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ radius: CGFloat) -> Path {
            SATSVGPath.rect(x: x, y: y, width: width, height: height, radius: radius, viewBox: frame, in: frame)
        }
        func solid(_ shape: Path, _ hex: String, opacity: Double = 1) {
            context.fill(shape, with: .color(Color(hex: hex).opacity(opacity)))
        }
        func stroke(_ shape: Path, _ hex: String, width: CGFloat = 1.5, opacity: Double = 1) {
            context.stroke(shape, with: .color(Color(hex: hex).opacity(opacity)), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
        }
        func shell(_ shape: Path, outlined: Bool = true) {
            context.fill(shape, with: radial(
                stops: [(0, tone(fillHex, 0.25)), (0.65, fillHex), (1, tone(fillHex, -0.18))],
                center: CGPoint(x: 0.32, y: 0.2), radius: 0.85, in: shape.boundingRect
            ))
            if outlined { stroke(shape, metal, opacity: 0.18) }
        }
        func rotated(_ shape: Path, degrees: CGFloat, x: CGFloat, y: CGFloat) -> Path {
            shape.applying(CGAffineTransform(translationX: x, y: y)
                .rotated(by: degrees * .pi / 180).translatedBy(x: -x, y: -y))
        }

        context.fill(Path(frame), with: .color(background))
        solid(ellipse(100, 175, 49, 7), metal, opacity: 0.12)

        switch character {
        case .bunny:
            shell(path("M65 83 L55 36 Q52 17 64 17 Q74 17 77 33 L87 78Z"))
            shell(path("M112 78 L121 33 Q124 16 136 20 Q147 23 142 40 L135 83Z"))
            solid(path("M65 63 L61 36 Q60 29 64 29 Q68 29 69 36 L75 62Z"), metal)
            solid(path("M123 63 L128 37 Q130 30 134 32 Q137 34 135 40 L130 65Z"), metal)
            stroke(path("M64 36 L68 52 M132 38 L129 54"), light, width: 3)
            solid(circle(70, 65, 3), light)
            solid(circle(126, 67, 3), light)
        case .cat:
            shell(path("M48 91 L46 43 Q46 33 54 37 L87 65Z"))
            shell(path("M113 65 L146 37 Q154 33 154 43 L152 91Z"))
            solid(path("M57 65 L56 48 L75 64Z M125 64 L144 48 L143 65Z"), metal)
            stroke(path("M61 58 L68 63 M132 63 L139 58"), light, width: 3)
            stroke(path("M147 149 Q178 151 169 120"), metal, width: 8)
            solid(circle(168, 117, 6), light)
            stroke(circle(168, 117, 6), metal)
        case .bear:
            for x in [CGFloat(55), 145] {
                shell(circle(x, 68, 19))
                solid(circle(x, 68, 12), metal)
                stroke(circle(x, 68, 7), light, width: 2)
            }
            stroke(path("M84 67 L84 48 L100 39 L116 48 L116 67"), metal, width: 3)
            stroke(path("M84 48 L116 48 M100 39 L100 60"), "#65a8f3", width: 2)
            solid(circle(84, 48, 4), light)
            solid(circle(116, 48, 4), light)
            solid(circle(100, 39, 5), light)
        case .axolotl:
            stroke(path("M51 92 L29 73 L29 60 M49 105 L21 105 L15 96 M51 120 L29 136 L18 138 M149 92 L171 73 L171 60 M151 105 L179 105 L185 96 M149 120 L171 136 L182 138"), fillHex, width: 9)
            stroke(path("M51 92 L29 73 M49 105 L21 105 M51 120 L29 136 M149 92 L171 73 M151 105 L179 105 M149 120 L171 136"), metal, width: 3)
            let tips: [CGPoint] = [CGPoint(x: 29, y: 60), CGPoint(x: 15, y: 96), CGPoint(x: 18, y: 138), CGPoint(x: 171, y: 60), CGPoint(x: 185, y: 96), CGPoint(x: 182, y: 138)]
            for point in tips {
                solid(circle(point.x, point.y, 6), metal)
                solid(circle(point.x, point.y, 3.5), light)
            }
            stroke(path("M100 68 L100 51"), metal, width: 4)
            solid(circle(100, 46, 7), light)
            stroke(circle(100, 46, 7), metal, width: 2)
        case .sprout:
            stroke(path("M100 74 L100 47"), metal, width: 6)
            shell(path("M99 52 Q66 54 60 24 Q91 19 99 52Z M102 46 Q107 17 143 23 Q137 49 102 46Z"))
            solid(path("M90 46 Q72 44 68 30 Q85 29 90 46Z M110 41 Q116 27 135 28 Q129 41 110 41Z"), metal)
            stroke(path("M73 34 L87 45 M117 38 L130 31"), light, width: 2)
            solid(circle(73, 34, 2.5), light)
            solid(circle(130, 31, 2.5), light)
            solid(circle(100, 57, 4), light)
        case .bean, .cloud, .screen:
            return
        }

        solid(ellipse(76, 167, 17, 10), metal)
        solid(ellipse(124, 167, 17, 10), metal)
        shell(path(character == .bear
            ? "M100 63 C141 63 158 83 158 112 L156 138 Q151 165 100 165 Q49 165 44 138 L42 112 C42 83 59 63 100 63Z"
            : "M100 63 C136 63 154 86 154 116 C154 149 133 165 100 165 C67 165 46 149 46 116 C46 86 64 63 100 63Z"))
        stroke(path("M59 129 Q67 151 89 157"), metal, width: 5, opacity: 0.15)
        stroke(path("M67 83 Q79 70 100 71"), "#ffffff", width: 5, opacity: 0.45)
        shell(rotated(ellipse(44, 136, 10, 15), degrees: -28, x: 44, y: 136), outlined: false)
        shell(rotated(ellipse(158, 117, 10, 16), degrees: 30, x: 158, y: 117), outlined: false)
        stroke(path("M42 128 L48 132 M154 123 L160 119"), metal, width: 2, opacity: 0.5)

        let visor = rect(61, 88, 78, 51, character == .bear ? 18 : 22)
        context.fill(visor, with: radial(stops: [(0, "#304a69"), (1, "#0b192b")], center: CGPoint(x: 0.4, y: 0.15), radius: 0.9, in: visor.boundingRect))
        solid(ellipse(89, 96, 20, 5), "#ffffff", opacity: 0.07)
        for x in [CGFloat(84), 116] {
            solid(ellipse(x, 109, 5, 8), light)
            solid(circle(x - 2, 106, 1.5), "#ffffff")
        }
        stroke(path("M94 123 Q100 130 106 123"), light, width: 2.5)
        solid(ellipse(73, 121, 4, 2), "#fa98ba", opacity: 0.7)
        solid(ellipse(127, 121, 4, 2), "#fa98ba", opacity: 0.7)
        if character == .cat {
            stroke(path("M68 111 L74 113 M126 113 L132 111"), light, opacity: 0.5)
        }
        solid(rect(90, 145, 20, 13, 4), metal)
        stroke(path("M96 149 L104 149 L104 154 L96 154Z"), light, width: 1.2)
        stroke(path("M86 148 L88 148 M86 155 L88 155 M112 148 L114 148 M112 155 L114 155"), metal)
        solid(circle(78, 150, 2), light)
        solid(circle(122, 150, 2), light)
    }
}

private func tone(_ hex: String, _ amount: Double) -> String {
    SATProfileIcon.mix(hex, toward: amount > 0 ? "#ffffff" : "#000000", amount: abs(amount))
}

private func radial(stops: [(CGFloat, String)], center: CGPoint, radius: CGFloat, in box: CGRect) -> GraphicsContext.Shading {
    .radialGradient(
        Gradient(stops: stops.map { .init(color: Color(hex: $0.1), location: $0.0) }),
        center: CGPoint(x: box.minX + box.width * center.x, y: box.minY + box.height * center.y),
        startRadius: 0,
        endRadius: max(box.width, box.height) * radius
    )
}

enum SATSVGPath {
    static func path(_ data: String, viewBox: CGRect, in frame: CGRect) -> Path {
        var path = Path()
        let tokens = tokenize(data)
        var index = 0
        var command: Character = "M"
        func number() -> CGFloat {
            guard index < tokens.count else { return 0 }
            let value = CGFloat(Double(tokens[index]) ?? 0)
            index += 1
            return value
        }
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            let sx = frame.width / viewBox.width
            let sy = frame.height / viewBox.height
            return CGPoint(
                x: frame.minX + (x - viewBox.minX) * sx,
                y: frame.minY + (y - viewBox.minY) * sy
            )
        }
        while index < tokens.count {
            if tokens[index].count == 1, let letter = tokens[index].first, letter.isLetter {
                command = letter
                index += 1
                if command == "Z" || command == "z" {
                    path.closeSubpath()
                }
                continue
            }
            switch command {
            case "M":
                path.move(to: point(number(), number()))
                command = "L"
            case "L":
                path.addLine(to: point(number(), number()))
            case "H":
                let x = point(number(), 0).x
                path.addLine(to: CGPoint(x: x, y: path.currentPoint?.y ?? frame.minY))
            case "V":
                let y = point(0, number()).y
                path.addLine(to: CGPoint(x: path.currentPoint?.x ?? frame.minX, y: y))
            case "C":
                let c1 = point(number(), number())
                let c2 = point(number(), number())
                let end = point(number(), number())
                path.addCurve(to: end, control1: c1, control2: c2)
            case "Q":
                let control = point(number(), number())
                let end = point(number(), number())
                path.addQuadCurve(to: end, control: control)
            default:
                index += 1
            }
        }
        return path
    }

    static func circle(cx: CGFloat, cy: CGFloat, r: CGFloat, viewBox: CGRect, in frame: CGRect) -> Path {
        ellipse(cx: cx, cy: cy, rx: r, ry: r, viewBox: viewBox, in: frame)
    }

    static func ellipse(cx: CGFloat, cy: CGFloat, rx: CGFloat, ry: CGFloat, viewBox: CGRect, in frame: CGRect) -> Path {
        let origin = path("M \(cx - rx) \(cy)", viewBox: viewBox, in: frame).currentPoint ?? .zero
        let scaleX = frame.width / viewBox.width
        let scaleY = frame.height / viewBox.height
        return Path(ellipseIn: CGRect(x: origin.x, y: origin.y - ry * scaleY, width: rx * 2 * scaleX, height: ry * 2 * scaleY))
    }

    static func rect(x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat, radius: CGFloat, viewBox: CGRect, in frame: CGRect) -> Path {
        let origin = path("M \(x) \(y)", viewBox: viewBox, in: frame).currentPoint ?? .zero
        let scaleX = frame.width / viewBox.width
        let scaleY = frame.height / viewBox.height
        return Path(
            roundedRect: CGRect(x: origin.x, y: origin.y, width: width * scaleX, height: height * scaleY),
            cornerRadius: radius * min(scaleX, scaleY)
        )
    }

    private static func tokenize(_ data: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        func flush() {
            if !current.isEmpty {
                tokens.append(current)
                current = ""
            }
        }
        for character in data {
            if character.isLetter {
                flush()
                tokens.append(String(character))
            } else if character == "," || character.isWhitespace {
                flush()
            } else {
                current.append(character)
            }
        }
        flush()
        return tokens
    }
}
