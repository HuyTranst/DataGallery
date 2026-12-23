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

                case .seamlessFlow:
                    let bell = sin(p * .pi)
                    sceneA
                        .scaleEffect(1.0 + p * 0.16)
                        .blur(radius: bell * 3.5)
                        .opacity(1.0 - p)
                    sceneB
                        .scaleEffect(1.16 - p * 0.16)
                        .blur(radius: bell * 3.5)
                        .opacity(p)
                    Color.white.opacity(bell * 0.18)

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

// MARK: - 2. Demo Động cho 33 Hiệu ứng VFX Particle Engine (dùng chung engine thật)

struct AnimatedEffectDemoView: View {
    let effect: VideoEffectType
    var customClip: EffectTimelineClip? = nil

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 16.0)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 12.0)
            let demoClip = customClip ?? EffectTimelineClip(
                effectType: effect,
                startTime: 0,
                duration: 12,
                intensity: 0.95,
                particleSize: 1.15,
                speed: 1.0,
                opacity: 0.98
            )
            let overlay = VFXParticleEngine.shared.renderOverlayImage(
                clip: demoClip,
                time: t * demoClip.speed,
                renderSize: CGSize(width: 180, height: 150),
                effectiveOpacity: demoClip.opacity
            )

            ZStack {
                // Nền cảnh đêm/hoàng hôn sâu để làm nổi bật chiều sâu 3D của hạt VFX
                LinearGradient(
                    colors: [Color(red: 0.08, green: 0.14, blue: 0.28), Color(red: 0.22, green: 0.11, blue: 0.26)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                VStack {
                    Spacer()
                    Ellipse()
                        .fill(Color.black.opacity(0.4))
                        .frame(height: 34)
                        .offset(y: 16)
                }

                Image(uiImage: overlay)
                    .resizable()
                    .scaledToFill()
            }
        }
        .clipped()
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
