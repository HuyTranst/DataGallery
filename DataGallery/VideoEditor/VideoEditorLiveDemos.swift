import SwiftUI

// MARK: - 1. Demo Video Động cho 26 Chuyển cảnh (Transitions)

struct AnimatedTransitionDemoView: View {
    let type: TransitionType

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20.0)) { timeline in
            let sec = timeline.date.timeIntervalSinceReferenceDate
            // Chu kỳ 2.2s: 0..0.35 giữ Cảnh A, 0.35..1.55 chuyển cảnh A->B, 1.55..2.2 giữ Cảnh B
            let cycle = sec.truncatingRemainder(dividingBy: 2.2)
            let p: Double = {
                if cycle < 0.35 { return 0.0 }
                if cycle > 1.55 { return 1.0 }
                return (cycle - 0.35) / 1.2
            }()
            transitionStage(progress: p)
        }
        .clipped()
    }

    @ViewBuilder
    private func transitionStage(progress p: Double) -> some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height

            ZStack {
                switch type {
                case .fade, .crossfade, .dissolve:
                    sceneA
                    sceneB.opacity(p)

                case .blackFade:
                    Color.black
                    if p < 0.5 {
                        sceneA.opacity(1.0 - p * 2.0)
                    } else {
                        sceneB.opacity((p - 0.5) * 2.0)
                    }

                case .whiteFade:
                    Color.white
                    if p < 0.5 {
                        sceneA.opacity(1.0 - p * 2.0)
                    } else {
                        sceneB.opacity((p - 0.5) * 2.0)
                    }

                case .blur, .softBlur:
                    let b = sin(p * .pi) * (type == .blur ? 7.0 : 4.0)
                    sceneA.blur(radius: b)
                    sceneB.blur(radius: b).opacity(p)

                case .dreamy, .glow:
                    let glowAmt = sin(p * .pi)
                    sceneA.blur(radius: glowAmt * 4.5)
                    sceneB.blur(radius: glowAmt * 4.5).opacity(p)
                    Color.white.opacity(glowAmt * 0.48)

                case .lightLeak:
                    let leak = sin(p * .pi)
                    sceneA
                    sceneB.opacity(p)
                    LinearGradient(colors: [.clear, .orange.opacity(0.85), .pink.opacity(0.65), .clear], startPoint: .leading, endPoint: .trailing)
                        .offset(x: (p - 0.5) * w * 1.4)
                        .opacity(leak)

                case .bokeh:
                    let k = sin(p * .pi)
                    sceneA.blur(radius: k * 3.0)
                    sceneB.blur(radius: k * 3.0).opacity(p)
                    ZStack {
                        Circle().fill(Color.yellow.opacity(0.45)).frame(width: 24, height: 24).offset(x: -16, y: -10)
                        Circle().fill(Color.pink.opacity(0.45)).frame(width: 18, height: 18).offset(x: 18, y: 12)
                        Circle().fill(Color.white.opacity(0.5)).frame(width: 14, height: 14).offset(x: 4, y: -14)
                    }
                    .scaleEffect(0.7 + k * 0.6)
                    .opacity(k)

                case .zoomIn, .smoothZoom:
                    sceneA.scaleEffect(1.0 + p * 0.65).opacity(1.0 - p)
                    sceneB.scaleEffect(0.65 + p * 0.35).opacity(p)

                case .zoomOut:
                    sceneA.scaleEffect(1.0 - p * 0.35).opacity(1.0 - p)
                    sceneB.scaleEffect(1.5 - p * 0.5).opacity(p)

                case .slideLeft, .push:
                    sceneA.offset(x: -p * w)
                    sceneB.offset(x: (1.0 - p) * w)

                case .slideRight, .pull:
                    sceneA.offset(x: p * w)
                    sceneB.offset(x: -(1.0 - p) * w)

                case .slideUp:
                    sceneA.offset(y: -p * h)
                    sceneB.offset(y: (1.0 - p) * h)

                case .slideDown:
                    sceneA.offset(y: p * h)
                    sceneB.offset(y: -(1.0 - p) * h)

                case .wipe:
                    sceneA
                    sceneB.mask(
                        Rectangle()
                            .frame(width: max(0.1, w * p), height: h)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    )

                case .spin:
                    if p < 0.5 {
                        sceneA.rotationEffect(.degrees(p * 180)).scaleEffect(1.0 + p * 0.3)
                    } else {
                        sceneB.rotationEffect(.degrees((p - 1.0) * 180)).scaleEffect(1.0 + (1.0 - p) * 0.3)
                    }

                case .flash:
                    if p < 0.5 { sceneA } else { sceneB }
                    Color.white.opacity(pow(sin(p * .pi), 2) * 0.95)

                case .motionBlur, .radialBlur:
                    let m = sin(p * .pi)
                    sceneA.scaleEffect(x: 1.0 + m * 0.35, y: 1.0).blur(radius: m * 5.0).opacity(1.0 - p)
                    sceneB.scaleEffect(x: 1.0 + m * 0.35, y: 1.0).blur(radius: m * 5.0).opacity(p)

                case .distortion:
                    let d = sin(p * .pi)
                    sceneA.scaleEffect(x: 1.0 + d * 0.25, y: 1.0 - d * 0.2).rotationEffect(.degrees(d * 10)).opacity(1.0 - p)
                    sceneB.scaleEffect(x: 1.0 - d * 0.2, y: 1.0 + d * 0.25).rotationEffect(.degrees(-d * 10)).opacity(p)

                case .filmBurn:
                    let f = sin(p * .pi)
                    sceneA
                    sceneB.opacity(p)
                    RadialGradient(colors: [.yellow, .orange, .red.opacity(0.6), .clear], center: .center, startRadius: 2, endRadius: w * 0.85)
                        .opacity(f * 0.9)
                }
            }
            .frame(width: w, height: h)
        }
    }

    // Cảnh A (Hoàng hôn cam tím có mặt trời & núi)
    private var sceneA: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.95, green: 0.42, blue: 0.30), Color(red: 0.38, green: 0.16, blue: 0.45)], startPoint: .top, endPoint: .bottom)
            Circle().fill(Color.yellow.opacity(0.85)).frame(width: 16, height: 16).offset(x: -16, y: -12)
            VStack {
                Spacer()
                HStack {
                    Text("A").font(.system(size: 10, weight: .bold)).foregroundColor(.white.opacity(0.85)).padding(4)
                    Spacer()
                }
            }
        }
    }

    // Cảnh B (Biển xanh ngọc & mây sáng)
    private var sceneB: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.12, green: 0.56, blue: 0.88), Color(red: 0.10, green: 0.78, blue: 0.68)], startPoint: .top, endPoint: .bottom)
            RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.35)).frame(width: 28, height: 10).offset(x: 14, y: -12)
            VStack {
                Spacer()
                HStack {
                    Spacer()
                    Text("B").font(.system(size: 10, weight: .bold)).foregroundColor(.white.opacity(0.85)).padding(4)
                }
            }
        }
    }
}

// MARK: - 2. Demo Động cho 23 Hiệu ứng phủ (Effects Library)

struct AnimatedEffectDemoView: View {
    let effect: VideoEffectType

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20.0)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            ZStack {
                // Nền cảnh đêm/hoàng hôn sinh động
                LinearGradient(
                    colors: [Color(red: 0.12, green: 0.20, blue: 0.36), Color(red: 0.25, green: 0.14, blue: 0.30)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                // Đồi núi mờ nhẹ làm nền giúp hiệu ứng nổi bật rõ
                VStack {
                    Spacer()
                    Ellipse()
                        .fill(Color.black.opacity(0.35))
                        .frame(height: 36)
                        .offset(y: 16)
                }

                // Lớp hiệu ứng chuyển động
                Canvas { ctx, size in
                    drawAnimatedEffect(ctx: ctx, size: size, t: t)
                }
            }
        }
        .clipped()
    }

    private func drawAnimatedEffect(ctx: GraphicsContext, size: CGSize, t: Double) {
        let w = size.width
        let h = size.height

        switch effect {
        case .snow:
            for i in 0..<24 {
                let seed = Double(i) * 1.37
                let x = ((sin(seed * 3.1) * 0.5 + 0.5) * w + sin(t * 1.8 + seed) * 8).truncatingRemainder(dividingBy: w)
                let y = ((seed * 19.0 + t * (26.0 + Double(i % 4) * 7.0)).truncatingRemainder(dividingBy: h + 12)) - 6
                let r = CGFloat(2.0 + Double(i % 3))
                ctx.fill(Path(ellipseIn: CGRect(x: x, y: y, width: r, height: r)), with: .color(.white.opacity(0.9)))
            }

        case .rain, .drizzle:
            let count = (effect == .rain) ? 28 : 16
            let speed = (effect == .rain) ? 140.0 : 85.0
            for i in 0..<count {
                let seed = Double(i) * 2.13
                let x = ((sin(seed * 4.2) * 0.5 + 0.5) * w)
                let y = ((seed * 23.0 + t * speed).truncatingRemainder(dividingBy: h + 20)) - 10
                var path = Path()
                path.move(to: CGPoint(x: x, y: y))
                path.addLine(to: CGPoint(x: x - 3, y: y + (effect == .rain ? 12 : 7)))
                ctx.stroke(path, with: .color(.cyan.opacity(0.75)), lineWidth: effect == .rain ? 1.3 : 0.9)
            }

        case .fog, .smoke:
            for i in 0..<4 {
                let shift = sin(t * 0.9 + Double(i) * 1.4) * 22
                let rect = CGRect(x: -20 + shift + Double(i) * 18, y: h * (effect == .fog ? 0.35 : 0.15) + Double(i) * 8, width: w * 0.75, height: h * 0.45)
                ctx.fill(Path(ellipseIn: rect), with: .color(.white.opacity(effect == .fog ? 0.22 : 0.18)))
            }

        case .sunbeams, .sunlight:
            let pulse = 0.75 + 0.25 * sin(t * 2.5)
            ctx.fill(Path(ellipseIn: CGRect(x: -18, y: -18, width: 58 * pulse, height: 58 * pulse)), with: .color(.yellow.opacity(0.55)))
            for i in 0..<5 {
                let angle = Double(i) * 0.26 + sin(t * 0.7) * 0.08
                var p = Path()
                p.move(to: .zero)
                p.addLine(to: CGPoint(x: CGFloat(Foundation.cos(angle)) * w * 1.4, y: CGFloat(Foundation.sin(angle)) * h * 1.4))
                ctx.stroke(p, with: .color(.yellow.opacity(0.28)), lineWidth: 9)
            }

        case .lightning:
            let flash = sin(t * 5.2) > 0.72
            if flash {
                ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.white.opacity(0.45)))
                var bolt = Path()
                bolt.move(to: CGPoint(x: w * 0.55, y: 0))
                bolt.addLine(to: CGPoint(x: w * 0.42, y: h * 0.42))
                bolt.addLine(to: CGPoint(x: w * 0.56, y: h * 0.46))
                bolt.addLine(to: CGPoint(x: w * 0.38, y: h * 0.95))
                ctx.stroke(bolt, with: .color(.white), lineWidth: 2.2)
            }

        case .fallingLeaves, .fallingPetals, .flyingPetals:
            let col: Color = (effect == .fallingLeaves) ? Color.orange : Color.pink
            for i in 0..<14 {
                let seed = Double(i) * 1.71
                let x: Double
                let y: Double
                if effect == .flyingPetals {
                    x = (seed * 27.0 + t * 38.0).truncatingRemainder(dividingBy: w + 16) - 8
                    y = (sin(seed * 2.5) * 0.5 + 0.5) * h + sin(t * 2.4 + seed) * 10
                } else {
                    x = (sin(seed * 3.7) * 0.5 + 0.5) * w + sin(t * 2.1 + seed) * 10
                    y = (seed * 21.0 + t * 28.0).truncatingRemainder(dividingBy: h + 16) - 8
                }
                let rect = CGRect(x: x, y: y, width: 8, height: 5)
                ctx.fill(Path(ellipseIn: rect), with: .color(col.opacity(0.88)))
            }

        case .bubbles:
            for i in 0..<12 {
                let seed = Double(i) * 1.93
                let x = (sin(seed * 4.1) * 0.5 + 0.5) * w + sin(t * 1.5 + seed) * 6
                let y = h - ((seed * 17.0 + t * 24.0).truncatingRemainder(dividingBy: h + 18))
                let r = CGFloat(5 + (i % 4) * 3)
                ctx.stroke(Path(ellipseIn: CGRect(x: x, y: y, width: r, height: r)), with: .color(.white.opacity(0.75)), lineWidth: 1.1)
            }

        case .lightDust, .fireflies, .sparkles:
            let col: Color = (effect == .fireflies) ? .yellow : .white
            for i in 0..<18 {
                let seed = Double(i) * 2.27
                let x = (sin(seed * 3.3 + t * 0.4) * 0.45 + 0.5) * w
                let y = (cos(seed * 2.7 + t * 0.5) * 0.45 + 0.5) * h
                let blink = 0.25 + 0.75 * abs(sin(t * 3.2 + seed))
                let r: CGFloat = (effect == .sparkles) ? 4.5 : 3.2
                ctx.fill(Path(ellipseIn: CGRect(x: x, y: y, width: r, height: r)), with: .color(col.opacity(blink)))
            }

        case .lensFlare, .lightLeak:
            let cx = w * (0.2 + 0.6 * (sin(t * 1.2) * 0.5 + 0.5))
            ctx.fill(Path(ellipseIn: CGRect(x: cx - 28, y: h * 0.15, width: 56, height: 56)), with: .color(.orange.opacity(0.55)))
            ctx.fill(Path(ellipseIn: CGRect(x: cx - 12, y: h * 0.35, width: 24, height: 24)), with: .color(.pink.opacity(0.45)))

        case .bokeh:
            for i in 0..<9 {
                let seed = Double(i) * 1.63
                let x = (sin(seed * 3.1) * 0.45 + 0.5) * w
                let y = (cos(seed * 2.4) * 0.45 + 0.5) * h + sin(t + seed) * 5
                let r = CGFloat(10 + (i % 3) * 6)
                let col: Color = (i % 2 == 0) ? .yellow : .pink
                ctx.fill(Path(ellipseIn: CGRect(x: x - r * 0.5, y: y - r * 0.5, width: r, height: r)), with: .color(col.opacity(0.32)))
            }

        case .filmGrain:
            for i in 0..<35 {
                let rx = abs(sin(t * 29.0 + Double(i) * 12.9898) * 43758.5453).truncatingRemainder(dividingBy: 1.0) * w
                let ry = abs(cos(t * 31.0 + Double(i) * 78.233) * 19341.123).truncatingRemainder(dividingBy: 1.0) * h
                ctx.fill(Path(CGRect(x: rx, y: ry, width: 1.8, height: 1.8)), with: .color(.white.opacity(0.45)))
            }

        case .vintage:
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color.brown.opacity(0.38)))
            let barY = (t * 22.0).truncatingRemainder(dividingBy: h)
            ctx.fill(Path(CGRect(x: 0, y: barY, width: w, height: 2)), with: .color(.white.opacity(0.22)))

        case .glow:
            let p = 0.2 + 0.25 * abs(sin(t * 2.0))
            ctx.fill(Path(ellipseIn: CGRect(x: w * 0.1, y: h * 0.1, width: w * 0.8, height: h * 0.8)), with: .color(.white.opacity(p)))

        case .blur:
            let p = 0.25 + 0.15 * abs(sin(t * 1.8))
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.white.opacity(p)))

        case .vignette:
            var path = Path(CGRect(origin: .zero, size: size))
            path.addEllipse(in: CGRect(x: 12, y: 10, width: w - 24, height: h - 20))
            ctx.fill(path, with: .color(.black.opacity(0.62)), style: FillStyle(eoFill: true))
        }
    }
}

// MARK: - 3. Khung Xem Trước Chữ Trực Tiếp (Live Text Preview Banner) gắn trên cùng TextEditorSheet

struct LiveTextPreviewBanner: View {
    let clip: TextTimelineClip

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20.0)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            let previewDur = max(2.0, clip.duration)
            let localT = t.truncatingRemainder(dividingBy: previewDur)
            let rendered = renderPreviewImage(at: localT)

            ZStack {
                // Nền tối có lưới caro nhẹ để thấy rõ cả chữ màu trắng lẫn chữ màu đen/viền/bóng
                LinearGradient(
                    colors: [Color(red: 0.11, green: 0.13, blue: 0.20), Color(red: 0.19, green: 0.14, blue: 0.24)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                if let uiImg = rendered {
                    Image(uiImage: uiImg)
                        .resizable()
                        .scaledToFit()
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 126)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(Color.white.opacity(0.18), lineWidth: 1)
            )
            .overlay(alignment: .topLeading) {
                Text("XEM TRƯỚC TRỰC TIẾP")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundColor(.white.opacity(0.7))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Color.black.opacity(0.5))
                    .clipShape(Capsule())
                    .padding(6)
            }
        }
    }

    private func renderPreviewImage(at localT: Double) -> UIImage? {
        var previewClip = clip
        previewClip.startTime = 0
        previewClip.posX = 0.5
        previewClip.posY = 0.5
        let size = CGSize(width: 640, height: 220)
        guard let ci = VideoEffectRenderer.shared.renderTextOverlay(previewClip, at: localT, canvasSize: size) else {
            return nil
        }
        return VideoEffectRenderer.shared.renderToUIImage(ci, size: size)
    }
}
