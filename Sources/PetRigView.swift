import AppKit
import SwiftUI

/// Native input and identity-preserving layers of the original Gongzhu art.
/// No model request, image decoding or network callback is in this input/render loop.
enum PetSceneSignal: String { case normal, listening, speaking, thinking, waiting, working }

struct PetRigView: NSViewRepresentable {
    let interaction: PetInteractionController
    let pose: CatPose
    let animation: PetAnimation?
    let signal: PetSceneSignal
    let compact: Bool
    let playing: Bool
    let reducedMotion: Bool
    var rendersCat = true
    var onPullOut: ((CGPoint) -> Bool)? = nil
    let onPress: () -> Void
    let onRelease: () -> Void
    let onDropTargeting: (Bool) -> Void
    let onDropFiles: ([URL]) -> Void
    let onDropText: (String) -> Void

    func makeNSView(context: Context) -> PetRigNSView {
        PetRigNSView(interaction: interaction)
    }
    func updateNSView(_ view: PetRigNSView, context: Context) {
        view.pose = pose
        view.animation = animation
        view.signal = signal
        view.compact = compact
        view.playing = playing
        view.reducedMotion = reducedMotion
        view.rendersCat = rendersCat
        view.onPress = onPress
        view.onPullOut = onPullOut
        view.onRelease = onRelease
        view.onDropTargeting = onDropTargeting
        view.onDropFiles = onDropFiles
        view.onDropText = onDropText
        view.configureLoop()
        view.needsDisplay = true
    }
    static func dismantleNSView(_ view: PetRigNSView, coordinator: ()) { view.tearDown() }
}

@MainActor
final class PetRigNSView: NSView {
    let interaction: PetInteractionController
    var pose: CatPose = .form(.chill)
    private var animationStarted = PetInteractionController.now
    var animation: PetAnimation? {
        didSet { if oldValue?.id != animation?.id { animationStarted = PetInteractionController.now } }
    }
    var signal: PetSceneSignal = .normal
    var rendersCat = true
    var compact = false
    var playing = true
    var reducedMotion = false
    var onPress: (() -> Void)?
    var onPullOut: ((CGPoint) -> Bool)?
    private var pressScreen: CGPoint?
    private var pulled = false
    var onRelease: (() -> Void)?
    var onDropTargeting: ((Bool) -> Void)?
    var onDropFiles: (([URL]) -> Void)?
    var onDropText: ((String) -> Void)?
    private var tracking: NSTrackingArea?
    private var timer: Timer?
    private var loopInterval: TimeInterval = 0
    private var observers: [NSObjectProtocol] = []
    private var sleeping = false
    private var idleFrames = 0
    private var lastRevision = -1

    init(interaction: PetInteractionController) {
        self.interaction = interaction
        super.init(frame: .zero)
        wantsLayer = true
        registerForDraggedTypes([.fileURL, .URL, .string])
        layer?.backgroundColor = NSColor.clear.cgColor
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("公主，互动猫咪")
        setAccessibilityHelp("点按或按住头部摸摸她；耳朵和爪子也有回应。支持视线跟随及拖入文件。")
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, let w = note.object as? NSWindow, w === self.window else { return }
                self.configureLoop()
            }
        })
        let workspace = NSWorkspace.shared.notificationCenter
        observers.append(workspace.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.sleeping = true; self?.cancelTouch(); self?.configureLoop() }
        })
        observers.append(workspace.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.sleeping = false; self?.configureLoop() }
        })
    }
    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); configureLoop() }
    override func viewDidHide() { super.viewDidHide(); cancelTouch(); configureLoop() }
    override func viewDidUnhide() { super.viewDidUnhide(); configureLoop() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited, .mouseMoved], owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        interaction.hover(true)
        track(event)
        configureLoop()
    }
    override func mouseExited(with event: NSEvent) {
        interaction.hover(false)
        needsDisplay = true
        configureLoop()
    }
    override func mouseMoved(with event: NSEvent) { track(event) }
    override func mouseDown(with event: NSEvent) {
        pressScreen = NSEvent.mouseLocation
        pulled = false
        // Collapsed: a click opens the island on release, a drag pulls her out onto the desktop.
        if compact { return }
        let point = convert(event.locationInWindow, from: nil)
        interaction.beginTouch(at: rigPoint(point), in: CGSize(width: 200, height: 200))
        onPress?()
        configureLoop()
        needsDisplay = true
    }
    override func mouseDragged(with event: NSEvent) {
        guard !pulled else { return }
        let point = convert(event.locationInWindow, from: nil)
        let screen = NSEvent.mouseLocation
        if let start = pressScreen, let onPullOut {
            let distance = hypot(screen.x - start.x, screen.y - start.y)
            let outside = !bounds.insetBy(dx: -4, dy: -4).contains(point)
            if (compact && distance > 8) || (!compact && outside && distance > 24) {
                if onPullOut(screen) { pulled = true; cancelTouch(); onRelease?(); return }
            }
        }
        guard !compact else { return }
        if !bounds.insetBy(dx: -18, dy: -18).contains(point) { cancelTouch(); return }
        interaction.moveTouch(to: rigPoint(point), in: CGSize(width: 200, height: 200))
        track(event)
    }
    override func mouseUp(with event: NSEvent) {
        if compact && !pulled && pressScreen != nil { onPress?() }
        pressScreen = nil
        pulled = false
        cancelTouch()
    }

    private func supports(_ board: NSPasteboard) -> Bool {
        board.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) || board.types?.contains(.string) == true
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        if UIReview.isEnabled { interaction.nativeDebug["dragEntered"] = true }
        guard supports(sender.draggingPasteboard) else { return [] }
        onDropTargeting?(true)
        return .copy
    }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard supports(sender.draggingPasteboard) else { return [] }
        onDropTargeting?(true)
        return .copy
    }
    override func draggingExited(_ sender: NSDraggingInfo?) { onDropTargeting?(false) }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { supports(sender.draggingPasteboard) }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        if UIReview.isEnabled { interaction.nativeDebug["performDrop"] = true }
        let board = sender.draggingPasteboard
        let urls = (board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        if !urls.isEmpty { onDropFiles?(Array(urls.prefix(128))); return true }
        if let text = board.string(forType: .string), !text.isEmpty {
            if let url = URL(string: text), url.isFileURL { onDropFiles?([url]) }
            else { onDropText?(text) }
            onDropTargeting?(false)
            return true
        }
        onDropTargeting?(false)
        return false
    }
    override func concludeDragOperation(_ sender: NSDraggingInfo?) { onDropTargeting?(false) }
    override func draggingEnded(_ sender: NSDraggingInfo) { onDropTargeting?(false) }
    override func accessibilityPerformPress() -> Bool {
        if !compact {
            interaction.beginTouch(at: CGPoint(x: 100, y: 65), in: CGSize(width: 200, height: 200))
            interaction.endTouch()
        }
        onPress?()
        onRelease?()
        needsDisplay = true
        return true
    }

    private func rigPoint(_ point: CGPoint) -> CGPoint {
        let side = min(bounds.width, bounds.height)
        guard side > 0 else { return .zero }
        return CGPoint(x: (point.x - (bounds.width - side) / 2) * 200 / side,
                       y: (point.y - (bounds.height - side) / 2) * 200 / side)
    }
    private func track(_ event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let normalized = CGPoint(x: (p.x / max(1, bounds.width) - 0.5) * 2, y: (p.y / max(1, bounds.height) - 0.4) * 2)
        interaction.look(at: normalized)
        needsDisplay = true
    }
    private func cancelTouch() {
        let wasTouching = interaction.isTouching
        interaction.endTouch()
        if wasTouching { onRelease?() }
        needsDisplay = true
    }

    func configureLoop() {
        let visible = window != nil && window!.isVisible && !isHiddenOrHasHiddenAncestor && !sleeping && window!.occlusionState.contains(.visible)
        if UIReview.isEnabled {
            interaction.nativeDebug["attached"] = window != nil
            interaction.nativeDebug["windowVisible"] = window?.isVisible ?? false
            interaction.nativeDebug["occlusion"] = window?.occlusionState.rawValue ?? 0
            interaction.nativeDebug["hidden"] = isHiddenOrHasHiddenAncestor
            interaction.nativeDebug["width"] = bounds.width
            interaction.nativeDebug["height"] = bounds.height
        }
        // A low-cost loop also releases a press if macOS routes mouseUp outside the panel.
        let interactive = interaction.isHovering || interaction.isTouching || interaction.offering
        let fps: Double
        if reducedMotion { fps = interactive ? 20 : 8 }
        else if interactive { fps = 60 }
        else { fps = compact ? 12 : 24 }
        let interval: TimeInterval = 1.0 / fps
        guard visible else { timer?.invalidate(); timer = nil; loopInterval = 0; return }
        if timer != nil && abs(loopInterval - interval) < 0.0001 { return }
        timer?.invalidate()
        loopInterval = interval
        let next = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.step() }
        }
        next.tolerance = interactive ? 0.002 : 0.015
        RunLoop.main.add(next, forMode: .common)
        timer = next
    }

    private func step() {
        if UIReview.isEnabled { interaction.nativeDebug["steps"] = (interaction.nativeDebug["steps"] as? Int ?? 0) + 1 }
        if interaction.isTouching && NSEvent.pressedMouseButtons & 1 == 0 { cancelTouch() }
        // Normalized look-at uses ONLY pointer coordinates near the visible island, not screen contents.
        if (!UIReview.isEnabled || UIReview.acceptsInteraction), !interaction.isTouching, let window {
            let p = convert(window.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)
            if UIReview.isEnabled {
                interaction.nativeDebug["pointerX"] = p.x
                interaction.nativeDebug["pointerY"] = p.y
                let rr = window.convertToScreen(convert(bounds, to: nil))
                interaction.nativeDebug["screenRect"] = NSStringFromRect(rr)
            }
            let near = bounds.insetBy(dx: compact ? -65 : -160, dy: compact ? -45 : -120).contains(p)
            if near {
                interaction.look(at: CGPoint(x: (p.x - bounds.midX) / max(30, bounds.width * 0.9), y: (p.y - bounds.midY) / max(35, bounds.height)))
            } else if !interaction.isHovering { interaction.look(at: .zero) }
        }
        if lastRevision != interaction.revision { idleFrames = 0; lastRevision = interaction.revision }
        if playing || interaction.isTouching || interaction.isHovering || interaction.offering || idleFrames < 45 {
            needsDisplay = true
            if !playing { idleFrames += 1 } else { idleFrames = 0 }
        }
        if interaction.isHovering || interaction.isTouching || interaction.offering { idleFrames = 0 }
        configureLoop()
    }

    override func draw(_ dirtyRect: NSRect) {
        if UIReview.isEnabled { interaction.nativeDebug["draws"] = (interaction.nativeDebug["draws"] as? Int ?? 0) + 1 }
        guard rendersCat, let animation, let context = NSGraphicsContext.current?.cgContext else { return }
        let t = PetInteractionController.now
        let frame = interaction.sample(at: t, reducedMotion: reducedMotion, idleMotion: playing && !reducedMotion)
        GongzhuOriginalRig.draw(in: context, bounds: bounds, frame: frame, animation: animation, pose: pose, time: t - animationStarted, playing: playing && !reducedMotion, compact: compact)
        interaction.recordDraw(at: PetInteractionController.now)
    }
    func tearDown() {
        timer?.invalidate(); timer = nil
        cancelTouch()
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
        observers.removeAll()
    }
    deinit { timer?.invalidate() }
}

struct PetLiveCaption: View {
    @ObservedObject var interaction: PetInteractionController
    let fallback: String
    let reducedMotion: Bool
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.12)) { _ in
            Text(interaction.sample(at: PetInteractionController.now, reducedMotion: reducedMotion).caption ?? fallback)
                .contentTransition(.opacity)
        }
        .allowsHitTesting(false)
    }
}
