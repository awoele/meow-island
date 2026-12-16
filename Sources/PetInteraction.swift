import Foundation
import CoreGraphics
import Combine

/// Interaction never owns the app/software pose. It is a temporary, local overlay.
/// All times are monotonic and injectable; sampling is pure and never performs I/O.
enum PetTouchRegion: String { case head, leftEar, rightEar, paw, body }
enum PetReaction: String { case idle, watching, petting, ear, paw, offering, caught, settling }

struct PetRigFrame {
    var reaction: PetReaction = .idle
    var gaze = CGPoint.zero
    var headTilt: Double = 0
    var headY: CGFloat = 0
    var leftEar: Double = 0
    var rightEar: Double = 0
    var tail: CGFloat = 0
    var eyeOpen: CGFloat = 1
    var pawLift: CGFloat = 0
    var breath: CGFloat = 0
    var pleasure: CGFloat = 0
    var catchProgress: CGFloat = 0
    var caption: String? = nil
}

@MainActor
final class PetInteractionController: ObservableObject {
    @Published private(set) var revision = 0
    private(set) var isHovering = false
    private(set) var isTouching = false
    private(set) var offering = false
    private(set) var touchRegion: PetTouchRegion = .head
    private(set) var lastFileCount = 0
    var nativeDebug: [String: Any] = [:]
    private(set) var lastDrawLatencyMS: Double = 0
    private(set) var maxDrawLatencyMS: Double = 0
    private var lastInputAt: TimeInterval = 0
    private var lastDrawnRevision = -1
    private var gazeFrom = CGPoint.zero
    private var gazeTarget = CGPoint.zero
    private var gazeChanged: TimeInterval = 0
    private var touchStarted: TimeInterval = -.infinity
    private var released: TimeInterval = -.infinity
    private var caught: TimeInterval = -.infinity
    private var entered: TimeInterval = -.infinity
    private var lastTouchPoint = CGPoint.zero
    private var strokeEnergy: CGFloat = 0
    private var lastStrokeTime: TimeInterval = 0

    private func changed(at time: TimeInterval) {
        lastInputAt = time
        revision &+= 1
    }
    func recordDraw(at time: TimeInterval) {
        guard lastDrawnRevision != revision, lastInputAt > 0 else { return }
        lastDrawnRevision = revision
        lastDrawLatencyMS = max(0, (time - lastInputAt) * 1000)
        maxDrawLatencyMS = max(maxDrawLatencyMS, lastDrawLatencyMS)
    }

    nonisolated static var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    func hover(_ inside: Bool, at time: TimeInterval = PetInteractionController.now) {
        guard isHovering != inside else { return }
        isHovering = inside
        if inside { entered = time }
        else { look(at: .zero, time: time) }
        changed(at: time)
    }

    /// Normalized gaze is bounded independently of the mouse's display coordinates.
    func look(at point: CGPoint, time: TimeInterval = PetInteractionController.now) {
        let next = CGPoint(x: Self.clamp(point.x, -1, 1), y: Self.clamp(point.y, -1, 1))
        guard abs(next.x - gazeTarget.x) + abs(next.y - gazeTarget.y) > 0.012 else { return }
        gazeFrom = gaze(at: time)
        gazeTarget = next
        gazeChanged = time
        changed(at: time)
    }

    @discardableResult
    func beginTouch(at point: CGPoint, in size: CGSize, time: TimeInterval = PetInteractionController.now) -> PetTouchRegion {
        guard size.width > 0, size.height > 0 else { return .body }
        touchRegion = Self.region(at: point, in: size)
        isTouching = true
        touchStarted = time
        lastTouchPoint = point
        strokeEnergy = 0
        lastStrokeTime = time
        changed(at: time)
        return touchRegion
    }

    func moveTouch(to point: CGPoint, in size: CGSize, time: TimeInterval = PetInteractionController.now) {
        guard isTouching, size.width > 0 else { return }
        // A stroke changes the response, but does not issue a new action or sound per pixel.
        let delta = hypot(point.x - lastTouchPoint.x, point.y - lastTouchPoint.y) / size.width
        let elapsed = max(0, time - lastStrokeTime)
        strokeEnergy = min(1, strokeEnergy * CGFloat(exp(-elapsed * 3)) + min(0.18, delta * 2))
        lastTouchPoint = point
        lastStrokeTime = time
        look(at: CGPoint(x: (point.x / size.width - 0.5) * 2, y: (point.y / size.height - 0.35) * 1.5), time: time)
        changed(at: time)
    }

    func endTouch(at time: TimeInterval = PetInteractionController.now) {
        guard isTouching else { return }
        isTouching = false
        released = time
        changed(at: time)
    }

    func setOffering(_ active: Bool, at time: TimeInterval = PetInteractionController.now) {
        guard offering != active else { return }
        offering = active
        if active { endTouch(at: time) }
        changed(at: time)
    }

    func catchFiles(_ count: Int, at time: TimeInterval = PetInteractionController.now) {
        guard count > 0 else { return }
        offering = false
        lastFileCount = count
        caught = time
        changed(at: time)
    }

    func cancel(at time: TimeInterval = PetInteractionController.now) {
        isTouching = false
        isHovering = false
        offering = false
        released = -.infinity
        caught = -.infinity
        gazeFrom = .zero
        gazeTarget = .zero
        gazeChanged = time
        changed(at: time)
    }

    static func region(at point: CGPoint, in size: CGSize) -> PetTouchRegion {
        let x = point.x / max(1, size.width), y = point.y / max(1, size.height)
        if y < 0.28 && x < 0.42 { return .leftEar }
        if y < 0.28 && x > 0.60 { return .rightEar }
        if y > 0.77 { return .paw }
        if y < 0.61 { return .head }
        return .body
    }

    private func gaze(at time: TimeInterval) -> CGPoint {
        let amount = CGFloat(1 - exp(-max(0, time - gazeChanged) * 16))
        return CGPoint(x: gazeFrom.x + (gazeTarget.x - gazeFrom.x) * amount,
                       y: gazeFrom.y + (gazeTarget.y - gazeFrom.y) * amount)
    }

    func sample(at time: TimeInterval, reducedMotion: Bool = false, idleMotion: Bool = true) -> PetRigFrame {
        var frame = PetRigFrame()
        frame.gaze = gaze(at: time)
        let releaseAge = max(0, time - released)
        let catchAge = max(0, time - caught)
        let touchAge = max(0, time - touchStarted)
        let settle = releaseAge < 1.15 ? CGFloat(exp(-releaseAge * 3.8)) : 0
        let fondness: CGFloat = isTouching ? min(1, CGFloat(touchAge * 7 + 0.18)) : settle
        frame.pleasure = fondness
        frame.headTilt = Double(frame.gaze.x) * 5
        frame.headY = frame.gaze.y * 1.3
        frame.tail = idleMotion ? CGFloat(sin(time * 1.35)) * 0.26 : 0
        frame.breath = idleMotion ? CGFloat(sin(time * 2)) * 0.7 : 0
        // Deterministic, short, asymmetrically spaced blinks; no timer allocations.
        let blinkCycle = (time + 0.43).truncatingRemainder(dividingBy: 5.7)
        if idleMotion && blinkCycle < 0.19 { frame.eyeOpen = 1 - CGFloat(sin(blinkCycle / 0.19 * .pi)) * 0.94 }
        if isHovering { frame.reaction = .watching; frame.caption = "看见你啦" }
        if isHovering && time - entered < 0.55 {
            frame.leftEar = sin(max(0, time - entered) * 11) * 7
            frame.rightEar = -frame.leftEar * 0.45
        }
        if settle > 0 {
            frame.reaction = .settling
            frame.eyeOpen = 1 - settle * 0.74
            frame.headY -= settle * 2
            frame.caption = "呼噜…再陪我一会儿"
        }
        if isTouching {
            switch touchRegion {
            case .head, .body:
                frame.reaction = .petting
                frame.eyeOpen = 1 - fondness * 0.86
                frame.headY -= fondness * 2.5
                frame.headTilt = Double(frame.gaze.x) * 8 + sin(touchAge * 6) * Double(strokeEnergy) * 3
                frame.leftEar = -8 * Double(fondness)
                frame.rightEar = 8 * Double(fondness)
                frame.caption = "呼噜呼噜…"
            case .leftEar, .rightEar:
                frame.reaction = .ear
                let twitch = sin(touchAge * 17) * 12 * exp(-touchAge * 1.4)
                if touchRegion == .leftEar { frame.leftEar = -15 + twitch }
                else { frame.rightEar = 15 - twitch }
                frame.eyeOpen = 0.55
                frame.headTilt += touchRegion == .leftEar ? 8 : -8
                frame.caption = "耳朵有一点痒"
            case .paw:
                frame.reaction = .paw
                frame.pawLift = fondness
                frame.headTilt = -6
                frame.caption = "和你击个掌"
            }
            frame.tail = CGFloat(sin(time * 3.5)) * 0.50
        }
        if offering {
            frame.reaction = .offering
            frame.pawLift = 0.85
            frame.eyeOpen = 1
            frame.headY = -2
            frame.headTilt = Double(frame.gaze.x) * 7
            frame.leftEar = 7
            frame.rightEar = -7
            frame.tail = CGFloat(sin(time * 4)) * 0.45
            frame.caption = "给我吧，我接着"
        } else if catchAge < 1.8 && !isTouching {
            frame.reaction = .caught
            frame.catchProgress = CGFloat(min(1, catchAge / 0.65))
            frame.pawLift = CGFloat(max(0, 1 - catchAge / 1.8))
            frame.eyeOpen = catchAge < 0.28 ? 0.25 : 0.8
            frame.headY = CGFloat(sin(min(1, catchAge / 0.65) * .pi)) * 2
            frame.caption = "接住了 \(lastFileCount) 个文件"
        }
        if reducedMotion {
            // Keep a clear, immediate semantic response without bobbing, swaying or pursuit.
            frame.gaze = .zero
            frame.headTilt = 0
            frame.headY = 0
            frame.leftEar = 0
            frame.rightEar = 0
            frame.tail = 0
            frame.breath = 0
            frame.pawLift = [.paw, .offering, .caught].contains(frame.reaction) ? 1 : 0
            frame.catchProgress = frame.reaction == .caught ? 1 : 0
            if !isTouching && settle == 0 && frame.reaction != .caught { frame.eyeOpen = 1 }
        }
        return frame
    }

    private static func clamp(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat {
        guard value.isFinite else { return 0 }
        return min(high, max(low, value))
    }
}
