import SwiftUI

// MARK: Building blocks

struct GlowLayer: View {
    let color: Color
    let center: UnitPoint
    let radius: CGFloat
    let strength: Double
    let breathing: Bool

    var body: some View {
        if breathing {
            TimelineView(.animation(minimumInterval: 1.0 / 20.0)) { context in
                let pulse = 0.78 + 0.22 * sin(context.date.timeIntervalSinceReferenceDate * 1.6)
                gradient(strength * pulse, radius * (0.92 + 0.08 * pulse))
            }
        } else {
            gradient(strength, radius)
        }
    }

    private func gradient(_ alpha: Double, _ r: CGFloat) -> some View {
        RadialGradient(colors: [color.opacity(alpha), color.opacity(alpha * 0.18), .clear], center: center, startRadius: 2, endRadius: r)
    }
}

struct MiniRing: View {
    let progress: Double
    let color: Color
    let label: String
    let scale: CGFloat

    var body: some View {
        ZStack {
            Circle().stroke(meowIvory.opacity(0.15), lineWidth: 2.4 * scale)
            Circle()
                .trim(from: 0, to: max(0.001, progress))
                .stroke(color, style: StrokeStyle(lineWidth: 2.4 * scale, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: 1), value: progress)
            Text(label)
                .font(.system(size: 7.5 * scale, weight: .heavy, design: .rounded))
                .foregroundStyle(meowIvory)
                .monospacedDigit()
        }
        .frame(width: 19 * scale, height: 19 * scale)
        .shadow(color: color.opacity(0.6), radius: 3)
    }
}

struct StatMeter: View {
    let symbol: String
    let title: String
    let label: String
    let value: Double
    let color: Color
    let scale: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 4 * scale) {
            HStack(spacing: 4 * scale) {
                Image(systemName: symbol).foregroundStyle(color)
                Text(title).foregroundStyle(meowIvory.opacity(0.7))
                Spacer(minLength: 2)
                Text(label).foregroundStyle(color)
            }
            .font(.system(size: 10.5 * scale, weight: .semibold, design: .rounded))
            .lineLimit(1)
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(meowIvory.opacity(0.1))
                    Capsule()
                        .fill(LinearGradient(colors: [color.opacity(0.7), color], startPoint: .leading, endPoint: .trailing))
                        .frame(width: max(5, geometry.size.width * value / 100))
                        .shadow(color: color.opacity(0.5), radius: 3)
                }
            }
            .frame(height: 5 * scale)
            .animation(.spring(response: 0.5, dampingFraction: 0.8), value: Int(value))
        }
    }
}

struct StackedBar: View {
    @ObservedObject var companion: CompanionStore
    let scale: CGFloat

    var body: some View {
        GeometryReader { geometry in
            let total = companion.todayTotal
            let states = PetState.allCases.filter { companion.seconds(for: $0) > 0 }
            let gaps = CGFloat(max(0, states.count - 1)) * 2
            ZStack(alignment: .leading) {
                Capsule().fill(meowIvory.opacity(0.08))
                if total > 0 {
                    HStack(spacing: 2) {
                        ForEach(states) { state in
                            Rectangle()
                                .fill(state.theme)
                                .frame(width: max(3, (geometry.size.width - gaps) * companion.seconds(for: state) / total))
                        }
                    }
                    .clipShape(Capsule())
                }
            }
        }
        .animation(.easeInOut(duration: 0.6), value: Int(companion.todayTotal / 30))
    }
}

struct PressableStyle: ButtonStyle {
    @Environment(\.islandReducedMotion) private var reducedMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reducedMotion ? 0.96 : 1)
            .animation(reducedMotion ? nil : .spring(response: 0.22, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

struct SmallChip: View {
    let title: String
    let highlighted: Bool
    let scale: CGFloat
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10.5 * scale, weight: .bold, design: .rounded))
                .padding(.horizontal, 7 * scale)
                .frame(height: 22 * scale)
                .overlay(alignment: .bottom) { if highlighted { Capsule().fill(meowCoral).frame(height: 2 * scale) } }
                .foregroundStyle(meowIvory.opacity(0.85))
                .fixedSize()
        }
        .buttonStyle(PressableStyle())
    }
}

struct FormChip: View {
    let state: PetState
    let current: Bool
    let pinned: Bool
    let scale: CGFloat
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: state.symbol)
                .font(.system(size: 11 * scale, weight: .semibold))
                .frame(width: 25 * scale, height: 25 * scale)
                .background(Circle().fill(current ? state.theme.opacity(0.28) : meowIvory.opacity(0.07)))
                .overlay(Circle().stroke(pinned ? state.theme : (current ? state.theme.opacity(0.4) : .clear), lineWidth: pinned ? 1.6 : 0.8))
                .foregroundStyle(current ? state.theme : meowIvory.opacity(0.55))
                .contentShape(Circle())
        }
        .buttonStyle(PressableStyle())
        .help(pinned ? "取消固定\(state.title)" : "固定为\(state.title)")
    }
}

struct IslandButton: View {
    let title: String?
    let symbol: String
    let tint: Color
    var highlighted = false
    let scale: CGFloat
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4 * scale) {
                Image(systemName: symbol)
                    .font(.system(size: 11.5 * scale, weight: .medium))
                    .foregroundStyle(highlighted ? Color.black.opacity(0.85) : tint)
                if let title {
                    Text(title)
                        .font(.system(size: 11.5 * scale, weight: .semibold, design: .rounded))
                        .lineLimit(1)
                }
            }
            .fixedSize()
            .padding(.horizontal, (title == nil ? 8 : 10) * scale)
            .padding(.vertical, 6 * scale)
            .background(highlighted ? tint.opacity(0.95) : Color.clear, in: Capsule())
            .foregroundStyle(highlighted ? Color.black.opacity(0.85) : tint)
            .contentShape(Capsule())
        }
        .buttonStyle(PressableStyle())
    }
}

struct CompanionTime: View {
    let since: Date
    let scale: CGFloat

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            Text("已陪你 \(CompanionStore.duration(max(60, context.date.timeIntervalSince(since))))")
                .font(.system(size: 10 * scale, weight: .medium, design: .rounded))
                .foregroundStyle(meowIvory.opacity(0.42))
                .lineLimit(1)
                .fixedSize()
        }
    }
}

// MARK: Cat

struct PetSprite: View {
    @ObservedObject var model: IslandModel
    let state: PetState
    let playing: Bool

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            if let animation = model.animation {
                AnimatedPetImage(animation: animation, playing: playing)
                    .id(animation.id)
                    .transition(.scale(scale: 0.94, anchor: .bottom).combined(with: .opacity))
            }
            if let badge = model.badgeSymbol {
                Image(systemName: badge)
                    .font(.system(size: 10 * model.scale, weight: .bold))
                    .foregroundStyle(.black.opacity(0.8))
                    .padding(5 * model.scale)
                    .background(state.theme, in: Circle())
            }
        }

    }

    private var burstColor: Color {
        switch model.burstSymbol {
        case "fish.fill": return fishOrange
        case "heart.fill": return moodPink
        default: return state.theme
        }
    }
}

struct SparkleBurst: View {
    let trigger: PetState
    let color: Color

    struct Values {
        var scale: CGFloat = 0.4
        var opacity: Double = 0
        var rotation: Double = 0
    }

    var body: some View {
        Image(systemName: "sparkles")
            .font(.system(size: 22, weight: .bold))
            .foregroundStyle(color)
            .shadow(color: color.opacity(0.8), radius: 6)
            .keyframeAnimator(initialValue: Values(), trigger: trigger) { content, value in
                content
                    .scaleEffect(value.scale)
                    .rotationEffect(.degrees(value.rotation))
                    .opacity(value.opacity)
            } keyframes: { _ in
                KeyframeTrack(\.scale) {
                    SpringKeyframe(1.5, duration: 0.35)
                    LinearKeyframe(1.8, duration: 0.3)
                }
                KeyframeTrack(\.opacity) {
                    LinearKeyframe(1, duration: 0.12)
                    LinearKeyframe(0.9, duration: 0.2)
                    LinearKeyframe(0, duration: 0.33)
                }
                KeyframeTrack(\.rotation) {
                    LinearKeyframe(25, duration: 0.65)
                }
            }
            .allowsHitTesting(false)
    }
}

struct BurstPop: View {
    let trigger: Int
    let symbol: String
    let color: Color
    let dx: CGFloat
    let delay: Double

    struct Values {
        var y: CGFloat = 0
        var opacity: Double = 0
        var scale: CGFloat = 0.5
    }

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 15, weight: .bold))
            .foregroundStyle(color)
            .shadow(color: color.opacity(0.7), radius: 4)
            .keyframeAnimator(initialValue: Values(), trigger: trigger) { content, value in
                content
                    .scaleEffect(value.scale)
                    .offset(x: dx, y: value.y)
                    .opacity(value.opacity)
            } keyframes: { _ in
                KeyframeTrack(\.y) {
                    LinearKeyframe(0, duration: delay + 0.01)
                    CubicKeyframe(-32, duration: 0.9)
                }
                KeyframeTrack(\.opacity) {
                    LinearKeyframe(0, duration: delay + 0.01)
                    LinearKeyframe(1, duration: 0.12)
                    LinearKeyframe(1, duration: 0.42)
                    LinearKeyframe(0, duration: 0.34)
                }
                KeyframeTrack(\.scale) {
                    LinearKeyframe(0.5, duration: delay + 0.01)
                    SpringKeyframe(1.15, duration: 0.25)
                    LinearKeyframe(0.9, duration: 0.65)
                }
            }
            .allowsHitTesting(false)
    }
}

struct ParticleField: View {
    let state: PetState
    let color: Color

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            GeometryReader { geometry in
                ZStack {
                    ForEach(0..<3, id: \.self) { index in
                        let i = Double(index)
                        let phase = (time / 4.2 + i / 7).truncatingRemainder(dividingBy: 1)
                        let lane = (i * 0.618).truncatingRemainder(dividingBy: 1)
                        let x = geometry.size.width * (0.08 + 0.84 * lane) + 7 * sin(time * 1.4 + i * 1.7)
                        let y = geometry.size.height * (0.98 - 0.9 * phase)
                        let fade = sin(phase * .pi)
                        Image(systemName: state.particles[index % state.particles.count])
                            .font(.system(size: 8 + CGFloat(index % 3) * 3, weight: .bold))
                            .foregroundStyle(color.opacity(0.24 * fade))
                            .scaleEffect(0.7 + 0.45 * fade)
                            .rotationEffect(.degrees(12 * sin(time + i)))
                            .position(x: x, y: y)
                    }
                }
            }
        }
        .allowsHitTesting(false)
    }
}

struct AnimatedPetImage: View {
    let animation: PetAnimation
    let playing: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24.0, paused: !playing)) { context in
            let time = playing ? context.date.timeIntervalSinceReferenceDate : 0
            Image(decorative: animation.frame(at: time), scale: 2)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .scaleEffect(x: 1, y: animation.isStatic && playing ? 1 + 0.03 * sin(time * 2.6) : 1, anchor: .bottom)
        }
    }
}
