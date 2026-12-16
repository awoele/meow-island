import AppKit
import SwiftUI

// MARK: - Noir design system
//
// UI-layer rules (enforced by every Noir page):
//  * The shell has exactly two sizes (collapsed / expanded); pages never resize it.
//  * Nothing scrolls. Every page is laid out to fit its fixed frame completely.
//  * Fonts are fixed sizes (× user scale only). No minimumScaleFactor anywhere;
//    long text is truncated with an ellipsis via lineLimit + truncationMode.
//  * Lists show a fixed number of rows plus a "+N" overflow marker.
//  * Pure black canvas, monochrome icons, one accent: the cold blue rim light
//    taken from the reference widget. Liquid Glass only on the main input.

enum Noir {
    static let canvas = Color.black
    static let text = Color(white: 0.96)
    static let secondary = Color(white: 0.64)
    static let tertiary = Color(white: 0.42)
    static let faint = Color(white: 0.26)
    static let hairline = Color.white.opacity(0.09)
    static let fill = Color(white: 0.075)
    static let fillHover = Color(white: 0.11)
    static let knob = Color(white: 0.12)
    /// Accent follows the current page's palette so nav, knobs and highlights match the glow.
    static var rim: Color { NoirPalette.current.accent }
    static var rimSoft: Color { NoirPalette.current.soft }
    static let alert = Color(red: 0.94, green: 0.36, blue: 0.40)
    static let ok = Color(red: 0.55, green: 0.84, blue: 0.70)
    static let warn = Color(red: 0.96, green: 0.76, blue: 0.45)

    // Fixed type ramp (pt at scale 1). Never auto-shrunk.
    static func display(_ s: CGFloat) -> Font { .system(size: 20 * s, weight: .semibold) }
    static func headline(_ s: CGFloat) -> Font { .system(size: 14 * s, weight: .semibold) }
    static func body(_ s: CGFloat) -> Font { .system(size: 13 * s, weight: .regular) }
    static func callout(_ s: CGFloat) -> Font { .system(size: 12 * s, weight: .regular) }
    static func caption(_ s: CGFloat) -> Font { .system(size: 11 * s, weight: .medium) }
    static func micro(_ s: CGFloat) -> Font { .system(size: 10 * s, weight: .medium) }
    /// Big thin numerals from the reference widget.
    static func numeral(_ size: CGFloat) -> Font { .system(size: size, weight: .ultraLight) }

    static let spring = Animation.spring(response: 0.42, dampingFraction: 0.72)
    static let snappy = Animation.spring(response: 0.28, dampingFraction: 0.86)
}

extension View {
    /// Single/multi-line text that truncates instead of shrinking or wrapping out of bounds.
    func noirLines(_ n: Int = 1) -> some View {
        self.lineLimit(n).truncationMode(.tail).fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Shell shape (notch ears)

/// Island outline whose top edge is flush with the screen top and flares outward
/// with concave "ear" fillets, like the hardware notch. Bottom corners are convex.
/// The shape occupies the full rect; the body is inset by `ear` on both sides.
struct NotchShellShape: Shape {
    var ear: CGFloat
    var bottomRadius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(ear, bottomRadius) }
        set { ear = newValue.first; bottomRadius = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        let e = max(0, min(ear, rect.width / 4, rect.height / 2))
        let left = rect.minX + e, right = rect.maxX - e
        let r = max(0, min(bottomRadius, (right - left) / 2, rect.height - e))
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        // right ear: concave quarter from top edge down into the body side
        p.addQuadCurve(to: CGPoint(x: right, y: rect.minY + e), control: CGPoint(x: right, y: rect.minY))
        p.addLine(to: CGPoint(x: right, y: rect.maxY - r))
        p.addQuadCurve(to: CGPoint(x: right - r, y: rect.maxY), control: CGPoint(x: right, y: rect.maxY))
        p.addLine(to: CGPoint(x: left + r, y: rect.maxY))
        p.addQuadCurve(to: CGPoint(x: left, y: rect.maxY - r), control: CGPoint(x: left, y: rect.maxY))
        p.addLine(to: CGPoint(x: left, y: rect.minY + e))
        p.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.minY), control: CGPoint(x: left, y: rect.minY))
        p.closeSubpath()
        return p
    }
}

// MARK: - Elastic rail (the reference widget's bulging line)

/// A straight hairline that bulges smoothly around `position` (0…1 along its length),
/// as if a knob pushes the line aside. Animates position and depth with springs.
struct ElasticRailShape: Shape {
    enum Axis { case horizontal, vertical }
    var axis: Axis = .horizontal
    var position: CGFloat
    var depth: CGFloat
    var spread: CGFloat
    /// Bulge direction: -1 = toward top/leading, +1 = toward bottom/trailing.
    var direction: CGFloat = -1

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(position, depth) }
        set { position = newValue.first; depth = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        let length = axis == .horizontal ? rect.width : rect.height
        let center = position * length
        let steps = 96
        var p = Path()
        for i in 0...steps {
            let t = CGFloat(i) / CGFloat(steps) * length
            let u = (t - center) / max(1, spread)
            let bump: CGFloat = abs(u) >= 1 ? 0 : (cos(u * .pi) + 1) / 2
            let off = direction * depth * bump
            let pt = axis == .horizontal
                ? CGPoint(x: rect.minX + t, y: rect.midY + off)
                : CGPoint(x: rect.midX + off, y: rect.minY + t)
            if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
        }
        return p
    }
}

/// Elastic rail with the cold blue rim light concentrated at the bulge.
struct ElasticRail: View {
    var axis: ElasticRailShape.Axis = .horizontal
    var position: CGFloat
    var depth: CGFloat
    var spread: CGFloat
    var direction: CGFloat = -1
    var glow: Bool = true
    var lineOpacity: Double = 0.42

    var body: some View {
        GeometryReader { g in
            let shape = ElasticRailShape(axis: axis, position: position, depth: depth, spread: spread, direction: direction)
            let length = axis == .horizontal ? g.size.width : g.size.height
            let c = position * length
            let focus = axis == .horizontal
                ? UnitPoint(x: c / max(1, g.size.width), y: 0.5)
                : UnitPoint(x: 0.5, y: c / max(1, g.size.height))
            let mask = RadialGradient(colors: [.white, .white.opacity(0)], center: focus, startRadius: 0, endRadius: spread * 1.15)
            ZStack {
                shape.stroke(Color.white.opacity(lineOpacity), style: StrokeStyle(lineWidth: 1, lineCap: .round))
                if glow {
                    shape.stroke(Noir.rim, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                        .blur(radius: 5).mask(mask).opacity(0.9)
                    shape.stroke(Noir.rimSoft, style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
                        .mask(mask)
                }
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Knob (the reference widget's dark puck)

// MARK: - Rhythm rail (music progress that grooves while playing)

/// Progress line that keeps the elastic bulge at the knob and, while playing,
/// ripples with a beat-like envelope. Played part is bright with rim light,
/// the rest stays dim and moves less. Flat and still when paused / reduced motion.
/// Note: driven by a procedural groove (≈112 BPM), not by captured audio.
struct NoirRhythmRail: View {
    var progress: CGFloat
    var playing: Bool
    var reducedMotion: Bool
    var scale: CGFloat
    /// Vertical position of the resting line inside the frame (0…1).
    var midline: CGFloat = 0.72
    var depth: CGFloat = 5
    var spread: CGFloat = 22
    var amplitude: CGFloat = 3.4

    var body: some View {
        Group {
            if playing && !reducedMotion {
                TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { tl in
                    canvas(time: tl.date.timeIntervalSinceReferenceDate, energy: 1)
                }
            } else {
                canvas(time: 0, energy: 0)
            }
        }
        .allowsHitTesting(false)
    }

    private func canvas(time t: Double, energy: CGFloat) -> some View {
        Canvas { ctx, size in
            let s = scale
            let length = size.width
            let mid = size.height * midline
            let knob = min(1, max(0, progress)) * length
            let bpm = 112.0
            let phase = (t * bpm / 60).truncatingRemainder(dividingBy: 1)
            let beat = CGFloat(exp(-phase * 5.5))
            let groove = CGFloat(0.5 + 0.5 * sin(t * 0.73) * sin(t * 1.31 + 0.6))
            let amp = energy * amplitude * s * (0.30 + 0.70 * beat) * (0.75 + 0.25 * groove)
            let bulgeDepth = depth * s * (1 + 0.22 * beat * energy)
            let sp = spread * s

            func y(_ x: CGFloat) -> CGFloat {
                let u = (x - knob) / max(1, sp)
                let bump: CGFloat = abs(u) >= 1 ? 0 : (cos(u * .pi) + 1) / 2
                // waves fade out near the knob so the bulge stays clean, and at both ends
                let d = abs(x - knob)
                let nearKnob = min(1, max(0, (d - sp * 0.7) / (sp * 0.9)))
                let edge = sqrt(max(0, sin(.pi * x / max(1, length))))
                let side: CGFloat = x <= knob ? 1 : 0.38
                let k = 1 / s
                let wave = 0.62 * sin(x * 0.115 * k - CGFloat(t) * 7.1)
                    + 0.28 * sin(x * 0.271 * k + CGFloat(t) * 4.3)
                    + 0.18 * sin(x * 0.043 * k - CGFloat(t) * 2.2)
                return mid - bulgeDepth * bump + amp * wave * nearKnob * edge * side
            }
            func path(from a: CGFloat, to b: CGFloat) -> Path {
                var p = Path()
                guard b > a else { return p }
                let steps = max(8, Int((b - a) / 1.5))
                for i in 0...steps {
                    let x = a + (b - a) * CGFloat(i) / CGFloat(steps)
                    let pt = CGPoint(x: x, y: y(x))
                    if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
                }
                return p
            }
            let played = path(from: 0, to: knob)
            let rest = path(from: knob, to: length)
            ctx.stroke(rest, with: .color(.white.opacity(0.24)), style: StrokeStyle(lineWidth: 1, lineCap: .round))
            ctx.drawLayer { layer in
                layer.addFilter(.blur(radius: 4 * s))
                layer.opacity = Double(0.35 + 0.55 * (energy * beat)) * (energy > 0 ? 1 : 0.6)
                layer.stroke(played, with: .color(Noir.rim), style: StrokeStyle(lineWidth: 4 * s, lineCap: .round))
            }
            ctx.stroke(played, with: .color(Noir.rimSoft.opacity(0.95)), style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
        }
    }
}

struct NoirKnob<Label: View>: View {
    let diameter: CGFloat
    var lit = false
    @ViewBuilder var label: () -> Label
    var body: some View {
        ZStack {
            Circle().fill(LinearGradient(colors: [Color(white: 0.17), Color(white: 0.07)], startPoint: .top, endPoint: .bottom))
            Circle().strokeBorder(LinearGradient(colors: [Color.white.opacity(0.16), Color.white.opacity(0.02)], startPoint: .top, endPoint: .bottom), lineWidth: 0.8)
            label()
        }
        .frame(width: diameter, height: diameter)
        .shadow(color: .black.opacity(0.7), radius: 6, y: 3)
        .shadow(color: lit ? Noir.rim.opacity(0.35) : .clear, radius: 10)
    }
}

// MARK: - Ambient light

/// Soft cold light bleeding in from the top-leading corner, like the reference.
struct NoirAmbientLight: View {
    var tint: Color = Noir.rim
    var intensity: Double = 1
    var reducedMotion = false
    var body: some View {
        if reducedMotion { glow(phase: 0) }
        else {
            TimelineView(.animation(minimumInterval: 1.0 / 15.0)) { ctx in
                glow(phase: ctx.date.timeIntervalSinceReferenceDate)
            }
        }
    }
    private func glow(phase: Double) -> some View {
        GeometryReader { g in
            let drift = CGFloat(sin(phase / 3.2)) * 0.04
            RadialGradient(colors: [tint.opacity(0.30 * intensity), tint.opacity(0.08 * intensity), .clear],
                           center: UnitPoint(x: 0.02 + drift, y: 0.08), startRadius: 0, endRadius: g.size.width * 0.42)
                .blendMode(.screen)
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Controls

struct NoirIconButton: View {
    let symbol: String
    var size: CGFloat = 32
    var glyph: CGFloat = 15
    var tint: Color = Noir.text
    var active = false
    var help: String = ""
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: glyph, weight: .medium))
                .foregroundStyle(active ? tint : tint.opacity(hover ? 0.95 : 0.72))
                .frame(width: size, height: size)
                .background(Circle().fill(active || hover ? Noir.fillHover : .clear))
                .contentShape(Circle())
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(NoirPressStyle())
        .onHover { hover = $0 }
        .help(help)
    }
}

struct NoirPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.9 : 1)
            .animation(.spring(response: 0.22, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

/// Text chip used for segmented choices (tool tabs etc.).
struct NoirChip: View {
    let title: String
    var symbol: String?
    let selected: Bool
    let scale: CGFloat
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 4 * scale) {
                if let symbol { Image(systemName: symbol).font(.system(size: 10 * scale, weight: .semibold)) }
                Text(title).font(Noir.caption(scale)).lineLimit(1)
            }
            .foregroundStyle(selected ? Noir.text : Noir.tertiary)
            .padding(.horizontal, 9 * scale).frame(height: 24 * scale)
            .background(Capsule().fill(selected ? Noir.fillHover : .clear))
            .contentShape(Capsule())
        }
        .buttonStyle(NoirPressStyle())
    }
}

extension View {
    /// Liquid Glass on macOS 26+, quiet raised fill before that. Use sparingly.
    @ViewBuilder func noirGlass<S: Shape>(_ shape: S) -> some View {
        if #available(macOS 26.0, *) {
            self.background(shape.fill(Color.white.opacity(0.035))).glassEffect(.regular, in: shape)
        } else {
            self.background(shape.fill(Noir.fill)).overlay(shape.stroke(Noir.hairline, lineWidth: 0.6))
        }
    }

    func noirSurface<S: Shape>(_ shape: S, hover: Bool = false) -> some View {
        self.background(shape.fill(hover ? Noir.fillHover : Noir.fill))
    }
}

/// "+N" overflow marker for lists that never scroll.
struct NoirOverflow: View {
    let hidden: Int
    let scale: CGFloat
    var body: some View {
        if hidden > 0 {
            Text("还有 \(hidden) 项").font(Noir.micro(scale)).foregroundStyle(Noir.tertiary).lineLimit(1)
        }
    }
}

/// Context every Noir page receives from the shell.
struct NoirPageContext {
    let env: MeowEnv
    let model: IslandModel
    let actions: IslandActions
    /// Exact frame the page must fill completely, without scrolling.
    let size: CGSize
    let scale: CGFloat
    let reducedMotion: Bool
}
