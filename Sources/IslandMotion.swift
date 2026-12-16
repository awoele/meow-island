import Foundation
import SwiftUI

// Swift 5 / macOS 14+. No AppKit, timers, audio, haptics, or window operations.
public enum IslandMotionTokens {
    /// Short, critically damped feedback. Never repeats.
    public static let fast: Animation = .spring(duration: 0.18, bounce: 0)
    public static let standard: Animation = .spring(duration: 0.30, bounce: 0)
    public static let expand: Animation = .spring(duration: 0.42, bounce: 0)
    public static let reducedFade: Animation = .easeOut(duration: 0.14)
}

public extension AnyTransition {
    /// +1: forward; -1: backward. Magnitude is ignored; zero/nonfinite = forward.
    /// Apply only to an identified page inside a stable content-area ZStack.
    /// The caller supplies the animation transaction; no window/layout changes.
    static func islandPageTurn(direction: Double, reducedMotion: Bool) -> AnyTransition {
        if reducedMotion { return .opacity }
        let sign: Double = direction.isFinite && direction < 0 ? -1 : 1
        return .asymmetric(
            insertion: .modifier(
                active: IslandPageTurnModifier(progress: 1, direction: sign),
                identity: IslandPageTurnModifier(progress: 0, direction: sign)
            ),
            removal: .modifier(
                active: IslandPageTurnModifier(progress: 1, direction: -sign),
                identity: IslandPageTurnModifier(progress: 0, direction: -sign)
            )
        )
    }
}

private struct IslandPageTurnModifier: AnimatableModifier {
    @Environment(\.accessibilityReduceMotion) private var systemReducedMotion
    var progress: Double
    let direction: Double

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        // Clamp even if a caller supplies an overshooting spring: never mirror.
        let p = min(1, max(0, progress))
        let motion = systemReducedMotion ? 0.0 : p
        content
            .rotation3DEffect(
                .degrees(-direction * 9 * motion),
                axis: (x: 0, y: 1, z: 0),
                anchor: direction > 0 ? .leading : .trailing,
                perspective: 0.16
            )
            .offset(x: CGFloat(direction * 10 * motion), y: CGFloat(1.5 * motion))
            .opacity(1 - p)
    }
}

/// One local ring per positive trigger *change*. Initial appearance does not fire.
/// Rapid triggers replace (never stack) the previous ring. Reduced motion suppresses
/// the decorative effect entirely. Overlay at the pet's center, before .position.
public struct PetTouchHalo: View {
    public let trigger: Int
    public let color: Color
    public let scale: CGFloat
    public let reducedMotion: Bool

    @Environment(\.accessibilityReduceMotion) private var systemReducedMotion
    @State private var observedTrigger: Int
    @State private var progress: CGFloat = 0
    @State private var visible = false

    public init(trigger: Int, color: Color, scale: CGFloat, reducedMotion: Bool) {
        self.trigger = trigger
        self.color = color
        self.scale = scale
        self.reducedMotion = reducedMotion
        _observedTrigger = State(initialValue: trigger)
    }

    private var isReduced: Bool { reducedMotion || systemReducedMotion }
    private var safeScale: CGFloat { scale.isFinite ? min(3, max(0.5, scale)) : 1 }

    public var body: some View {
        Circle()
            .stroke(color, lineWidth: 1.1 * safeScale)
            .frame(width: 48 * safeScale, height: 48 * safeScale)
            .scaleEffect(0.68 + 0.44 * progress)
            .shadow(color: color.opacity(0.22), radius: 3 * safeScale)
            .opacity(visible && !isReduced ? Double(1 - progress) * 0.32 : 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .task(id: HaloRequest(trigger: trigger, reduced: isReduced)) {
                reset()
                guard trigger != observedTrigger else { return }
                observedTrigger = trigger
                guard trigger > 0, !isReduced else { return }
                var instant = Transaction(animation: nil)
                instant.disablesAnimations = true
                withTransaction(instant) { visible = true }
                // Present the starting ring before changing its animated targets.
                do { try await Task.sleep(for: .milliseconds(24)) }
                catch { return }
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.50)) { progress = 1 }
                do { try await Task.sleep(for: .milliseconds(540)) }
                catch { return }
                guard !Task.isCancelled else { return }
                reset()
            }
            .onDisappear { reset() }
    }

    private func reset() {
        var instant = Transaction(animation: nil)
        instant.disablesAnimations = true
        withTransaction(instant) {
            progress = 0
            visible = false
        }
    }
}

private struct HaloRequest: Equatable {
    let trigger: Int
    let reduced: Bool
}

/// Optional: replace an existing press style, do not layer it on top.
/// No background, padding, geometry changes, sound, or haptics are introduced.
public struct IslandControlStyle: ButtonStyle {
    public let reducedMotion: Bool

    public init(reducedMotion: Bool = false) {
        self.reducedMotion = reducedMotion
    }

    public func makeBody(configuration: Configuration) -> some View {
        IslandControlFeedback(
            label: configuration.label,
            pressed: configuration.isPressed,
            reducedMotion: reducedMotion
        )
    }
}

private struct IslandControlFeedback<Label: View>: View {
    let label: Label
    let pressed: Bool
    let reducedMotion: Bool
    @Environment(\.accessibilityReduceMotion) private var systemReducedMotion
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovered = false

    private var isReduced: Bool { reducedMotion || systemReducedMotion }

    var body: some View {
        label
            .scaleEffect(isEnabled && pressed && !isReduced ? 0.978 : 1)
            .brightness(isEnabled && hovered && !pressed ? 0.025 : 0)
            .opacity(isEnabled && pressed ? 0.82 : 1)
            .animation(isReduced ? IslandMotionTokens.reducedFade : IslandMotionTokens.fast,
                       value: pressed)
            .animation(isReduced ? IslandMotionTokens.reducedFade : IslandMotionTokens.fast,
                       value: hovered)
            .animation(nil, value: isReduced)
            .onHover { hovered = $0 }
            .onDisappear { hovered = false }
    }
}

private struct IslandReducedMotionKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var islandReducedMotion: Bool {
        get { self[IslandReducedMotionKey.self] }
        set { self[IslandReducedMotionKey.self] = newValue }
    }
}
