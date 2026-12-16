import AppKit
import Combine
import SwiftUI

enum IslandPage: String, CaseIterable, Identifiable {
    case cat, music, tools, manus, focus, today
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .cat: return "pawprint.fill"
        case .music: return "music.note"
        case .tools: return "tray.full.fill"
        case .manus: return "sparkles"
        case .focus: return "calendar.badge.clock"
        case .today: return "book.closed.fill"
        }
    }
    var title: String {
        switch self {
        case .cat: return "公主"
        case .music: return "音乐"
        case .tools: return "工具"
        case .manus: return "Manus"
        case .focus: return "专注与日程"
        case .today: return "这一周"
        }
    }
}

enum ToolTab: String, CaseIterable, Identifiable {
    case shelf, clips, note, todo, launch
    var id: String { rawValue }
    var title: String {
        switch self {
        case .shelf: return "暂存"
        case .clips: return "剪贴板"
        case .note: return "速记"
        case .todo: return "待办"
        case .launch: return "启动"
        }
    }
    var symbol: String {
        switch self {
        case .shelf: return "tray.and.arrow.down.fill"
        case .clips: return "doc.on.clipboard.fill"
        case .note: return "note.text"
        case .todo: return "checklist"
        case .launch: return "square.grid.2x2.fill"
        }
    }
}

@MainActor
final class IslandModel: ObservableObject {
    @Published var isExpanded = false
    @Published var topInset: CGFloat = 32
    @Published var scale: CGFloat = 1
    @Published var collapsedSize = CGSize(width: 200, height: 32)
    @Published var expandedSize = CGSize(width: 520, height: 292)
    let interaction = PetInteractionController()
    @Published var rigPose: CatPose = .form(.chill)
    @Published var layeredCat = true
    @Published var animation: PetAnimation?
    @Published var badgeSymbol: String?
    @Published var pokeTick = 0
    @Published var burstSymbol = "heart.fill"
    @Published var toast: IslandToast?
    @Published var page: IslandPage = .cat
    @Published var pageDirection: Double = 1
    @Published var toolDirection: Double = 1
    @Published var toolTab: ToolTab = .shelf
    @Published var notchGap: CGFloat = 185
    @Published var hasNotch = true
    @Published var dropTargeting = false
    @Published var lyric: String?
    var debugFreeze = false
    /// The cat is out on the desktop (DesktopPetController); the island keeps her spot.
    @Published var catOut = false
    let launchDate = Date()

    /// Expanded panel is one fixed size. While collapsed, live activities (drop,
    /// notification banner, lyric strip) extend a fixed-height strip under the notch.
    var toastSize: CGSize {
        guard let toast else { return collapsedSize }
        let hud = toast.progress != nil
        let width = collapsedSize.width  // same width as the collapsed island
        let extra: CGFloat
        if hud { extra = 40 }
        else if let body = toast.body, !body.isEmpty {
            // Text column = shell width - 20 side inset - 30 icon - 9 gap.
            let textWidth = max(60, collapsedSize.width - 59 * scale)
            let font = NSFont.systemFont(ofSize: 11 * scale)
            let h = (body as NSString).boundingRect(with: CGSize(width: textWidth, height: 200),
                                                    options: [.usesLineFragmentOrigin], attributes: [.font: font]).height
            extra = h > font.pointSize * 1.6 ? 64 : 52
        } else { extra = 46 }
        return CGSize(width: width, height: collapsedSize.height + (extra * scale).rounded())
    }
    var lyricSize: CGSize {
        CGSize(width: collapsedSize.width, height: collapsedSize.height + (26 * scale).rounded())
    }
    var dropSize: CGSize {
        CGSize(width: collapsedSize.width, height: collapsedSize.height + (64 * scale).rounded())
    }
    var currentSize: CGSize {
        if isExpanded { return expandedSize }
        if dropTargeting { return dropSize }
        if toast != nil { return toastSize }
        if lyric != nil { return lyricSize }
        return collapsedSize
    }

}

/// Everything the island can show, bundled so the view tree stays readable.
@MainActor
struct MeowEnv {
    let settings: SettingsStore
    let assets: AssetStore
    let pet: PetController
    let companion: CompanionStore
    let system: SystemMonitor
    let media: MediaMonitor
    let calendar: CalendarStore
    let notifications: NotificationWatcher
    let tools: ToolsStore
    let manus: ManusStore
    let brain: CatBrain
    let activity: ActivityCenter
    let voice: VoiceController
    let attention: AttentionCenter
    let notificationActions: NotificationActions
    let deliveries: DeliveryStore
}

struct IslandActions {
    let expand: () -> Void
    let collapse: () -> Void
    let setPage: (IslandPage) -> Void
    let setToolTab: (ToolTab) -> Void
    let openSettings: () -> Void
    let open: (URL) -> Void
    let dropFiles: ([URL]) -> Void
    let dropText: (String) -> Void
    let setDropTargeting: (Bool) -> Void
    let tapToast: () -> Void
    let petCat: () -> Void
    let holdOpen: (Bool) -> Void
}

final class IslandPanel: NSPanel {
    var allowsKey = false
    override var canBecomeKey: Bool { allowsKey }
    override var canBecomeMain: Bool { false }
}

final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

extension NSScreen {
    var displayID: Int {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.intValue ?? 0
    }
}

/// The panel keeps a fixed size large enough for the expanded island; SwiftUI animates the shape inside.
/// Mouse events are only accepted inside the visible island; everywhere else clicks pass through.
@MainActor
final class IslandWindowController: NSObject {
    private let panel: IslandPanel
    let model = IslandModel()
    private let env: MeowEnv
    private var settings: SettingsStore { env.settings }
    private let openSettings: () -> Void
    private var settingsVisible = false

    private var toastWork: DispatchWorkItem?
    private var toastQueue: [IslandToast] = []
    private let shadowMargin: CGFloat = 40
    private var screenFrame: NSRect = .zero
    private var hoverTimer: Timer?
    private var pointerInside = false
    private var sticky = false
    /// Opened by the global shortcut: stays open while the pointer is away, closes on an outside click.
    private var summoned = false
    private var notifyBurst: [String: (count: Int, at: Date)] = [:]
    var settingsStore: SettingsStore { env.settings }
    private var monitors: [Any] = []
    private var cancellables = Set<AnyCancellable>()
    private var animationCache: [String: PetAnimation] = [:]
    private var loadingKey: String?
    private var dragTimer: Timer?
    private var dragCountAtDown = NSPasteboard(name: .drag).changeCount
    private var fileDragActive = false
    private var surfaceSettle: DispatchWorkItem?
    private var touchingCat = false
    private var dragEpoch = 0
    private var previewProbe: Timer?
    private var screenSaverActive = false

    init(env: MeowEnv, openSettings: @escaping () -> Void) {
        self.env = env
        self.openSettings = openSettings
        panel = IslandPanel(
            contentRect: NSRect(x: 0, y: 0, width: 720, height: 340),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        super.init()

        panel.isFloatingPanel = true
        // Mission Control (three-finger swipe up) hides .statusBar..assistive-tech windows for a
        // few frames while it animates, which read as a flash. 2000 stays put; the lock screen
        // (shielding level) still covers it, and the screen saver hides it explicitly below.
        panel.level = NSWindow.Level(rawValue: 2000)
        let dnc = DistributedNotificationCenter.default()
        for (name, on) in [("com.apple.screensaver.didstart", true), ("com.apple.screensaver.didstop", false)] {
            dnc.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.screenSaverActive = on
                    self.applyBehavior()
                }
            }
        }
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.acceptsMouseMovedEvents = true
        panel.ignoresMouseEvents = true

        let actions = IslandActions(
            expand: { [weak self] in self?.setExpanded(true) },
            collapse: { [weak self] in self?.setExpanded(false) },
            setPage: { [weak self] page in
                guard let self else { return }
                let order = IslandPage.allCases
                self.model.pageDirection = (order.firstIndex(of: page) ?? 0) >= (order.firstIndex(of: self.model.page) ?? 0) ? 1 : -1
                withAnimation(self.settings.motion == .still || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? IslandMotionTokens.reducedFade : IslandMotionTokens.standard) { self.model.page = page }
            },
            setToolTab: { [weak self] tab in
                guard let self else { return }
                let order = ToolTab.allCases
                self.model.toolDirection = (order.firstIndex(of: tab) ?? 0) >= (order.firstIndex(of: self.model.toolTab) ?? 0) ? 1 : -1
                withAnimation(self.settings.motion == .still || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? IslandMotionTokens.reducedFade : .spring(response: 0.26, dampingFraction: 0.92)) { self.model.toolTab = tab }
            },
            openSettings: { [weak self] in
                self?.setExpanded(false)
                self?.openSettings()
            },
            open: { [weak self] url in
                self?.setExpanded(false)
                NSWorkspace.shared.open(url)
            },
            dropFiles: { [weak self] urls in self?.receiveFiles(urls) },
            dropText: { [weak self] text in self?.receiveText(text) },
            setDropTargeting: { [weak self] targeting in self?.setDropTargeting(targeting) },
            tapToast: { [weak self] in self?.tapToast() },
            petCat: { [weak self] in self?.petCat() },
            holdOpen: { [weak self] hold in
                guard let self else { return }
                self.sticky = hold
                if !hold { self.updatePointer(force: true) }
            }
        )
        let hosting = FirstMouseHostingView(rootView: NoirIslandView(model: model, env: env, actions: actions))
        hosting.sizingOptions = []
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor
        hosting.layer?.isOpaque = false
        panel.contentView = hosting

        bind()
        applyBehavior()
        layout()
        installMonitors()
        configureDesktopPet()

        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    // MARK: Pointer handling

    private func installMonitors() {
        guard !UIReview.isEnabled else { return }
        let moveEvents: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .leftMouseUp]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: moveEvents, handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.releaseIfNeeded(); self?.updatePointer() }
        }) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: moveEvents, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.releaseIfNeeded(); self?.updatePointer() }
            return event
        }) { monitors.append(local) }
        if let clicks = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.dragCountAtDown = NSPasteboard(name: .drag).changeCount
                guard !self.sticky || self.summoned else { return }
                self.setExpanded(false)
            }
        }) { monitors.append(clicks) }

        // Drags from Finder do not always reach global monitors, so poll cheaply while a button is held.
        let timer = Timer(timeInterval: 0.08, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.releaseIfNeeded(); self?.pollDrag() }
        }
        timer.tolerance = 0.02
        RunLoop.main.add(timer, forMode: .common)
        dragTimer = timer
        if let escape = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            if event.keyCode == 53 {
                MainActor.assumeIsolated {
                    self?.cancelInteractions()
                    self?.setExpanded(false)
                }
                return nil
            }
            return event
        }) { monitors.append(escape) }
    }

    private func pollDrag() {
        guard !settingsVisible, !settings.islandHidden else { return }
        let pressed = NSEvent.pressedMouseButtons & 1 == 1
        if !pressed {
            if fileDragActive {
                fileDragActive = false
                dragEpoch += 1
                let epoch = dragEpoch
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                    MainActor.assumeIsolated {
                        guard let self, !self.fileDragActive, self.dragEpoch == epoch else { return }
                        if self.model.dropTargeting { self.setDropTargeting(false) }
                        self.updatePointer()
                    }
                }
            }
            return
        }
        let board = NSPasteboard(name: .drag)
        if !fileDragActive, board.changeCount != dragCountAtDown,
           board.types?.contains(where: { $0 == .fileURL || $0 == .string }) == true {
            fileDragActive = true
            dragEpoch += 1
        }
        if fileDragActive { updatePointer() }
    }

    private func currentRect() -> NSRect {
        let size = model.currentSize
        return NSRect(x: screenFrame.midX - size.width / 2, y: screenFrame.maxY - size.height, width: size.width, height: size.height)
    }

    /// Match the visible bottom-rounded shell, including click-through corners.
    private func containsPointer(_ location: CGPoint) -> Bool {
        let r = currentRect()
        // Generous slop when collapsed: include the very top pixel row (NSRect excludes maxY)
        // and a few points around the small shell, so a quick flick to the notch always registers.
        let side: CGFloat = model.isExpanded ? 2 : 14
        let below: CGFloat = model.isExpanded ? 0 : 8
        let hit = NSRect(x: r.minX - side, y: r.minY - below, width: r.width + side * 2, height: r.height + below + 4)
        guard hit.contains(location) else { return false }
        if !model.isExpanded { return true }
        let radius: CGFloat = model.isExpanded ? 30 * model.scale : min(12 * model.scale, model.topInset / 2)
        if location.y < r.minY + radius {
            if location.x < r.minX + radius { return hypot(location.x - r.minX - radius, location.y - r.minY - radius) <= radius }
            if location.x > r.maxX - radius { return hypot(location.x - r.maxX + radius, location.y - r.minY - radius) <= radius }
        }
        return true
    }

    private func releaseIfNeeded() {
        if model.interaction.isTouching && NSEvent.pressedMouseButtons & 1 == 0 { model.interaction.endTouch() }
        if touchingCat && !model.interaction.isTouching {
            touchingCat = false
            updatePointer(force: true)
        }
    }

    private func updatePointer(force: Bool = false) {
        if settingsVisible || (UIReview.isEnabled && !UIReview.acceptsInteraction) { panel.ignoresMouseEvents = true; return }
        guard panel.isVisible else { return }
        let inside = containsPointer(NSEvent.mouseLocation) && !DesktopPetController.shared.isCarrying
        // Never cut off a captured press when the pointer crosses the shell.
        panel.ignoresMouseEvents = !inside && !model.interaction.isTouching && !fileDragActive
        if fileDragActive && inside {
            hoverTimer?.invalidate()
            if !model.dropTargeting { setDropTargeting(true) }
        } else if model.dropTargeting && !inside { setDropTargeting(false) }
        guard force || inside != pointerInside else { return }
        pointerInside = inside
        hoverTimer?.invalidate()
        if inside {
            guard !fileDragActive, !model.isExpanded else { return }
            hoverTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.setExpanded(true) }
            }
        } else {
            guard model.isExpanded, !sticky, !model.interaction.isTouching, !panel.isKeyWindow else { return }
            hoverTimer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, !self.pointerInside, !self.sticky, !self.model.interaction.isTouching, !self.panel.isKeyWindow else { return }
                    self.setExpanded(false)
                }
            }
        }
    }

    private func cancelInteractions() {
        model.interaction.cancel()
        touchingCat = false
        fileDragActive = false
        model.dropTargeting = false
        dragEpoch += 1
        hoverTimer?.invalidate()
    }

    func stop() {
        cancelInteractions()
        previewProbe?.invalidate(); previewProbe = nil
        dragTimer?.invalidate(); dragTimer = nil
        surfaceSettle?.cancel(); toastWork?.cancel()
        for monitor in monitors { NSEvent.removeMonitor(monitor) }
        monitors.removeAll()
        NotificationCenter.default.removeObserver(self)
        cancellables.removeAll()
        panel.orderOut(nil)
    }

    func setExpanded(_ expanded: Bool, sticky: Bool = false) {
        guard !expanded || !settingsVisible else { return }
        hoverTimer?.invalidate()
        self.sticky = expanded && sticky
        if !expanded { summoned = false }
        guard model.isExpanded != expanded else { return }
        if expanded {
            restoreSurfaceExtent()
            toastWork?.cancel()
            if model.toast != nil { model.toast = nil }
            // Opening the island always lands on the home page; only explicit routes
            // (dropped text, tapping a Manus banner…) set another page right before expanding.
        }
        panel.allowsKey = expanded
        if !expanded, panel.isKeyWindow { panel.resignKey() }
        model.isExpanded = expanded
        if !expanded { model.interaction.cancel(); touchingCat = false }
        if !expanded { settleSurfaceExtent() }
        if !expanded {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    // Back to home for next time, once the collapse has finished (invisible switch).
                    if !self.model.isExpanded, self.model.page != .cat {
                        var quiet = Transaction(); quiet.disablesAnimations = true
                        withTransaction(quiet) { self.model.page = .cat }
                    }
                    self.drainQueue()
                }
            }
        }
        updatePointer()
    }

    func setSettingsVisible(_ visible: Bool) {
        settingsVisible = visible
        hoverTimer?.invalidate()
        if visible {
            cancelInteractions()
            sticky = false
            pointerInside = false
            fileDragActive = false
            toastWork?.cancel()
            model.toast = nil
            model.lyric = nil
            model.dropTargeting = false
            setExpanded(false)
            panel.ignoresMouseEvents = true
            settleSurfaceExtent()
        } else {
            updatePointer()
            drainQueue()
        }
    }

    func quietBegan() {
        toastQueue.removeAll { $0.priority < 3 }
        if let toast = model.toast, toast.priority < 3 {
            toastWork?.cancel()
            model.toast = nil
            settleSurfaceExtent()
        }
    }

    private func petCat() {
        // The native input view has already begun the local gesture. Sound is
        // rate-limited to this press; no AI task is submitted for a mouse stroke.
        touchingCat = model.interaction.isTouching
        if !UIReview.isEnabled && env.attention.allowsSpeech && model.interaction.touchRegion == .head { env.voice.playPurr() }
    }

    private func restoreSurfaceExtent() {
        surfaceSettle?.cancel()
        setSurfaceExtent(full: true)
    }

    private func settleSurfaceExtent() {
        surfaceSettle?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.model.isExpanded else { return }
                self.setSurfaceExtent(full: false)
                self.panel.contentView?.needsDisplay = true
                self.panel.displayIfNeeded()
            }
        }
        surfaceSettle = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.52, execute: work)
    }

    private func setSurfaceExtent(full: Bool) {
        guard screenFrame.width > 0 else { return }
        let width = model.expandedSize.width + shadowMargin * 2
        let hasBody = model.currentSize.height > model.topInset + 1
        let height = full ? model.expandedSize.height + shadowMargin : model.currentSize.height + (hasBody ? shadowMargin : 0)
        let frame = NSRect(x: (screenFrame.midX - width / 2).rounded(), y: screenFrame.maxY - height, width: width, height: height)
        if frame != panel.frame { panel.setFrame(frame, display: true) }
    }

    // MARK: Drop

    private func setDropTargeting(_ targeting: Bool) {
        guard model.dropTargeting != targeting, !model.debugFreeze else { return }
        if targeting {
            fileDragActive = true
            dragEpoch += 1
            hoverTimer?.invalidate()
        }
        model.dropTargeting = targeting
        model.interaction.setOffering(targeting)
        if targeting { surfaceSettle?.cancel(); setSurfaceExtent(full: model.isExpanded) }
        if !targeting { settleSurfaceExtent() }
        updatePointer()
    }

    private func receiveFiles(_ urls: [URL]) {
        fileDragActive = false
        dragEpoch += 1
        setDropTargeting(false)
        let accepted = env.tools.addToShelf(urls)
        if accepted > 0 { model.interaction.catchFiles(accepted) }
        else {
            showToast(IslandToast(symbol: "tray", text: urls.isEmpty ? "没有读取到文件，请再拖一次" : "文件已在暂存托盘中", state: nil, duration: 2, kind: "shelf-unchanged"))
        }
    }

    private func receiveText(_ text: String) {
        fileDragActive = false
        setDropTargeting(false)
        env.brain.droppedText = text
        model.page = .manus
        setExpanded(true, sticky: true)
    }

    /// Global shortcut: open the home page with the cursor in the input; press again to close.
    func summon() {
        guard !settingsVisible, !settings.islandHidden else { return }
        if model.isExpanded && summoned { setExpanded(false); return }
        model.page = .cat
        setExpanded(true, sticky: true)
        summoned = true
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKey()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            NotificationCenter.default.post(name: .meowFocusHomeInput, object: nil)
        }
    }

    /// Several notifications from one app in a burst become one banner: "微信 · 3 条新消息".
    private func mergeNotification(_ toast: IslandToast) -> IslandToast {
        guard let kind = toast.kind, kind.hasPrefix("notification-"), let app = toast.sourceApp else { return toast }
        let appKind = "notification-app-\(app)"
        let showing = model.toast?.kind == appKind || toastQueue.contains { $0.kind == appKind }
        let now = Date()
        var count = 1
        if showing, let last = notifyBurst[app], now.timeIntervalSince(last.at) < 15 { count = last.count + 1 }
        notifyBurst[app] = (count, now)
        guard count > 1 else {
            var single = toast
            single.kind = appKind
            return single
        }
        let sender = toast.text.hasPrefix("\(app) · ") ? String(toast.text.dropFirst(app.count + 3)) : ""
        let latest = [sender, toast.body ?? ""].filter { !$0.isEmpty }.joined(separator: "：")
        return IslandToast(symbol: toast.symbol, text: "\(app) · \(count) 条新消息", state: toast.state,
                           duration: toast.duration, priority: toast.priority, url: toast.url, kind: appKind,
                           progress: nil, icon: toast.icon, tint: toast.tint, detail: toast.detail,
                           body: latest.isEmpty ? nil : latest, sourceApp: app)
    }

    // MARK: Toasts

    func showToast(_ incoming: IslandToast) {
        guard !settings.islandHidden else { return }
        let toast = mergeNotification(incoming)
        guard env.attention.shouldDeliver(priority: toast.priority, kind: toast.kind) else {
            if let kind = toast.kind, kind.hasPrefix("notification-") || kind.hasPrefix("badge-") || kind.hasPrefix("delivery-") {
                env.attention.recordDeferred(app: toast.sourceApp ?? "喵岛", kind: kind)
            }
            return
        }
        if model.isExpanded || settingsVisible {
            // Volume and battery HUDs are pointless later; everything else waits for the panel to close.
            if toast.progress == nil, toast.kind != "chatter" { enqueue(toast) }
            return
        }
        if let current = model.toast {
            let sameKind = toast.kind != nil && toast.kind == current.kind
            if !sameKind && current.priority > toast.priority {
                enqueue(toast)
                return
            }
            if !sameKind && current.priority == toast.priority && current.progress == nil && toast.progress == nil {
                enqueue(toast)
                return
            }
        }
        present(toast)
    }

    private func enqueue(_ toast: IslandToast) {
        if let kind = toast.kind { toastQueue.removeAll { $0.kind == kind } }
        toastQueue.append(toast)
        toastQueue.sort { $0.priority > $1.priority }
        if toastQueue.count > 5 { toastQueue.removeLast(toastQueue.count - 5) }
    }

    private func present(_ toast: IslandToast) {
        toastWork?.cancel()
        let replacingSameKind = model.toast?.kind != nil && model.toast?.kind == toast.kind
        if replacingSameKind {
            var updated = toast
            updated = IslandToast(symbol: toast.symbol, text: toast.text, state: toast.state, duration: toast.duration, priority: toast.priority,
                                  url: toast.url, kind: toast.kind, progress: toast.progress, icon: toast.icon, tint: toast.tint, detail: toast.detail, body: toast.body,
                                  sourceApp: toast.sourceApp)
            model.toast = updated
        } else {
            model.toast = toast
        }
        surfaceSettle?.cancel()
        setSurfaceExtent(full: model.isExpanded)
        updatePointer()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.model.toast = nil
                self.settleSurfaceExtent()
                self.updatePointer()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                    MainActor.assumeIsolated { self?.drainQueue() }
                }
            }
        }
        toastWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + toast.duration, execute: work)
    }

    private func drainQueue() {
        guard !settingsVisible, !model.isExpanded, model.toast == nil, !toastQueue.isEmpty else { return }
        present(toastQueue.removeFirst())
    }

    private func tapToast() {
        if let toast = model.toast {
            if toast.kind == "manus-wait" || toast.kind?.hasPrefix("delivery-") == true {
                model.toast = nil
                model.page = .manus
                setExpanded(true)
                return
            }
            if let url = toast.url {
                model.toast = nil
                NSWorkspace.shared.open(url)
                return
            }
        }
        setExpanded(true)
    }

    /// Launch arguments used for visual checks.
    private func configureDesktopPet() {
        let desk = DesktopPetController.shared
        desk.env = env
        desk.screenProvider = { [weak self] in self?.targetScreen ?? NSScreen.main }
        desk.homeRect = { [weak self] in
            guard let self else { return .zero }
            let c = self.model.collapsedSize
            return NSRect(x: self.screenFrame.midX - c.width / 2, y: self.screenFrame.maxY - c.height, width: c.width, height: c.height)
        }
        desk.homePoint = { [weak self] in
            guard let self else { return .zero }
            let c = self.model.collapsedSize
            let wing = (c.width - self.model.notchGap) / 2
            return CGPoint(x: self.screenFrame.midX - self.model.notchGap / 2 - wing / 2 + 1, y: self.screenFrame.maxY - c.height / 2)
        }
        desk.onOut = { [weak self] in
            guard let self else { return }
            self.cancelInteractions()
            self.setExpanded(false)
            withAnimation(.easeOut(duration: 0.2)) { self.model.catOut = true }
        }
        desk.onHome = { [weak self] in
            guard let self else { return }
            withAnimation(.spring(response: 0.4, dampingFraction: 0.7)) { self.model.catOut = false }
            self.model.pokeTick += 1
        }
    }

    func applyDebugArguments(_ arguments: [String]) {
        for argument in arguments {
            if UIReview.isEnabled, argument.hasPrefix("--desk=") {
                let scene = String(argument.dropFirst(7))
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { DesktopPetController.shared.preview(scene) }
            }
            if argument.hasPrefix("--page="), let page = IslandPage(rawValue: String(argument.dropFirst(7))) { model.page = page }
            if argument.hasPrefix("--tool="), let tab = ToolTab(rawValue: String(argument.dropFirst(7))) { model.toolTab = tab }
            if argument.hasPrefix("--pose=") {
                let name = String(argument.dropFirst(7))
                let pose: CatPose? = ["sleep": .sleep, "sleepy": .sleepy, "stretch": .stretch, "eat": .eat][name]
                if let pose { env.activity.play(pose, for: 600) }
                else if let state = PetState(rawValue: name) { env.activity.play(.form(state), for: 600) }
            }
        }
        if arguments.contains("--focus") { env.companion.toggleFocus() }
        if arguments.contains("--toast") {
            showToast(IslandToast(symbol: "bubble.left.fill", text: "妈妈 · 晚上回家吃饭吗？", state: .chat, duration: 60, priority: 2,
                                  icon: NSWorkspace.shared.icon(forFile: "/System/Applications/Messages.app"), body: "做了你最爱吃的红烧肉，记得早点回来"))
        }
        if arguments.contains("--toast-burst") {
            let icon = NSWorkspace.shared.icon(forFile: "/System/Applications/Messages.app")
            for (i, line) in ["周末一起去看展吗", "我买好票了", "下午两点门口见"].enumerated() {
                showToast(IslandToast(symbol: "bell.fill", text: "信息 · 小林", state: .chat, duration: 60, priority: 2,
                                      kind: "notification-burst-\(i)", icon: icon, body: line, sourceApp: "信息"))
            }
        }
        if arguments.contains("--toast-music"), let now = env.media.now {
            showToast(IslandToast(symbol: "music.note", text: now.title, state: .chill, duration: 60, priority: 0, kind: "music",
                                  icon: env.media.artwork, body: now.artist.isEmpty ? nil : now.artist))
        }
        if arguments.contains("--hud") {
            showToast(IslandToast(symbol: "speaker.wave.2.fill", text: "音量", state: nil, duration: 60, priority: 0, kind: "volume", progress: 0.62, tint: .white, detail: "62"))
        }
        if arguments.contains("--drop") { model.dropTargeting = true; setSurfaceExtent(full: model.isExpanded); model.interaction.setOffering(true); model.debugFreeze = true }
        if arguments.contains("--lyric") { model.lyric = "风吹过的街道，有你走过的味道"; setSurfaceExtent(full: model.isExpanded); model.debugFreeze = true }
        if UIReview.isEnabled && arguments.contains("--cycle-preview") {
            // QA only: expand / collapse every 1.8 s so transitions can be recorded frame by frame.
            Timer.scheduledTimer(withTimeInterval: 1.8, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { guard let self else { return }; self.setExpanded(!self.model.isExpanded, sticky: true) }
            }
        }
        if UIReview.isEnabled && arguments.contains("--collapse-preview") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
                MainActor.assumeIsolated { self?.setExpanded(false) }
            }
        }
        if UIReview.isEnabled {
            if let probe = arguments.first(where: { $0.hasPrefix("--pet-probe=") }) {
                let path = String(probe.dropFirst(12))
                if path.hasPrefix("/") {
                    let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
                        MainActor.assumeIsolated {
                            guard let self else { return }
                            let rig = self.model.interaction
                            let f = rig.sample(at: PetInteractionController.now, reducedMotion: self.settings.motion == .still)
                            let report: [String: Any] = ["reaction": f.reaction.rawValue,
                                "touching": rig.isTouching, "hovered": rig.isHovering, "offering": rig.offering,
                                "gazeX": f.gaze.x, "gazeY": f.gaze.y, "eyeOpen": f.eyeOpen,
                                "headTilt": f.headTilt, "leftEar": f.leftEar, "rightEar": f.rightEar,
                                "pawLift": f.pawLift, "fileCount": rig.lastFileCount, "shelfCount": self.env.tools.shelf.count,
                                "fileDragActive": self.fileDragActive, "pressed": NSEvent.pressedMouseButtons, "boardCount": NSPasteboard(name: .drag).changeCount,
                                "native": rig.nativeDebug, "revision": rig.revision, "lastDrawLatencyMS": rig.lastDrawLatencyMS,
                                "maxDrawLatencyMS": rig.maxDrawLatencyMS,
                                "width": self.model.currentSize.width, "height": self.model.currentSize.height,
                                "expanded": self.model.isExpanded, "page": self.model.page.rawValue,
                                "pose": self.model.rigPose.resource, "ignoresMouse": self.panel.ignoresMouseEvents]
                            if let data = try? JSONSerialization.data(withJSONObject: report, options: [.sortedKeys]) {
                                try? data.write(to: URL(fileURLWithPath: path), options: .atomic)
                            }
                        }
                    }
                    RunLoop.main.add(timer, forMode: .common)
                    previewProbe = timer
                }
            }
            model.debugFreeze = !UIReview.acceptsInteraction
            if UIReview.variant == "quiet" { env.attention.quiet(for: 30) }
            if UIReview.variant == "focus-paused" { env.companion.focusMinutes = 25; env.companion.toggleFocus(); DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in self?.env.companion.toggleFocus() } }
            if arguments.contains("--page-turn-preview") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                    guard let self else { return }
                    self.model.pageDirection = 1
                    withAnimation(.linear(duration: 1.6)) { self.model.page = .music }
                }
            }
            if arguments.contains("--pet-touch-preview") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { [weak self] in self?.model.pokeTick += 1 }
            }
            if let argument = arguments.first(where: { $0.hasPrefix("--ui-metrics=") }) {
                let path = String(argument.dropFirst(13))
                for delay in [1.2, 2.1] {
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                        MainActor.assumeIsolated {
                            guard let self else { return }
                            let metrics: [String: Any] = ["shapeWidth": self.model.currentSize.width, "shapeHeight": self.model.currentSize.height,
                                "topInset": self.model.topInset, "panelHeight": self.panel.frame.height, "panelWidth": self.panel.frame.width,
                                "expanded": self.model.isExpanded, "page": self.model.page.rawValue]
                            if let data = try? JSONSerialization.data(withJSONObject: metrics, options: [.sortedKeys]) {
                                try? data.write(to: URL(fileURLWithPath: path), options: .atomic)
                            }
                        }
                    }
                }
            }
            fputs("UI preview requested page: \(model.page.rawValue)\n", stderr)
        }
    }

    // MARK: Layout

    private var targetScreen: NSScreen? {
        if settings.screenID != 0, let screen = NSScreen.screens.first(where: { $0.displayID == settings.screenID }) { return screen }
        return NSScreen.screens.first
    }

    @objc private func screensChanged() { cancelInteractions(); layout(); updatePointer(force: true) }

    func layout() {
        guard let screen = targetScreen else { return }
        let scale = settings.size.scale
        var top: CGFloat
        var notchWidth: CGFloat = 0
        if screen.safeAreaInsets.top > 0 {
            top = screen.safeAreaInsets.top
            if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
                notchWidth = max(0, screen.frame.width - left.width - right.width)
            }
        } else {
            top = screen.frame.maxY - screen.visibleFrame.maxY
            if top <= 0 || top > 44 { top = NSStatusBar.system.thickness }
        }

        // Wide enough for an icon plus a short number ("12m", "64") without clipping.
        let wing = (66 * scale).rounded()
        let gap = notchWidth > 0 ? notchWidth.rounded() : (60 * scale).rounded()
        let collapsed = CGSize(width: gap + wing * 2, height: top.rounded())
        if model.notchGap != gap { model.notchGap = gap }
        if model.hasNotch != (notchWidth > 0) { model.hasNotch = notchWidth > 0 }
        // Noir shell: exactly two fixed sizes. 296 = page 14+218 + gap 10 + nav 44 + 10.
        let expanded = CGSize(width: max(540 * scale, notchWidth + 240).rounded(), height: (top + 296 * scale).rounded())
        if model.topInset != top { model.topInset = top }
        if model.scale != scale { model.scale = scale }
        if model.collapsedSize != collapsed { model.collapsedSize = collapsed }
        if model.expandedSize != expanded { model.expandedSize = expanded }

        screenFrame = screen.frame
        setSurfaceExtent(full: model.isExpanded)
        updatePointer(force: true)
    }

    private func applyBehavior() {
        var behavior: NSWindow.CollectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        if settings.showInFullScreen { behavior.insert(.fullScreenAuxiliary) }
        if panel.collectionBehavior != behavior { panel.collectionBehavior = behavior }
        if settings.islandHidden || screenSaverActive {
            cancelInteractions()
            if panel.isVisible { panel.orderOut(nil) }
        } else if !panel.isVisible {
            panel.orderFrontRegardless()
        }
        // Own compositor space: Mission Control's zoom no longer hides the island for a few frames.
        if panel.isVisible, !UIReview.isEnabled { IslandSpace.attach(panel) }
    }

    // MARK: Binding

    private func bind() {
        let pet = env.pet
        pet.$state
            .removeDuplicates()
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] state in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.env.companion.currentState = state
                    self.env.brain.refillLines()
                    guard self.settings.stateToasts, self.env.pet.source != .pinned, self.env.activity.pose == .form(state) else { return }
                    self.showToast(IslandToast(symbol: state.symbol, text: "\(state.shortTitle)时间～\(state.line)", state: state, duration: 2.6, priority: 0, kind: "state"))
                }
            }
            .store(in: &cancellables)

        Publishers.CombineLatest3(env.activity.$pose.removeDuplicates(), settings.$useCustomCat, env.assets.$revision)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] pose, custom, _ in
                MainActor.assumeIsolated { self?.loadAnimation(pose: pose, custom: custom) }
            }
            .store(in: &cancellables)

        settings.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.applyBehavior()
                    self?.layout()
                }
            }
            .store(in: &cancellables)

        // Lyrics strip under the notch, only while nothing else is showing.
        Publishers.CombineLatest(env.media.$tick, settings.$lyricsInIsland)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _, enabled in
                MainActor.assumeIsolated {
                    guard let self, !self.model.debugFreeze else { return }
                    let line = enabled && self.env.media.isPlaying ? self.env.media.currentLyric : nil
                    if self.model.lyric != line {
                        withAnimation(.easeInOut(duration: 0.28)) { self.model.lyric = line }
                        if line != nil { self.surfaceSettle?.cancel(); self.setSurfaceExtent(full: self.model.isExpanded) }
                        if line == nil { self.settleSurfaceExtent() }
                        self.updatePointer()
                    }
                }
            }
            .store(in: &cancellables)
    }

    private func loadAnimation(pose: CatPose, custom: Bool) {
        model.rigPose = pose
        let usesImportedArt = custom && (env.assets.hasBase || env.assets.overrideURL(for: { if case let .form(s) = pose { return s }; return .chill }()) != nil)
        model.layeredCat = !usesImportedArt
        guard let url = env.assets.resolvedURL(for: pose, custom: custom) else {
            model.animation = nil
            return
        }
        let key = "\(url.path)#\(env.assets.revision)"
        let badge = env.assets.badge(for: pose, custom: custom)
        loadingKey = key
        if let cached = animationCache[key] {
            show(cached, badge: badge)
            return
        }
        Task { [weak self] in
            let animation = await Task.detached(priority: .userInitiated) { PetAnimation.load(from: url) }.value
            guard let self, self.loadingKey == key, let animation else { return }
            if self.animationCache.count >= 3 { self.animationCache.removeAll() }
            self.animationCache[key] = animation
            self.show(animation, badge: badge)
        }
    }

    private func show(_ animation: PetAnimation, badge: String?) {
        withAnimation(.spring(response: 0.4, dampingFraction: 0.75)) {
            model.animation = animation
            model.badgeSymbol = animation.isStatic ? badge : nil
        }
    }
}
