import AppKit
import Combine

/// Desktop playground: Gongzhu can be dragged out of the island and lives on the desktop.
/// Every visible cat pixel still comes from the original art (GongzhuOriginalRig);
/// motion (hops, throws, squash, spins) is procedural. No network, no model calls.
enum DeskToy: String, CaseIterable {
    case yarn, feather, laser, fish, box
    var title: String {
        switch self {
        case .yarn: return "毛线球"
        case .feather: return "逗猫棒"
        case .laser: return "激光笔"
        case .fish: return "小鱼干"
        case .box: return "纸箱"
        }
    }
}

@MainActor
final class DesktopPetController: ObservableObject {
    static let shared = DesktopPetController()

    enum Mode { case sit, walk, run, sleep, stretch, yawn, eat, carried, air, dance, crouch, box, dizzy, peek, home, groom, loaf, knead, scratch }
    enum Arrival { case none, peek, eat, box }
    enum Support: Equatable { case floor, window(CGWindowID), free(CGFloat) }
    enum PressTarget { case none, cat, yarn }

    @Published private(set) var isOut = false
    @Published private(set) var isCarrying = false
    @Published private(set) var activeToys: Set<DeskToy> = []
    @Published private(set) var followsCursor = false

    var env: MeowEnv?
    /// Screen rect of the collapsed island and the point where the cat sits in it.
    var homeRect: () -> NSRect = { .zero }
    var homePoint: () -> CGPoint = { .zero }
    var screenProvider: () -> NSScreen? = { NSScreen.main }
    var onOut: (() -> Void)?
    var onHome: (() -> Void)?

    let rig = PetInteractionController()
    private var panel: NSPanel?
    private var stage: DeskStageView?
    private var catView: DeskCatView?
    private var toyViews: [DeskToy: DeskToyView] = [:]
    private var timer: Timer?
    private var screenFrame = CGRect.zero
    private var visible = CGRect.zero
    private var previewFloor: CGFloat?
    private var previewFreeze = false
    private var previewMouse: CGPoint?
    private var floorY: CGFloat { previewFloor ?? visible.minY }

    struct DeskSprite { let image: CGImage; let aspect: CGFloat; let scale: CGFloat }
    /// Pose art of the same cat for desktop interactions (Resources/Characters/Gongzhu/desk).
    private var sprites: [String: DeskSprite] = [:]
    private var spritesRequested = false
    private var spriteOverride: (name: String, until: TimeInterval)?
    /// Looping video-made animations for the desk poses (Resources/.../desk/anim). Decoded
    /// lazily off the main thread; at most `animCacheLimit` actions stay in memory.
    private var animURLs: [String: URL] = [:]
    private var animFrames: [String: DeskArt.Anim] = [:]
    private var animLoading: Set<String> = []
    private var animUse: [String] = []
    private static let animCacheLimit = 5
    private static let animFPS: Double = 12
    private var animKey = ""
    private var animStart: TimeInterval = 0
    private var greetOnLand = false
    private static let spriteScale: [String: CGFloat] = [
        "walk": 0.86, "walk2": 0.86, "run": 0.66, "walkc": 0.9, "runc": 0.7, "heldjoyc": 1.32, "heldkickc": 1.36, "heldscared": 1.32, "held": 1.32, "belly": 0.58, "crouch": 0.7, "bat": 1.02,
        "bliss": 0.98, "surprised": 1.04, "angry": 0.98, "groom": 1.0, "loaf": 0.62, "dizzy": 0.98,
        "jump": 0.7, "love": 1.02, "highfive": 1.0, "curious": 1.02, "knead": 0.9, "scratch": 0.98, "wave": 1.2,
    ]
    private var animations: [String: PetAnimation] = [:]
    private var insets: [ObjectIdentifier: CGFloat] = [:]
    private var loading: Set<String> = []
    private var poseShownAt: TimeInterval = 0
    private var lastPoseKey = ""
    private var aspect: CGFloat = 1.02

    // Body
    private var pos = CGPoint.zero            // feet centre, screen coordinates
    private var vel = CGVector.zero
    private var facing: CGFloat = 1
    private(set) var size: CGFloat = 110
    private var mode: Mode = .sit
    private var modeStart: TimeInterval = 0
    private var modeUntil: TimeInterval = 0
    private var support: Support = .floor
    private var supportMinX: CGFloat = 0
    private var targetX: CGFloat = 0
    private var arrival: Arrival = .none
    private var hopPhase: CGFloat = 0
    /// Gait cycle position in cycles (one cycle = left + right step); drives the walk/run frames.
    private var gaitPhase: CGFloat = 0
    private var hop: CGFloat = 0
    private var tilt: CGFloat = 0
    private var tiltVel: CGFloat = 0
    private var spinRate: CGFloat = 0
    private var squash: CGFloat = 1
    private var squashVel: CGFloat = 0
    private var pendingLaunch: CGVector?
    private var pendingSpin: CGFloat = 0
    private var catchOnApex = false
    private var grab = CGVector(dx: 0, dy: 90)
    private var shake: CGFloat = 0
    /// How fed up she is with being carried: rises with fast drags and long holds, falls with gentle ones.
    private var struggle: CGFloat = 0
    private var carryPhase: CGFloat = 0
    private var lastCarryHeart: TimeInterval = 0
    private var struggleTalk: TimeInterval = 0
    private enum CarryMood { case lifted, happy, struggling, scared }
    private var carryMood: CarryMood = .lifted
    private var energy: CGFloat = 0.9
    private var homeFrom = CGPoint.zero
    private var homeProgress: CGFloat = 0
    private var peekSide: CGFloat = 0
    private var hardLanding = false

    // Pointer
    private var mouse = CGPoint.zero
    private var lastMouse = CGPoint.zero
    private var mouseVel = CGVector.zero
    private var lastMouseMove: TimeInterval = 0
    private var lastTick: TimeInterval = 0
    private var pressAt: CGPoint?
    private var pressTarget: PressTarget = .none
    private var pressDragging = false
    private var pressClicks = 1

    // Touch
    private var strokeEnergy: CGFloat = 0
    private var petting = false
    private var petTime: Double = 0
    private var hoverStill: Double = 0
    private var overTime: Double = 0
    private var nuzzled = false
    private var lastHeart: TimeInterval = 0
    private var lastPurr: TimeInterval = -100
    private var rigRelease: TimeInterval = .infinity
    private var pokes: [TimeInterval] = []
    private var scrollUntil: TimeInterval = 0
    private var scrollTime: Double = 0
    private var scrollCooldown: TimeInterval = 0
    private var startleCooldown: TimeInterval = 0
    private var lookAround: TimeInterval = 0
    private var saidHome = false

    // Toys
    struct Body { var p: CGPoint; var v: CGVector; var angle: CGFloat = 0; var grounded = false; var held = false; var grab = CGVector.zero }
    private var yarn: Body?
    private var fish: Body?
    private var boxX: CGFloat?
    private var boxY: CGFloat = 0
    private var boxRevisit: TimeInterval = 0
    private var bats = 0
    private var batGoal = 5
    private var yarnCooldown: TimeInterval = 0
    private var pounceCooldown: TimeInterval = 0
    private var laserOnCat: Double = 0
    private var toyIdleSince: TimeInterval = 0
    private var featherSway: CGFloat = 0

    // Effects
    struct Particle { var symbol: String; var isText: Bool; var color: NSColor; var p: CGPoint; var v: CGVector; var born: TimeInterval; var life: Double; var size: CGFloat }
    private var particles: [Particle] = []
    private var bubble: (text: String, until: TimeInterval)?
    private var lastZ: TimeInterval = 0
    private var lastNote: TimeInterval = 0
    private var symbolCache: [String: NSImage] = [:]

    // Surfaces (front-to-back), Cocoa screen coordinates
    private var windows: [(id: CGWindowID, rect: CGRect)] = []
    private var windowsAt: TimeInterval = 0

    nonisolated static var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    private var reduced: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || env?.settings.motion == .still
    }
    private var name: String { env?.settings.displayName ?? "公主" }
    private var artWidth: CGFloat { size * aspect }
    private var bottomMargin: CGFloat { size * 0.3 }

    private init() {
        let saved = MeowDefaults.shared.double(forKey: "desk.size")
        if saved >= 60 { size = CGFloat(saved) }
    }

    // MARK: - Entry points

    /// Called by the island when the cat is pulled out of it. Returns true when a carry has begun.
    @discardableResult
    func beginCarry(at point: CGPoint) -> Bool {
        bringOut()
        startCarry(grab: CGVector(dx: 0, dy: size * 0.84))
        pos = CGPoint(x: point.x - grab.dx, y: point.y - grab.dy)
        mouse = point; lastMouse = point
        return true
    }

    /// Menu entry: hop out of the island and drop onto the desktop.
    func comeOut() {
        guard !isOut else { return }
        bringOut()
        let home = homePoint()
        pos = CGPoint(x: home.x, y: homeRect().minY - size * 0.95)
        vel = CGVector(dx: CGFloat.random(in: -280...280), dy: 260)
        enter(.air)
        spinRate = 0
        greetOnLand = true
        say(["出来玩咯！", "我来啦～", "桌面是我的了"].randomElement()!)
        emit("sparkle", color: .white, count: 4)
    }

    func callHome() {
        guard isOut, mode != .home else { return }
        goHome()
    }

    func cheer(_ text: String) {
        guard isOut, isGrounded else { return }
        if mode == .sleep { wake(say: false) }
        launch(CGVector(dx: 0, dy: 560), spin: 0)
        say(text)
        emit("sparkle", color: NSColor(calibratedRed: 1, green: 0.9, blue: 0.6, alpha: 1), count: 6)
    }

    func toggleToy(_ toy: DeskToy) {
        if activeToys.contains(toy) { removeToy(toy); return }
        guard isOut else { return }
        let t = Self.now
        activeToys.insert(toy)
        toyIdleSince = t
        switch toy {
        case .yarn:
            let x = clampFloorX(pos.x + facing * CGFloat.random(in: 140...260))
            yarn = Body(p: CGPoint(x: x, y: pos.y + size * 1.4), v: CGVector(dx: 0, dy: 0))
            say("毛线球！")
        case .fish:
            let x = clampFloorX(pos.x + CGFloat.random(in: -260...260))
            fish = Body(p: CGPoint(x: x, y: screenFrame.maxY - 60), v: .zero)
            say("我闻到小鱼干了")
        case .box:
            var x = clampFloorX(pos.x + CGFloat.random(in: 220...420) * (Bool.random() ? 1 : -1))
            if abs(x - pos.x) < 160 { x = clampFloorX(pos.x - facing * 300) }
            boxX = x; boxY = groundY; boxRevisit = 0
        case .laser:
            removeToy(.feather)
            say("红点点！")
        case .feather:
            removeToy(.laser)
            say("羽毛！")
        }
        layoutToys()
    }

    func clearToys() { for toy in activeToys { removeToy(toy) } }

    func toggleFollow() {
        followsCursor.toggle()
        if followsCursor { say("等等我～") }
    }

    func setSize(_ value: CGFloat) {
        size = value
        MeowDefaults.shared.set(Double(value), forKey: "desk.size")
        layoutCat()
    }

    func stop() {
        timer?.invalidate(); timer = nil
        panel?.orderOut(nil)
        isOut = false; isCarrying = false
    }

    // MARK: - Lifecycle

    private func bringOut() {
        guard !isOut else { return }
        let screen = screenProvider() ?? NSScreen.main ?? NSScreen.screens[0]
        screenFrame = screen.frame
        visible = screen.visibleFrame
        mouse = UIReview.isEnabled ? .zero : NSEvent.mouseLocation
        lastMouse = mouse; mouseVel = .zero
        if panel == nil {
            let p = NSPanel(contentRect: screenFrame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.level = .floating
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = false
            p.ignoresMouseEvents = true
            p.hidesOnDeactivate = false
            p.isReleasedWhenClosed = false
            p.becomesKeyOnlyIfNeeded = true
            p.acceptsMouseMovedEvents = true
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            let s = DeskStageView(frame: CGRect(origin: .zero, size: screenFrame.size))
            s.pet = self
            p.contentView = s
            let cat = DeskCatView(frame: .zero)
            cat.pet = self
            for toy in [DeskToy.box, .fish] { let v = DeskToyView(kind: toy); v.pet = self; v.isHidden = true; s.addSubview(v); toyViews[toy] = v }
            s.addSubview(cat)
            for toy in [DeskToy.yarn, .laser, .feather] { let v = DeskToyView(kind: toy); v.pet = self; v.isHidden = true; s.addSubview(v); toyViews[toy] = v }
            panel = p; stage = s; catView = cat
        }
        panel?.setFrame(screenFrame, display: false)
        stage?.frame = CGRect(origin: .zero, size: screenFrame.size)
        requestLoad(.base)
        loadSprites()
        isOut = true
        energy = 0.9
        support = .floor
        mode = .sit
        modeUntil = Self.now + 2
        refreshWindows(force: true)
        panel?.orderFrontRegardless()
        onOut?()
        lastTick = Self.now
        let next = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        next.tolerance = 0.003
        RunLoop.main.add(next, forMode: .common)
        timer = next
    }

    private func finishHome() {
        timer?.invalidate(); timer = nil
        for toy in activeToys { removeToy(toy) }
        particles.removeAll(); bubble = nil
        followsCursor = false
        isCarrying = false
        rig.cancel()
        panel?.orderOut(nil)
        isOut = false
        previewFreeze = false; previewFloor = nil; previewMouse = nil
        onHome?()
    }

    // MARK: - Assets

    private var currentPose: CatPose {
        switch mode {
        case .sleep: return .sleep
        case .stretch: return .stretch
        case .yawn: return .sleepy
        case .eat: return .eat
        case .dance: return .form(.chill)
        case .sit, .box, .peek:
            return .base
        default: return .base
        }
    }

    private func animation(for pose: CatPose) -> (PetAnimation, CatPose)? {
        if let a = animations[pose.resource] { return (a, pose) }
        requestLoad(pose)
        if let a = animations[CatPose.base.resource] { return (a, .base) }
        return nil
    }

    private func requestLoad(_ pose: CatPose) {
        let key = pose.resource
        guard animations[key] == nil, !loading.contains(key), let env else { return }
        guard let url = env.assets.resolvedURL(for: pose, custom: env.settings.useCustomCat) else { return }
        loading.insert(key)
        Task { [weak self] in
            let loaded = await Task.detached(priority: .userInitiated) { PetAnimation.load(from: url) }.value
            guard let self else { return }
            self.loading.remove(key)
            guard let loaded else { return }
            if self.animations.count >= 5 {
                self.animations = self.animations.filter { $0.key == CatPose.base.resource }
            }
            self.animations[key] = loaded
            self.insets[ObjectIdentifier(loaded)] = DeskArt.bottomInset(loaded.frames[0])
        }
    }

    private var spritesEnabled: Bool {
        guard let env else { return true }
        return !(env.settings.useCustomCat && env.assets.hasBase)
    }

    private func loadSprites() {
        guard !spritesRequested else { return }
        spritesRequested = true
        let urls = Bundle.main.urls(forResourcesWithExtension: "png", subdirectory: "Characters/Gongzhu/desk") ?? []
        for url in Bundle.main.urls(forResourcesWithExtension: "png", subdirectory: "Characters/Gongzhu/desk/anim") ?? [] {
            animURLs[url.deletingPathExtension().lastPathComponent] = url
        }
        for fam in ["walk", "held", "heldjoy"] { _ = anim(fam) }
        Task { [weak self] in
            let loaded: [(String, CGImage)] = await Task.detached(priority: .userInitiated) {
                urls.compactMap { url -> (String, CGImage)? in
                    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                          let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
                    let name = url.deletingPathExtension().lastPathComponent
                    return (name, name.contains("c-") ? image : DeskArt.cropToAlpha(image))
                }
            }.value
            guard let self else { return }
            for (name, image) in loaded {
                let family = name.components(separatedBy: "-").first ?? name
                self.sprites[name] = DeskSprite(image: image, aspect: CGFloat(image.width) / CGFloat(max(1, image.height)),
                                                scale: Self.spriteScale[name] ?? Self.spriteScale[family] ?? 1)
            }
        }
    }

    /// Show one pose for a moment (pokes, reactions). It overrides the mode's own pose.
    private func flash(_ name: String, _ seconds: Double) {
        // Animated reactions need a moment to read; very short pokes would only show the first frames.
        let s = animURLs[name] != nil ? max(seconds, 1.4) : seconds
        spriteOverride = (name, Self.now + s)
        _ = anim(name)
    }
    /// "walkc-2" -> "walk", "heldjoyc-0" -> "heldjoy", "angry" -> "angry".
    private static func animFamily(_ name: String) -> String {
        if let r = name.range(of: "c-") { return String(name[..<r.lowerBound]) }
        return name
    }
    /// Decoded frames of an action, or nil while it is still loading (callers fall back to the still pose).
    private func anim(_ fam: String) -> DeskArt.Anim? {
        if let a = animFrames[fam] {
            if animUse.last != fam { animUse.removeAll { $0 == fam }; animUse.append(fam) }
            return a
        }
        guard let url = animURLs[fam], !animLoading.contains(fam) else { return nil }
        animLoading.insert(fam)
        Task { [weak self] in
            let decoded = await Task.detached(priority: .userInitiated) { DeskArt.decodeAnim(url, maxSide: 300) }.value
            guard let self else { return }
            self.animLoading.remove(fam)
            guard let decoded else { self.animURLs[fam] = nil; return }
            self.animFrames[fam] = decoded
            self.animUse.removeAll { $0 == fam }
            self.animUse.append(fam)
            while self.animUse.count > Self.animCacheLimit {
                let old = self.animUse.removeFirst()
                self.animFrames[old] = nil
            }
        }
        return nil
    }

    /// Frame of a gait cycle, driven by distance walked so the paws don't skate (one cycle = two steps).
    private func cycleFrame(_ family: String, phase: CGFloat? = nil) -> String? {
        var n = 0
        while sprites["\(family)-\(n)"] != nil { n += 1 }
        guard n >= 2 else { return nil }
        let ph = phase ?? gaitPhase
        let i = Int(floor((ph - floor(ph)) * CGFloat(n))) % n
        return "\(family)-\(i)"
    }

    private var usesGaitFrames: Bool {
        mode == .walk ? sprites["walkc-0"] != nil : (sprites["runc-0"] ?? sprites["walkc-0"]) != nil
    }

    private func spriteName(_ t: TimeInterval) -> String? {
        guard spritesEnabled, !sprites.isEmpty else { return nil }
        func have(_ n: String) -> String? { sprites[n] != nil ? n : nil }
        if let o = spriteOverride, t < o.until, let n = have(o.name) { return n }
        switch mode {
        case .home, .box, .sleep, .eat, .stretch, .yawn, .dance: return nil
        default: break
        }
        if t < scrollUntil { return have("belly") }
        if petting { return have("bliss") }
        switch mode {
        case .walk: return cycleFrame("walkc") ?? have("walk")
        case .run: return cycleFrame("runc") ?? have("run") ?? cycleFrame("walkc") ?? have("walk")
        case .carried:
            switch carryMood {
            case .lifted: return have("held")
            case .happy: return cycleFrame("heldjoyc", phase: carryPhase) ?? have("held")
            case .struggling: return cycleFrame("heldkickc", phase: carryPhase) ?? have("held")
            case .scared: return have("heldscared") ?? cycleFrame("heldkickc", phase: carryPhase) ?? have("held")
            }
        case .crouch: return have("crouch")
        case .air: return have("jump")
        case .dizzy: return have("dizzy")
        case .groom: return have("groom")
        case .loaf: return have("loaf")
        case .knead: return have("knead")
        case .scratch: return have("scratch")
        case .sit, .peek:
            if !activeToys.isDisjoint(with: [.laser, .feather]) { return have("curious") ?? have("crouch") }
            return nil
        default: return nil
        }
    }

    // MARK: - Tick

    private func tick() {
        let t = Self.now
        let dt = CGFloat(min(0.05, max(0.001, t - lastTick)))
        lastTick = t
        guard isOut else { return }
        let buttons = UIReview.isEnabled ? 0 : NSEvent.pressedMouseButtons
        mouse = previewMouse ?? (UIReview.isEnabled ? lastMouse : NSEvent.mouseLocation)
        let delta = CGVector(dx: mouse.x - lastMouse.x, dy: mouse.y - lastMouse.y)
        let k = 1 - exp(-dt * 18)
        mouseVel = CGVector(dx: mouseVel.dx + (delta.dx / dt - mouseVel.dx) * k, dy: mouseVel.dy + (delta.dy / dt - mouseVel.dy) * k)
        if hypot(delta.dx, delta.dy) > 0.5 { lastMouseMove = t }
        lastMouse = mouse
        refreshWindows(force: false)

        if t >= rigRelease { rig.endTouch(); rigRelease = .infinity }

        switch mode {
        case .carried: stepCarried(t, dt, buttons: buttons)
        case .air: stepAir(t, dt)
        case .home: stepHome(t)
        default: stepGround(t, dt)
        }
        stepToys(t, dt, buttons: buttons)
        if !previewFreeze { stepTouch(t, dt, buttons: buttons) }
        stepGaze(t)
        stepSprings(t, dt)
        stepParticles(t, dt)
        energy = max(0, min(1, energy + (mode == .sleep ? 0.02 : -0.0016) * dt))

        if let panel {
            if UIReview.isEnabled && !UIReview.acceptsInteraction { panel.ignoresMouseEvents = true }
            else if buttons == 0 {
                let interactive = catHitRect.contains(mouse) || yarnHit(mouse)
                if panel.ignoresMouseEvents == interactive { panel.ignoresMouseEvents = !interactive }
            }
        }
        layoutCat()
        layoutToys()
    }

    private var isFree: Bool { if case .free = support { return true }; return false }

    private var groundY: CGFloat {
        switch support {
        case .floor: return floorY
        case let .free(y): return y
        case let .window(id): return windowRect(id)?.maxY ?? floorY
        }
    }

    private var isGrounded: Bool { ![.air, .carried, .home].contains(mode) }

    private func enter(_ next: Mode, for seconds: Double? = nil) {
        mode = next
        modeStart = Self.now
        modeUntil = seconds.map { Self.now + $0 } ?? .infinity
    }

    // MARK: Carried

    private func startCarry(grab offset: CGVector) {
        if mode == .sleep { say("哎？我还没睡醒…") }
        if mode == .box { boxRevisit = Self.now + 40 }
        stopPetting()
        grab = offset
        enter(.carried)
        isCarrying = true
        shake = 0
        struggle = mode == .sleep ? 1.2 : 0
        carryMood = .lifted
        carryPhase = 0
        saidHome = false
        rig.beginTouch(at: CGPoint(x: 120, y: 185), in: CGSize(width: 200, height: 200))
        rigRelease = .infinity
        if bubble == nil || Bool.random() { say(["抱起来啦～", "飞咯", "要去哪里呀", "喵？"].randomElement()!) }
    }

    private func stepCarried(_ t: TimeInterval, _ dt: CGFloat, buttons: Int) {
        if !previewFreeze {
            if buttons & 1 == 0 { release(); return }
            pos = CGPoint(x: mouse.x - grab.dx, y: mouse.y - grab.dy)
            vel = mouseVel
        }
        let speed = hypot(mouseVel.dx, mouseVel.dy)
        shake = max(0, shake * CGFloat(exp(-Double(dt) * 0.9)) + (speed > 1600 ? dt * 1.4 : 0))
        if shake > 1.2, t - modeStart > 1 { say("别晃啦，要晕了～") }
        stepCarryMood(t, dt, speed: speed)
        if !isOut || mode != .carried { return }
        if homeZone(mouse) && !saidHome { saidHome = true; say("松手就回小岛啦") }
        if !homeZone(mouse) { saidHome = false }
    }

    private func stepCarryMood(_ t: TimeInterval, _ dt: CGFloat, speed: CGFloat) {
        if previewFreeze { return }
        let held = t - modeStart
        if speed > 1100 { struggle += dt * 1.6 }
        else if speed > 500 { struggle += dt * 0.35 }
        else if speed < 260 { struggle -= dt * 0.45 }
        if held > 5 { struggle += dt * 0.28 }          // carried too long
        struggle = max(0, min(5, struggle))
        let next: CarryMood
        if held < 0.35 { next = .lifted }
        else if shake > 0.75 { next = .scared }
        else if struggle > (carryMood == .struggling ? 0.7 : 1.3) { next = .struggling }   // hysteresis
        else { next = .happy }
        if next != carryMood {
            carryMood = next
            switch next {
            case .struggling: say(["放我下来！", "喵呜——不要！", "我要自己走！"].randomElement()!)
            case .scared: say(["啊啊啊——", "慢点慢点！"].randomElement()!)
            case .happy where held > 1: say(["这样好舒服～", "嘿嘿，再晃晃"].randomElement()!)
            default: break
            }
        }
        switch carryMood {
        case .happy:
            // Gentle sway: legs swing with how the cursor drifts.
            carryPhase += dt * (0.9 + min(1.6, speed / 400))
            if t - lastCarryHeart > 2.2, speed < 420 { lastCarryHeart = t; emit("heart.fill", color: heartColor, count: 1) }
            if held > 3, bubble == nil, Int(held) % 6 == 0 { say(["飞咯～", "要去哪里呀", "视野好高！"].randomElement()!) }
        case .struggling:
            carryPhase += dt * 2.8
            if t - struggleTalk > 2.4, bubble == nil { struggleTalk = t; say(["放开我嘛！", "哼！", "我自己会走的！", "喵！喵！"].randomElement()!) }
            if struggle >= 5, held > 2.5 { wriggleFree(); return }
        case .scared:
            carryPhase += dt * 3.4
        case .lifted:
            break
        }
    }

    /// Fed up: she twists out of your grip and hops down by herself.
    private func wriggleFree() {
        isCarrying = false
        rig.endTouch()
        struggle = 0
        let side: CGFloat = Bool.random() ? 1 : -1
        vel = CGVector(dx: side * 180, dy: 260)
        facing = side
        spinRate = 0
        hardLanding = false
        enter(.air)
        catchOnApex = false
        emit("sparkle", color: .white, count: 2)
        say(["挣脱啦！", "哼，我自己下来", "自由啦～"].randomElement()!)
    }

    private func release() {
        isCarrying = false
        rig.endTouch()
        if homeZone(mouse) { goHome(); return }
        var v = CGVector(dx: mouseVel.dx * 0.85, dy: mouseVel.dy * 0.85)
        let speed = hypot(v.dx, v.dy)
        if speed < 750 && shake < 1.2 {
            // Put down gently: she stays exactly where she was placed, anywhere on the desktop.
            pos.x = min(visible.maxX - artWidth * 0.3, max(visible.minX + artWidth * 0.3, pos.x))
            pos.y = min(screenFrame.maxY - size * 1.05, max(floorY, pos.y))
            vel = .zero
            spinRate = 0
            land(on: pos.y - floorY < 6 ? .floor : .free(pos.y), impact: 500, t: Self.now)
            if bubble == nil || Bool.random() { say(["就这儿吧", "这里视野不错", "我在这儿玩", "放好啦"].randomElement()!) }
            return
        }
        if speed > 2600 { v = CGVector(dx: v.dx / speed * 2600, dy: v.dy / speed * 2600) }
        vel = v
        if abs(v.dx) > 120 { facing = v.dx > 0 ? 1 : -1 }
        spinRate = reduced ? 0 : max(-720, min(720, -v.dx * 0.12))
        hardLanding = shake > 1.2
        enter(.air)
        catchOnApex = false
        if speed > 900 { say(["哇啊啊——", "飞起来啦！", "喵呜！"].randomElement()!) }
    }

    private func homeZone(_ p: CGPoint) -> Bool {
        homeRect().insetBy(dx: -60, dy: -46).contains(p)
    }

    // MARK: Air

    private func launch(_ v: CGVector, spin: CGFloat, catchAtApex: Bool = false) {
        vel = v
        spinRate = reduced ? 0 : spin
        catchOnApex = catchAtApex
        hardLanding = false
        squashVel += 3
        enter(.air)
    }

    private func stepAir(_ t: TimeInterval, _ dt: CGFloat) {
        let g: CGFloat = 2400
        let before = vel.dy
        vel.dy -= g * dt
        var next = CGPoint(x: pos.x + vel.dx * dt, y: pos.y + vel.dy * dt)
        let half = artWidth * 0.3
        if next.x < visible.minX + half { next.x = visible.minX + half; vel.dx = abs(vel.dx) * 0.45; spinRate *= -0.6 }
        if next.x > visible.maxX - half { next.x = visible.maxX - half; vel.dx = -abs(vel.dx) * 0.45; spinRate *= -0.6 }
        if next.y + size > screenFrame.maxY { next.y = screenFrame.maxY - size; vel.dy = -abs(vel.dy) * 0.3 }
        tilt += spinRate * dt
        if catchOnApex, before > 0, vel.dy <= 0 {
            catchOnApex = false
            let target = mouse
            if hypot(target.x - pos.x, target.y - (pos.y + size * 0.6)) < size * 1.1 {
                say(activeToys.contains(.laser) ? "按住啦！" : ["抓到啦！", "是我的了", "嘿！"].randomElement()!)
                emit("sparkle", color: .white, count: 4)
                featherSway = 1
            }
        }
        if vel.dy <= 0, let hit = landing(x: next.x, from: pos.y, to: next.y) {
            pos = CGPoint(x: next.x, y: hit.top)
            land(on: hit.support, impact: -vel.dy, t: t)
            return
        }
        pos = next
    }

    private func land(on s: Support, impact: CGFloat, t: TimeInterval) {
        support = s
        if case let .window(id) = s, let r = windowRect(id) { supportMinX = r.minX }
        tilt = tilt.truncatingRemainder(dividingBy: 360)
        if tilt > 180 { tilt -= 360 } else if tilt < -180 { tilt += 360 }
        spinRate = 0
        let wasHard = hardLanding || impact > 1750
        squash = max(0.66, 1 - min(0.34, impact / 5200))
        squashVel = 0
        vel = .zero
        hardLanding = false
        if greetOnLand {
            greetOnLand = false
            flash("wave", 2.2)
            enter(.sit, for: 2.4)
            return
        }
        if wasHard && !reduced {
            enter(.dizzy, for: 2.2)
            say(["晕乎乎…", "眼冒金星～", "世界在转圈"].randomElement()!)
        } else {
            enter(.sit, for: Double.random(in: 0.6...1.4))
            if impact > 1100 { emit("sparkle", color: .white, count: 2) }
        }
    }

    // MARK: Home

    private func goHome() {
        stopPetting()
        isCarrying = false
        homeFrom = pos
        enter(.home)
        say("我回小岛啦")
    }

    private func stepHome(_ t: TimeInterval) {
        let p = CGFloat(min(1, (t - modeStart) / 0.55))
        homeProgress = p
        let e = p < 0.5 ? 2 * p * p : 1 - pow(-2 * p + 2, 2) / 2
        let target = CGPoint(x: homePoint().x, y: homeRect().minY + 2)
        pos = CGPoint(x: homeFrom.x + (target.x - homeFrom.x) * e,
                      y: homeFrom.y + (target.y - homeFrom.y) * e + sin(p * .pi) * 90)
        if p >= 1 { homeProgress = 0; finishHome() }
    }

    // MARK: Ground

    private func stepGround(_ t: TimeInterval, _ dt: CGFloat) {
        // Stay on the surface; windows can move (ride along) or disappear (fall).
        switch support {
        case .floor:
            pos.y = floorY
        case let .free(y):
            pos.y = y
        case let .window(id):
            if let r = windowRect(id), let index = windows.firstIndex(where: { $0.id == id }), isTopVisible(index, x: pos.x) {
                pos.x += r.minX - supportMinX
                supportMinX = r.minX
                pos.y = r.maxY
                if pos.x < r.minX - 4 || pos.x > r.maxX + 4 { fall() ; return }
            } else { fall(); return }
        }
        if previewFreeze { return }

        if t > scrollUntil || mode == .sleep { } else { modeUntil = max(modeUntil, t + 1) }

        switch mode {
        case .walk, .run:
            stepWalk(dt)
        case .crouch:
            if t >= modeUntil, let v = pendingLaunch {
                pendingLaunch = nil
                launch(v, spin: pendingSpin, catchAtApex: catchOnApex)
                pendingSpin = 0
                return
            }
        case .sleep:
            if t - lastZ > 1.5 { lastZ = t; emitZ() }
            if t >= modeUntil { wake(say: true) }
        case .dance:
            if t - lastNote > 0.75 { lastNote = t; emit("music.note", color: NSColor(calibratedRed: 0.86, green: 0.8, blue: 1, alpha: 1), count: 1) }
            if t >= modeUntil || env?.media.isPlaying != true { enter(.sit, for: 2) }
        case .knead:
            if t - lastHeart > 0.8 { lastHeart = t; emit("heart.fill", color: heartColor, count: 1) }
            if t >= modeUntil { finishMode(t) }
        case .eat:
            if t - lastHeart > 0.9 { lastHeart = t; emit("heart.fill", color: heartColor, count: 1) }
            if t >= modeUntil { say(["好吃！", "吃饱啦～", "还有吗？"].randomElement()!); enter(.stretch, for: 2.4) }
        case .box:
            if t >= modeUntil { leaveBox() }
        case .peek:
            if t >= modeUntil { go(to: pos.x - peekSide * CGFloat.random(in: 160...300), run: false) }
        default:
            if t >= modeUntil { finishMode(t) }
        }
        if [.sit, .walk, .run, .stretch, .yawn, .dance].contains(mode) { _ = driveToys(t) }
        if followsCursor, [.sit, .walk].contains(mode), activeToys.isDisjoint(with: [.laser, .feather]) {
            let dx = mouse.x - pos.x
            if abs(dx) > size * 0.9 { go(to: mouse.x - (dx > 0 ? 1 : -1) * size * 0.6, run: abs(dx) > 360) }
        }
    }

    private func finishMode(_ t: TimeInterval) {
        switch mode {
        case .yawn: enter(Bool.random() ? .stretch : .sit, for: 2.2)
        case .dizzy: say("好了好了，不晕了"); enter(.sit, for: 2)
        case .knead: enter(.loaf, for: Double.random(in: 5...9))
        default: think(t)
        }
    }

    private func fall() {
        let carry = (mode == .walk || mode == .run) ? facing * (mode == .run ? 160 : 70) : 0
        vel = CGVector(dx: carry, dy: 0)
        spinRate = 0
        enter(.air)
    }

    private func go(to x: CGFloat, run: Bool, arrival a: Arrival = .none) {
        targetX = x
        arrival = a
        let next: Mode = run ? .run : .walk
        if mode != next { enter(next) }
    }

    private func stepWalk(_ dt: CGFloat) {
        var goal = targetX
        if case .window = support {} else { goal = clampFloorX(goal, allowEdge: arrival == .peek && support == .floor) }
        let dx = goal - pos.x
        let speed: CGFloat = (mode == .run ? 300 : 96) * size / 110
        if abs(dx) < 2 { arrive(); return }
        facing = dx > 0 ? 1 : -1
        let step = min(abs(dx), speed * dt)
        pos.x += facing * step
        hopPhase += step / (size * (mode == .run ? 0.42 : 0.3)) * .pi
        gaitPhase += step / (size * (mode == .run ? 0.84 : 0.46))
    }

    private func arrive() {
        switch arrival {
        case .peek: startPeek()
        case .eat: if let fish, abs(fish.p.x - pos.x) < size * 0.6 { startEat() } else { enter(.sit, for: 1) }
        case .box: enterBox()
        case .none: enter(.sit, for: Double.random(in: 2.5...6))
        }
        arrival = .none
    }

    private func clampFloorX(_ x: CGFloat, allowEdge: Bool = false) -> CGFloat {
        let m = allowEdge ? 0 : artWidth * 0.35
        return min(visible.maxX - m, max(visible.minX + m, x))
    }

    /// Autonomous choice when nothing else is going on.
    private func think(_ t: TimeInterval) {
        if previewFreeze { return }
        if driveToys(t) { return }
        let hour = Calendar.current.component(.hour, from: Date())
        let night = hour < 6
        let quiet = env?.attention.isQuiet == true
        var options: [(Double, () -> Void)] = []
        options.append((3.2, { [unowned self] in self.enter(.sit, for: Double.random(in: 3...7)) }))
        options.append((3.0, { [unowned self] in self.wander() }))
        options.append((1.1, { [unowned self] in self.enter(.stretch, for: 2.6) }))
        options.append((1.3, { [unowned self] in self.enter(.groom, for: Double.random(in: 2.5...4.5)) }))
        options.append((1.2, { [unowned self] in self.enter(.loaf, for: Double.random(in: 7...14)); if Bool.random() { self.say("变成一条吐司") } }))
        options.append((0.7, { [unowned self] in self.enter(.knead, for: 4); self.say("踩踩奶～") }))
        options.append((0.7, { [unowned self] in self.enter(.scratch, for: 2.2) }))
        options.append((0.8, { [unowned self] in self.enter(.yawn, for: 2.2) }))
        options.append(((energy < 0.3 || night || quiet) ? 5 : 0.5, { [unowned self] in self.fallAsleep(Double.random(in: 25...70)) }))
        if env?.media.isPlaying == true { options.append((4, { [unowned self] in self.startDance() })) }
        if !isFree, let jump = windowJump() { options.append((1.8, { [unowned self] in self.jump(to: jump) })) }
        if case .window = support { options.append((1.3, { [unowned self] in self.hopDown() })) }
        if support == .floor { options.append((0.6, { [unowned self] in self.goPeek() })) }
        if let boxX, t > boxRevisit, abs(boxY - pos.y) < 4 { options.append((7, { [unowned self] in self.go(to: boxX, run: false, arrival: .box) })) }
        if hypot(mouse.x - pos.x, mouse.y - pos.y) < 500 { options.append((1.2, { [unowned self] in self.go(to: self.mouse.x, run: false) })) }
        let total = options.reduce(0) { $0 + $1.0 }
        var r = Double.random(in: 0..<total)
        for option in options {
            if r < option.0 { option.1(); return }
            r -= option.0
        }
        enter(.sit, for: 3)
    }

    private func wander() {
        var lo = visible.minX + artWidth * 0.5, hi = visible.maxX - artWidth * 0.5
        if case let .window(id) = support, let r = windowRect(id) { lo = r.minX + artWidth * 0.4; hi = r.maxX - artWidth * 0.4 }
        guard hi > lo else { enter(.sit, for: 3); return }
        var x = pos.x + CGFloat.random(in: 120...520) * (Bool.random() ? 1 : -1)
        x = min(hi, max(lo, x))
        go(to: x, run: Double.random(in: 0...1) < 0.22)
    }

    private func fallAsleep(_ seconds: Double) {
        enter(.sleep, for: seconds)
        lastZ = Self.now
        if bubble == nil { say(["困了…", "睡一会儿", "呼…"].randomElement()!) }
    }

    private func wake(say talk: Bool) {
        if talk || Bool.random() { say(["嗯…？", "谁叫我", "睡饱啦"].randomElement()!) }
        enter(.stretch, for: 2.6)
        energy = max(energy, 0.7)
    }

    private func startDance() {
        enter(.dance, for: Double.random(in: 6...11))
        if Bool.random() { say(["这首好听～", "跟着节奏摇", "喵喵喵～"].randomElement()!) }
    }

    private func goPeek() {
        let left = pos.x - visible.minX < visible.maxX - pos.x
        peekSide = left ? -1 : 1
        go(to: left ? visible.minX : visible.maxX, run: false, arrival: .peek)
    }

    private func startPeek() {
        pos.x = peekSide < 0 ? visible.minX + artWidth * 0.06 : visible.maxX - artWidth * 0.06
        facing = -peekSide
        enter(.peek, for: Double.random(in: 5...9))
        if Bool.random() { say("偷偷看你") }
    }

    private func startEat() {
        if fish != nil { fish = nil; activeToys.remove(.fish) }
        enter(.eat, for: 3.6)
        say(["小鱼干！", "好香呀", "咔嚓咔嚓"].randomElement()!)
    }

    private func enterBox() {
        guard let boxX else { enter(.sit, for: 1); return }
        pos.x = boxX
        squash = 0.8
        enter(.box, for: Double.random(in: 18...40))
        toyViews[.box]?.isHidden = true
        say(["如果合适，我就坐进去", "这是我的箱子了", "箱子！"].randomElement()!)
    }

    private func leaveBox() {
        boxRevisit = Self.now + 45
        launch(CGVector(dx: facing * 160, dy: 520), spin: 0)
    }

    // MARK: Jumps

    private func windowJump() -> CGPoint? {
        var options: [CGPoint] = []
        for (i, w) in windows.enumerated() {
            let top = w.rect.maxY
            guard top > pos.y + 60, top < pos.y + 400, top + size * 0.9 < screenFrame.maxY - 26 else { continue }
            let lo = w.rect.minX + artWidth * 0.5, hi = w.rect.maxX - artWidth * 0.5
            guard hi > lo else { continue }
            let x = min(hi, max(lo, pos.x + CGFloat.random(in: -120...120)))
            guard abs(x - pos.x) < 420, isTopVisible(i, x: x) else { continue }
            options.append(CGPoint(x: x, y: top))
        }
        return options.randomElement()
    }

    private func jump(to target: CGPoint) {
        let g: CGFloat = 2400
        let apex = max(40, target.y - pos.y) + 50
        let vy = sqrt(2 * g * apex)
        let total = vy / g + sqrt(2 * 50 / g)
        facing = target.x >= pos.x ? 1 : -1
        crouchThenLaunch(CGVector(dx: (target.x - pos.x) / total, dy: vy))
        if Bool.random() { say(["上去看看", "嘿咻！", "我能跳上去"].randomElement()!) }
    }

    private func hopDown() {
        facing = Bool.random() ? 1 : -1
        crouchThenLaunch(CGVector(dx: facing * CGFloat.random(in: 160...260), dy: 380))
    }

    private func crouchThenLaunch(_ v: CGVector, spin: CGFloat = 0, catchAtApex: Bool = false) {
        pendingLaunch = v
        pendingSpin = spin
        catchOnApex = catchAtApex
        enter(.crouch, for: reduced ? 0.12 : 0.32)
    }

    private func pounce(at target: CGPoint) {
        let g: CGFloat = 2400
        let rise = max(60, min(380, target.y - pos.y - size * 0.45))
        let vy = sqrt(2 * g * rise)
        let tUp = vy / g
        facing = target.x >= pos.x ? 1 : -1
        let vx = max(-900, min(900, (target.x - pos.x) / tUp))
        pounceCooldown = Self.now + 1.3
        crouchThenLaunch(CGVector(dx: vx, dy: vy), catchAtApex: true)
    }

    // MARK: Toys

    private func removeToy(_ toy: DeskToy) {
        activeToys.remove(toy)
        switch toy {
        case .yarn: yarn = nil
        case .fish: fish = nil
        case .box:
            boxX = nil
            if mode == .box { leaveBox() }
        case .laser, .feather: break
        }
        toyViews[toy]?.isHidden = true
    }

    /// Returns true when a toy took over the cat's attention.
    private func driveToys(_ t: TimeInterval) -> Bool {
        if previewFreeze { return false }
        if let fish, fish.grounded, mode != .eat {
            if abs(fish.p.y - pos.y) < size * 0.7 {
                if abs(fish.p.x - pos.x) < size * 0.4 { startEat() }
                else { go(to: fish.p.x, run: true, arrival: .eat) }
                return true
            }
        }
        if activeToys.contains(.laser) {
            let dot = mouse
            if catHitRect.contains(dot) {
                laserOnCat += 1.0 / 60.0
                if laserOnCat > 0.8, !reduced { laserOnCat = 0; launch(CGVector(dx: 0, dy: 480), spin: 520); say("追自己的尾巴！") }
                return true
            }
            laserOnCat = 0
            let dx = dot.x - pos.x
            if dot.y > pos.y + size * 0.8, dot.y < pos.y + 380, abs(dx) < 280, t > pounceCooldown {
                pounce(at: dot); return true
            }
            if abs(dx) > size * 0.25 { go(to: dot.x, run: abs(dx) > 140) }
            else if mode == .walk || mode == .run { enter(.sit, for: 0.5) }
            return true
        }
        if activeToys.contains(.feather) {
            let f = mouse
            let dist = hypot(f.x - pos.x, f.y - pos.y - size * 0.5)
            let moving = t - lastMouseMove < 0.35
            if moving, dist < 300, f.y > pos.y + size * 0.4, t > pounceCooldown {
                pounce(at: f); return true
            }
            if dist > 440 { go(to: f.x - (f.x > pos.x ? 1 : -1) * 160, run: dist > 800) }
            else if mode == .walk || mode == .run { enter(.sit, for: 0.6) }
            return true
        }
        if let yarn, !yarn.held, t > yarnCooldown {
            guard abs(yarn.p.y - 18 - pos.y) < size * 0.6 else {
                if yarn.grounded, let jump = jumpTarget(near: yarn.p) { self.jump(to: jump); return true }
                return false
            }
            let dx = yarn.p.x - pos.x
            let reach = artWidth * 0.42
            if abs(dx) < reach + 8, yarn.grounded || yarn.p.y < pos.y + size * 0.5 {
                bat(); return true
            }
            go(to: yarn.p.x - (dx > 0 ? 1 : -1) * reach, run: true)
            return true
        }
        return false
    }

    private func jumpTarget(near p: CGPoint) -> CGPoint? {
        for (i, w) in windows.enumerated() where abs(w.rect.maxY - (p.y - 18)) < 6 {
            let top = w.rect.maxY
            guard top > pos.y + 60, top < pos.y + 400 else { continue }
            let x = min(w.rect.maxX - artWidth * 0.5, max(w.rect.minX + artWidth * 0.5, p.x - (p.x > pos.x ? 1 : -1) * artWidth * 0.4))
            if isTopVisible(i, x: x) { return CGPoint(x: x, y: top) }
        }
        return nil
    }

    private func bat() {
        guard var y = yarn else { return }
        facing = y.p.x >= pos.x ? 1 : -1
        y.v = CGVector(dx: facing * CGFloat.random(in: 380...760), dy: CGFloat.random(in: 220...520))
        y.grounded = false
        yarn = y
        rig.beginTouch(at: CGPoint(x: 140, y: 185), in: CGSize(width: 200, height: 200))
        rigRelease = Self.now + 0.32
        flash("bat", 0.42)
        squashVel += 2.2
        bats += 1
        if bats == 1 { say(["看我的！", "啪！", "毛线球别跑"].randomElement()!) }
        if bats >= batGoal {
            bats = 0
            batGoal = Int.random(in: 4...8)
            yarnCooldown = Self.now + 9
            say(["我赢了！", "玩累了", "抓到啦"].randomElement()!)
            enter(.stretch, for: 2.4)
        } else {
            enter(.sit, for: 0.35)
        }
    }

    private func stepToys(_ t: TimeInterval, _ dt: CGFloat, buttons: Int) {
        if var y = yarn {
            if y.held {
                if buttons & 1 == 0 && !previewFreeze {
                    y.held = false
                    y.v = CGVector(dx: max(-2200, min(2200, mouseVel.dx)), dy: max(-2200, min(2200, mouseVel.dy)))
                    y.grounded = false
                    yarnCooldown = 0
                } else {
                    let np = CGPoint(x: mouse.x - y.grab.dx, y: mouse.y - y.grab.dy)
                    y.angle -= (np.x - y.p.x) / 18
                    y.p = np
                }
            } else if !previewFreeze {
                stepBody(&y, radius: 18, dt: dt, bounce: 0.42, friction: 0.35)
                y.angle -= y.v.dx * dt / 18
            }
            yarn = y
        }
        if var f = fish, !previewFreeze {
            stepBody(&f, radius: 9, dt: dt, bounce: 0.2, friction: 0.05)
            fish = f
        }
        if !activeToys.isDisjoint(with: [.laser, .feather]), t - lastMouseMove > 90, !previewFreeze {
            removeToy(.laser); removeToy(.feather)
        }
        featherSway = max(0, featherSway - dt * 1.4)
    }

    private func stepBody(_ b: inout Body, radius r: CGFloat, dt: CGFloat, bounce: CGFloat, friction: CGFloat) {
        if b.grounded {
            b.v.dx *= pow(friction, dt)
            if abs(b.v.dx) < 6 { b.v.dx = 0 }
            b.p.x += b.v.dx * dt
            if landing(x: b.p.x, from: b.p.y - r + 1, to: b.p.y - r - 2) == nil { b.grounded = false }
        } else {
            b.v.dy -= 2400 * dt
            var next = CGPoint(x: b.p.x + b.v.dx * dt, y: b.p.y + b.v.dy * dt)
            if next.y + r > screenFrame.maxY { next.y = screenFrame.maxY - r; b.v.dy = -abs(b.v.dy) * 0.4 }
            if b.v.dy <= 0, let hit = landing(x: next.x, from: b.p.y - r, to: next.y - r) {
                next.y = hit.top + r
                if -b.v.dy > 260 { b.v.dy = -b.v.dy * bounce } else { b.v.dy = 0; b.grounded = true }
            }
            b.p = next
        }
        if b.p.x < visible.minX + r { b.p.x = visible.minX + r; b.v.dx = abs(b.v.dx) * 0.6 }
        if b.p.x > visible.maxX - r { b.p.x = visible.maxX - r; b.v.dx = -abs(b.v.dx) * 0.6 }
    }

    // MARK: Touch

    private var catHitRect: CGRect {
        let w = artWidth
        let lift = mode == .box ? size * 0.18 : 0
        if mode == .sleep { return CGRect(x: pos.x - w * 0.5, y: pos.y, width: w, height: size * 0.6) }
        return CGRect(x: pos.x - w * 0.36, y: pos.y + hop, width: w * 0.72, height: size * 0.92 - lift)
    }

    private func yarnHit(_ p: CGPoint) -> Bool {
        guard let yarn else { return false }
        return hypot(p.x - yarn.p.x, p.y - yarn.p.y) < 26
    }

    private func rigPoint(_ p: CGPoint) -> CGPoint {
        let w = artWidth
        var x = (p.x - (pos.x - w / 2)) / w * 200
        if facing < 0 { x = 200 - x }
        let y = (1 - (p.y - pos.y) / size) * 200
        return CGPoint(x: x, y: y)
    }

    fileprivate func pointerDown(_ event: NSEvent) {
        let p = NSEvent.mouseLocation
        if var y = yarn, yarnHit(p) {
            y.held = true
            y.grab = CGVector(dx: p.x - y.p.x, dy: p.y - y.p.y)
            yarn = y
            pressTarget = .yarn
            return
        }
        guard catHitRect.contains(p), isGrounded else { pressTarget = .none; return }
        pressTarget = .cat
        pressAt = p
        pressDragging = false
        pressClicks = event.clickCount
    }

    fileprivate func pointerDragged(_ event: NSEvent) {
        guard pressTarget == .cat, !pressDragging, let start = pressAt else { return }
        let p = NSEvent.mouseLocation
        if hypot(p.x - start.x, p.y - start.y) > 5 {
            pressDragging = true
            startCarry(grab: CGVector(dx: p.x - pos.x, dy: max(size * 0.45, p.y - pos.y)))
        }
    }

    fileprivate func pointerUp(_ event: NSEvent) {
        defer { pressTarget = .none; pressAt = nil }
        if mode == .carried { release(); return }
        guard pressTarget == .cat, !pressDragging else { return }
        if pressClicks >= 2 { spinJump() } else { poke(at: NSEvent.mouseLocation) }
    }

    private func spinJump() {
        guard !reduced else { launch(CGVector(dx: 0, dy: 420), spin: 0); return }
        let vy: CGFloat = 640
        launch(CGVector(dx: 0, dy: vy), spin: 360 / (2 * vy / 2400) * (facing > 0 ? 1 : -1))
        say(["转个圈～", "看我转！", "嘿嘿"].randomElement()!)
        emit("sparkle", color: .white, count: 3)
    }

    private func poke(at p: CGPoint) {
        let t = Self.now
        if mode == .sleep { wake(say: true); emit("questionmark", color: .white, count: 1); return }
        if mode == .box { squashVel += 4; say(["喵！", "箱子是我的", "找到我啦"].randomElement()!); return }
        if [.groom, .loaf, .knead, .scratch].contains(mode) { enter(.sit, for: 2) }
        pokes = pokes.filter { t - $0 < 3 } + [t]
        if pokes.count >= 5 {
            pokes.removeAll()
            emit("exclamationmark.2", color: NSColor(calibratedRed: 1, green: 0.55, blue: 0.5, alpha: 1), count: 1)
            say(["别戳啦！", "哼，不理你了", "生气了！"].randomElement()!)
            sulk(awayFrom: p.x)
            return
        }
        let region = PetInteractionController.region(at: rigPoint(p), in: CGSize(width: 200, height: 200))
        rig.beginTouch(at: rigPoint(p), in: CGSize(width: 200, height: 200))
        rigRelease = t + 0.45
        switch region {
        case .head:
            emit("heart.fill", color: heartColor, count: 1)
            say(["喵～", "干嘛呀", "嘿嘿", "我在呢", "再摸摸嘛"].randomElement()!)
            flash("love", 1.2)
            squashVel += 2
        case .leftEar, .rightEar:
            say(["耳朵痒痒", "别碰耳朵～", "抖抖耳朵"].randomElement()!)
        case .paw:
            emit("sparkle", color: .white, count: 2)
            say(["击掌！", "给你爪爪", "肉垫软不软"].randomElement()!)
            flash("highfive", 1.3)
        case .body:
            emit("exclamationmark", color: .white, count: 1)
            say(["喵！", "吓我一跳", "痒！"].randomElement()!)
            flash("surprised", 0.9)
            launch(CGVector(dx: 0, dy: 360), spin: 0)
        }
        if mode == .walk || mode == .run { enter(.sit, for: 1.5) }
    }

    fileprivate func scrolled(_ event: NSEvent) {
        let t = Self.now
        guard isGrounded, catHitRect.contains(NSEvent.mouseLocation), t > scrollCooldown else { return }
        if mode == .sleep { wake(say: true); return }
        if t > scrollUntil + 0.6 { say(["咯咯咯…好痒", "揉肚子！", "嘿嘿嘿"].randomElement()!) }
        scrollUntil = t + 0.28
        if mode == .walk || mode == .run { enter(.sit, for: 1.5) }
    }

    private func stepTouch(_ t: TimeInterval, _ dt: CGFloat, buttons: Int) {
        // Belly rub with the scroll wheel.
        if t < scrollUntil {
            scrollTime += Double(dt)
            if t - lastHeart > 0.5 { lastHeart = t; emit("heart.fill", color: heartColor, count: 1) }
            if scrollTime > 3.2 {
                scrollTime = 0
                scrollCooldown = t + 4
                scrollUntil = 0
                rig.beginTouch(at: CGPoint(x: 140, y: 185), in: CGSize(width: 200, height: 200))
                rigRelease = t + 0.4
                emit("exclamationmark.2", color: NSColor(calibratedRed: 1, green: 0.55, blue: 0.5, alpha: 1), count: 1)
                say(["够啦！", "不许再揉了", "啪！"].randomElement()!)
                sulk(awayFrom: mouse.x)
            }
        } else { scrollTime = max(0, scrollTime - Double(dt) * 0.5) }

        // Stroking: move the pointer back and forth over her, no click needed.
        let over = buttons == 0 && isGrounded && catHitRect.contains(mouse)
        let moved = hypot(mouse.x - (mouse.x - mouseVel.dx * dt), mouse.y - (mouse.y - mouseVel.dy * dt))
        if over {
            strokeEnergy = min(1, strokeEnergy * CGFloat(exp(-Double(dt) * 2.2)) + moved / (size * 2.2))
            hoverStill = moved < 0.6 ? hoverStill + Double(dt) : 0
            overTime += Double(dt)
        } else {
            strokeEnergy *= CGFloat(exp(-Double(dt) * 5))
            hoverStill = 0
            overTime = 0
            nuzzled = false
        }
        if over && overTime > 0.3 && strokeEnergy > 0.4 {
            if !petting { startPetting() }
            petTime += Double(dt)
            rig.moveTouch(to: rigPoint(mouse), in: CGSize(width: 200, height: 200))
            if mode != .sleep { modeUntil = max(modeUntil, t + 1.5) }
            if t - lastHeart > 0.6 { lastHeart = t; emit("heart.fill", color: heartColor, count: 1) }
            purr(t)
            if petTime > 9, mode != .sleep, mode != .box {
                petTime = 0
                enter(.sleep, for: Double.random(in: 20...40))
                say("被你摸困了…")
            }
        } else if petting && (strokeEnergy < 0.12 || !over) {
            stopPetting()
        }
        if over && !petting && hoverStill > 1.6 && !nuzzled {
            nuzzled = true
            emit("heart.fill", color: heartColor, count: 1)
            say(["蹭蹭～", "你的手好暖", "陪我一会儿"].randomElement()!)
            flash("love", 1.8)
        }
        // A quick flick of the pointer right next to her makes her jump.
        let speed = hypot(mouseVel.dx, mouseVel.dy)
        if !over, speed > 2600, t > startleCooldown, [.sit, .walk].contains(mode), activeToys.isEmpty,
           hypot(mouse.x - pos.x, mouse.y - pos.y - size * 0.5) < 220 {
            startleCooldown = t + 8
            emit("exclamationmark", color: .white, count: 1)
            flash("surprised", 1.0)
            launch(CGVector(dx: 0, dy: 380), spin: 0)
        }
    }

    /// Huff for a moment, then march off.
    private func sulk(awayFrom x: CGFloat) {
        flash("angry", 1.6)
        enter(.sit, for: 10)
        let away = pos.x + (x > pos.x ? -1 : 1) * CGFloat.random(in: 240...380)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self, self.isOut, self.mode == .sit else { return }
            self.go(to: away, run: true)
        }
    }

    private func startPetting() {
        petting = true
        if [.walk, .run, .peek, .groom, .knead, .scratch].contains(mode) { enter(.sit, for: 2) }
        rig.beginTouch(at: CGPoint(x: 100, y: 70), in: CGSize(width: 200, height: 200))
        rigRelease = .infinity
        if mode != .sleep { say(["呼噜呼噜…", "好舒服", "再摸一会儿"].randomElement()!) }
    }

    private func stopPetting() {
        guard petting else { return }
        petting = false
        petTime = max(0, petTime - 3)
        rig.endTouch()
    }

    private func purr(_ t: TimeInterval) {
        guard t - lastPurr > 8, let env, !UIReview.isEnabled, env.attention.allowsSpeech else { return }
        lastPurr = t
        env.voice.playPurr()
    }

    // MARK: Gaze & springs

    private func stepGaze(_ t: TimeInterval) {
        guard !petting else { return }
        if mode == .sleep || mode == .home { rig.look(at: .zero); return }
        let head = CGPoint(x: pos.x, y: pos.y + size * 0.72 + hop)
        let d = CGVector(dx: mouse.x - head.x, dy: mouse.y - head.y)
        if hypot(d.dx, d.dy) < 380 || !activeToys.isDisjoint(with: [.laser, .feather]) {
            rig.look(at: CGPoint(x: max(-1, min(1, d.dx / (size * 1.6))) * facing, y: max(-1, min(1, -d.dy / (size * 1.6)))))
        } else if let yarn, !activeToys.isEmpty {
            rig.look(at: CGPoint(x: max(-1, min(1, (yarn.p.x - head.x) / (size * 1.6))) * facing, y: max(-1, min(1, -(yarn.p.y - head.y) / (size * 1.6)))))
        } else if t > lookAround {
            lookAround = t + Double.random(in: 1.4...3.2)
            rig.look(at: Bool.random() ? .zero : CGPoint(x: CGFloat.random(in: -0.8...0.8), y: CGFloat.random(in: -0.4...0.3)))
        }
    }

    private func stepSprings(_ t: TimeInterval, _ dt: CGFloat) {
        var tiltTarget: CGFloat = 0
        var squashTarget: CGFloat = 1 + CGFloat(sin(t * 2.2)) * 0.01
        switch mode {
        case .walk, .run:
            let run = mode == .run
            let gait = spritesEnabled && usesGaitFrames
            hop = abs(sin(hopPhase)) * size * (gait ? (run ? 0.035 : 0.012) : (run ? 0.11 : 0.06))
            tiltTarget = gait ? 0 : facing * (run ? 7 : 3) + sin(hopPhase * 2) * (run ? 3 : 2)
            squashTarget = 1 - (1 - abs(sin(hopPhase))) * 0.05
        case .dance:
            hop = abs(CGFloat(sin(t * 2 * .pi * 0.9))) * size * 0.035
            tiltTarget = CGFloat(sin(t * 2 * .pi * 0.9)) * 9
        case .dizzy:
            hop *= CGFloat(exp(-Double(dt) * 12))
            tiltTarget = CGFloat(sin(t * 5)) * 7
        case .peek:
            hop *= CGFloat(exp(-Double(dt) * 12))
            tiltTarget = peekSide * -12
        case .crouch:
            hop = 0
            tiltTarget = CGFloat(sin(t * 24)) * 2.5
            squashTarget = 0.84
        case .sleep:
            hop *= CGFloat(exp(-Double(dt) * 12))
            squashTarget = 1 + CGFloat(sin(t * 1.6)) * 0.018
        case .carried:
            hop = 0
            squashTarget = carryMood == .struggling ? 1.04 + CGFloat(sin(t * 18)) * 0.03 : 1.06
        case .air, .home:
            hop = 0
            squashTarget = 1.03
        default:
            hop *= CGFloat(exp(-Double(dt) * 12))
        }
        if t < scrollUntil { tiltTarget += CGFloat(sin(t * 16)) * 5 }
        if reduced { tiltTarget *= 0.3; hop *= 0.4 }
        switch mode {
        case .air:
            break
        case .carried:
            var target = max(-40, min(40, -mouseVel.dx * 0.02))
            if carryMood == .struggling { target += CGFloat(sin(t * 15)) * 9 }
            if carryMood == .happy { target += CGFloat(sin(t * 2.6)) * 4 }
            tiltVel += ((target - tilt) * 60 - tiltVel * 6) * dt
            tilt += tiltVel * dt
        default:
            tiltVel += ((tiltTarget - tilt) * 220 - tiltVel * 22) * dt
            tilt += tiltVel * dt
        }
        squashVel += ((squashTarget - squash) * 320 - squashVel * 16) * dt
        squash += squashVel * dt
        squash = max(0.6, min(1.3, squash))
    }

    // MARK: Effects

    private var heartColor: NSColor { NSColor(calibratedRed: 1, green: 0.55, blue: 0.66, alpha: 1) }

    private func say(_ text: String, seconds: Double = 2.4) {
        bubble = (text, Self.now + seconds)
    }

    private func emit(_ symbol: String, color: NSColor, count: Int) {
        let t = Self.now
        for i in 0..<count {
            let spread = CGFloat(i) - CGFloat(count - 1) / 2
            particles.append(Particle(symbol: symbol, isText: false, color: color,
                                      p: CGPoint(x: spread * size * 0.16 + CGFloat.random(in: -6...6), y: size * 0.92),
                                      v: CGVector(dx: spread * 18 + CGFloat.random(in: -14...14), dy: CGFloat.random(in: 48...72)),
                                      born: t, life: 1.3, size: size * 0.14))
        }
        if particles.count > 40 { particles.removeFirst(particles.count - 40) }
    }

    private func emitZ() {
        particles.append(Particle(symbol: "z", isText: true, color: NSColor(white: 0.92, alpha: 1),
                                  p: CGPoint(x: artWidth * 0.18 * facing, y: size * 0.55),
                                  v: CGVector(dx: 16 * facing, dy: 30), born: Self.now, life: 2.2, size: size * 0.13))
    }

    private func stepParticles(_ t: TimeInterval, _ dt: CGFloat) {
        particles = particles.filter { t - $0.born < $0.life }
        for i in particles.indices {
            particles[i].p.x += particles[i].v.dx * dt
            particles[i].p.y += particles[i].v.dy * dt
            particles[i].v.dx *= CGFloat(exp(-Double(dt) * 1.5))
        }
        if let bubble, t > bubble.until { self.bubble = nil }
    }

    // MARK: Surfaces

    private func refreshWindows(force: Bool) {
        guard !UIReview.isEnabled else { return }
        let t = Self.now
        guard force || t - windowsAt > 0.25 else { return }
        windowsAt = t
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return }
        let primaryHeight = NSScreen.screens.first?.frame.height ?? screenFrame.height
        let me = ProcessInfo.processInfo.processIdentifier
        var result: [(id: CGWindowID, rect: CGRect)] = []
        for info in list {
            guard (info[kCGWindowLayer as String] as? Int) == 0,
                  (info[kCGWindowOwnerPID as String] as? Int32) != me,
                  (info[kCGWindowAlpha as String] as? Double ?? 1) > 0.2,
                  let id = info[kCGWindowNumber as String] as? CGWindowID,
                  let dict = info[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: dict as CFDictionary),
                  r.width > 160, r.height > 80 else { continue }
            let rect = CGRect(x: r.minX, y: primaryHeight - r.maxY, width: r.width, height: r.height)
            guard rect.intersects(screenFrame) else { continue }
            result.append((id, rect))
        }
        windows = result
    }

    private func windowRect(_ id: CGWindowID) -> CGRect? { windows.first { $0.id == id }?.rect }

    private func isTopVisible(_ index: Int, x: CGFloat) -> Bool {
        let y = windows[index].rect.maxY - 3
        for j in 0..<index where windows[j].rect.contains(CGPoint(x: x, y: y)) { return false }
        return true
    }

    private func landing(x: CGFloat, from y0: CGFloat, to y1: CGFloat) -> (support: Support, top: CGFloat)? {
        var best: (support: Support, top: CGFloat)?
        if previewFloor == nil {
            for (i, w) in windows.enumerated() {
                let top = w.rect.maxY
                guard top <= y0 + 0.5, top >= y1, x >= w.rect.minX + 6, x <= w.rect.maxX - 6,
                      top + size * 0.85 < screenFrame.maxY - 26, isTopVisible(i, x: x) else { continue }
                if best == nil || top > best!.top { best = (.window(w.id), top) }
            }
        }
        if case let .free(line) = support, line <= y0 + 0.5, line >= y1, mode != .air, best == nil || line > best!.top {
            best = (.free(line), line)
        }
        if best == nil, y1 <= floorY { best = (.floor, floorY) }
        return best
    }

    // MARK: - Layout & drawing

    private func layoutCat() {
        guard let catView else { return }
        let w = max(artWidth * 3, 300), h = size * 2.8
        let frame = CGRect(x: pos.x - w / 2 - screenFrame.minX, y: pos.y - bottomMargin - screenFrame.minY, width: w, height: h)
        if catView.frame != frame { catView.frame = frame }
        catView.needsDisplay = true
    }

    private func layoutToys() {
        func place(_ toy: DeskToy, _ rect: CGRect?) {
            guard let view = toyViews[toy] else { return }
            guard let rect else { if !view.isHidden { view.isHidden = true }; return }
            let local = rect.offsetBy(dx: -screenFrame.minX, dy: -screenFrame.minY)
            if view.frame != local { view.frame = local }
            if view.isHidden { view.isHidden = false }
            view.needsDisplay = true
        }
        place(.yarn, yarn.map { CGRect(x: $0.p.x - 30, y: $0.p.y - 22, width: 60, height: 46) })
        place(.fish, fish.map { CGRect(x: $0.p.x - 22, y: $0.p.y - 12, width: 44, height: 26) })
        if let boxX, mode != .box {
            let w = artWidth * 1.08, h = size * 0.42
            place(.box, CGRect(x: boxX - w / 2 - 6, y: boxY, width: w + 12, height: h + size * 0.22))
        } else { place(.box, nil) }
        place(.laser, activeToys.contains(.laser) ? CGRect(x: mouse.x - 20, y: mouse.y - 20, width: 40, height: 40) : nil)
        place(.feather, activeToys.contains(.feather) ? CGRect(x: mouse.x - 34, y: mouse.y - 40, width: 150, height: 190) : nil)
    }

    fileprivate func drawToy(_ kind: DeskToy, in c: CGContext, bounds b: CGRect) {
        switch kind {
        case .yarn: DeskArt.drawYarn(c, center: CGPoint(x: b.midX, y: b.minY + 22), radius: 18, angle: yarn?.angle ?? 0)
        case .fish: DeskArt.drawFish(c, rect: CGRect(x: b.minX + 3, y: b.minY + 3, width: b.width - 6, height: b.height - 6))
        case .box:
            let r = CGRect(x: b.minX + 6, y: b.minY, width: b.width - 12, height: size * 0.42)
            DeskArt.drawBox(c, rect: r, part: .back, flipped: false)
            DeskArt.drawBox(c, rect: r, part: .front, flipped: false)
        case .laser: DeskArt.drawLaser(c, center: CGPoint(x: b.midX, y: b.midY))
        case .feather:
            let sway = CGFloat(sin(Self.now * 7)) * 6 * (0.3 + featherSway) - max(-1, min(1, mouseVel.dx / 900)) * 14
            DeskArt.drawFeather(c, tip: CGPoint(x: 34, y: 40), handle: CGPoint(x: b.maxX - 6, y: b.maxY - 4), sway: sway)
        }
    }

    fileprivate func drawCat(in c: CGContext, bounds b: CGRect) {
        let t = Self.now
        let feet = CGPoint(x: b.midX, y: b.maxY - bottomMargin)
        let fade = mode == .home ? 1 - homeProgress : 1
        let shrink = mode == .home ? 1 - homeProgress * 0.65 : 1
        func applyBody(_ art: CGRect) {
            let pivot: CGPoint
            switch mode {
            case .carried: pivot = CGPoint(x: feet.x, y: art.minY + art.height * 0.1)
            case .air: pivot = CGPoint(x: feet.x, y: art.midY)
            default: pivot = feet
            }
            c.translateBy(x: pivot.x, y: pivot.y - hop)
            c.rotate(by: tilt * .pi / 180)
            c.scaleBy(x: facing * (1 + (1 - squash) * 0.9) * shrink, y: squash * shrink)
            c.translateBy(x: -pivot.x, y: -pivot.y)
        }
        var w = artWidth, h = size
        let headTop: CGFloat
        if let name = spriteName(t), let sprite = sprites[name],
           case let fam = Self.animFamily(name), let a = anim(fam) {
            if fam != animKey { animKey = fam; animStart = t }
            // Same on-screen cat height as the still pose; the frame also holds the motion margin.
            let catH = size * sprite.scale
            h = catH / max(0.2, a.box.height)
            w = h * a.aspect
            var art = CGRect(x: feet.x - w * a.box.midX, y: feet.y - h * a.box.maxY, width: w, height: h)
            if mode == .carried { art.origin.y = feet.y - grab.dy - catH * 0.06 - h * a.box.minY }
            let idx: Int
            if mode == .walk || mode == .run, let cycles = DeskArt.Anim.gaitCycles[fam] {
                // Paws follow the distance walked, so they don't skate.
                let ph = gaitPhase / CGFloat(cycles)
                idx = Int(floor((ph - floor(ph)) * CGFloat(a.frames.count))) % a.frames.count
            } else {
                idx = Int((t - animStart) * Self.animFPS) % a.frames.count
            }
            c.saveGState()
            c.setAlpha(fade)
            applyBody(art)
            c.translateBy(x: art.minX, y: art.maxY)
            c.scaleBy(x: 1, y: -1)
            c.draw(a.frames[idx], in: CGRect(origin: .zero, size: art.size))
            c.restoreGState()
            headTop = art.minY + h * a.box.minY - hop
        } else if let name = spriteName(t), let sprite = sprites[name] {
            if animKey != "" { animKey = "" }
            h = size * sprite.scale
            w = h * sprite.aspect
            var art = CGRect(x: feet.x - w / 2, y: feet.y - h, width: w, height: h)
            if mode == .carried { art.origin.y = feet.y - grab.dy - h * 0.06 }
            var image = sprite.image
            if name == "walk", let alt = sprites["walk2"], sin(hopPhase) < 0 { image = alt.image }
            // Kneading alternates paws; grooming/scratching get a small rhythmic bob.
            var bob: CGFloat = 0
            if mode == .knead { bob = abs(CGFloat(sin(t * 7))) * h * 0.02 }
            if mode == .groom || mode == .scratch { bob = CGFloat(sin(t * (mode == .scratch ? 22 : 8))) * h * 0.012 }
            c.saveGState()
            c.setAlpha(fade)
            applyBody(art)
            c.translateBy(x: art.minX, y: art.maxY - bob)
            c.scaleBy(x: 1, y: -1)
            c.draw(image, in: CGRect(origin: .zero, size: art.size))
            c.restoreGState()
            headTop = art.minY - hop
        } else {
            guard let found = animation(for: currentPose) else { return }
            let anim = found.0, pose = found.1
            if pose.resource != lastPoseKey { lastPoseKey = pose.resource; poseShownAt = t }
            let img = anim.frames[0]
            aspect = CGFloat(img.width) / CGFloat(max(1, img.height))
            w = size * aspect
            let inset = (insets[ObjectIdentifier(anim)] ?? 0) * h
            var art = CGRect(x: feet.x - w / 2, y: feet.y - h + inset, width: w, height: h)
            let boxRect = CGRect(x: feet.x - w * 0.54, y: feet.y - size * 0.42, width: w * 1.08, height: size * 0.42)
            if mode == .box {
                art.origin.y += h * 0.18
                DeskArt.drawBox(c, rect: boxRect, part: .back, flipped: true)
            }
            c.saveGState()
            c.setAlpha(fade)
            if mode == .box { c.clip(to: CGRect(x: b.minX, y: b.minY, width: b.width, height: feet.y - 2 - b.minY)) }
            applyBody(art)
            c.translateBy(x: art.minX, y: art.minY)
            let frame = rig.sample(at: t, reducedMotion: reduced, idleMotion: !reduced)
            GongzhuOriginalRig.draw(in: c, bounds: CGRect(origin: .zero, size: art.size), frame: frame, animation: anim,
                                    pose: pose, time: t - poseShownAt, playing: !reduced, compact: false)
            c.restoreGState()
            if mode == .box { DeskArt.drawBox(c, rect: boxRect, part: .front, flipped: true) }
            headTop = art.minY - hop + (mode == .sleep ? h * 0.25 : 0)
        }
        if mode == .dizzy {
            for i in 0..<3 {
                let a = t * 4 + Double(i) * 2.094
                let p = CGPoint(x: feet.x + CGFloat(cos(a)) * w * 0.3, y: headTop + h * 0.1 + CGFloat(sin(a)) * h * 0.06)
                drawSymbol("star.fill", color: NSColor(calibratedRed: 1, green: 0.87, blue: 0.5, alpha: 1), center: p, size: size * 0.11, alpha: 1)
            }
        }
        for particle in particles {
            let age = t - particle.born
            let alpha = CGFloat(max(0, min(1, (particle.life - age) / 0.5))) * CGFloat(min(1, age / 0.12))
            let p = CGPoint(x: feet.x + particle.p.x, y: feet.y - particle.p.y)
            if particle.isText {
                let grow = 1 + CGFloat(age) * 0.35
                let font = NSFont.systemFont(ofSize: particle.size * grow, weight: .heavy)
                let text = NSAttributedString(string: particle.symbol, attributes: [.font: font, .foregroundColor: particle.color.withAlphaComponent(alpha)])
                text.draw(at: CGPoint(x: p.x, y: p.y))
            } else {
                drawSymbol(particle.symbol, color: particle.color, center: p, size: particle.size, alpha: alpha)
            }
        }
        if let bubble, mode != .home {
            drawBubble(bubble.text, above: CGPoint(x: feet.x, y: headTop - 6), alpha: CGFloat(min(1, (bubble.until - t) / 0.25)))
        }
    }

    private func drawSymbol(_ name: String, color: NSColor, center: CGPoint, size: CGFloat, alpha: CGFloat) {
        let key = "\(name)#\(Int(size))#\(color.description)"
        let image: NSImage
        if let cached = symbolCache[key] { image = cached } else {
            let config = NSImage.SymbolConfiguration(pointSize: size, weight: .bold).applying(.init(paletteColors: [color]))
            guard let made = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config) else { return }
            symbolCache[key] = made
            image = made
        }
        let s = image.size
        image.draw(in: CGRect(x: center.x - s.width / 2, y: center.y - s.height / 2, width: s.width, height: s.height),
                   from: .zero, operation: .sourceOver, fraction: alpha, respectFlipped: true, hints: nil)
    }

    private func drawBubble(_ text: String, above p: CGPoint, alpha: CGFloat) {
        let font = NSFont.systemFont(ofSize: max(11, size * 0.11), weight: .medium)
        let str = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor(white: 0.97, alpha: alpha)])
        let ts = str.size()
        let rect = CGRect(x: p.x - ts.width / 2 - 10, y: p.y - ts.height - 12, width: ts.width + 20, height: ts.height + 10)
        let path = NSBezierPath(roundedRect: rect, xRadius: rect.height / 2, yRadius: rect.height / 2)
        NSColor(white: 0.04, alpha: 0.88 * alpha).setFill()
        path.fill()
        NSColor(white: 1, alpha: 0.14 * alpha).setStroke()
        path.lineWidth = 1
        path.stroke()
        let tail = NSBezierPath()
        tail.move(to: CGPoint(x: p.x - 5, y: rect.maxY - 0.5))
        tail.line(to: CGPoint(x: p.x, y: rect.maxY + 5))
        tail.line(to: CGPoint(x: p.x + 5, y: rect.maxY - 0.5))
        tail.close()
        NSColor(white: 0.04, alpha: 0.88 * alpha).setFill()
        tail.fill()
        str.draw(at: CGPoint(x: rect.minX + 10, y: rect.minY + 5))
    }

    // MARK: - Context menu

    fileprivate func contextMenu(_ event: NSEvent, in view: NSView) {
        guard catHitRect.contains(NSEvent.mouseLocation) || yarnHit(NSEvent.mouseLocation) else { return }
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(ClosureMenuItem("鼠标在她身上来回滑＝摸摸 · 拖动＝抱起/扔出 · 滚轮＝揉肚子", enabled: false) {})
        menu.addItem(.separator())

        let toys = NSMenu()
        toys.autoenablesItems = false
        for toy in DeskToy.allCases {
            toys.addItem(ClosureMenuItem(toy.title, checked: activeToys.contains(toy)) { [weak self] in self?.toggleToy(toy) })
        }
        toys.addItem(.separator())
        toys.addItem(ClosureMenuItem("收起所有玩具", enabled: !activeToys.isEmpty) { [weak self] in self?.clearToys() })
        let toyItem = NSMenuItem(title: "玩具", action: nil, keyEquivalent: "")
        toyItem.submenu = toys
        menu.addItem(toyItem)

        let acts = NSMenu()
        acts.autoenablesItems = false
        let list: [(String, () -> Void)] = [
            ("坐好", { [weak self] in self?.enter(.sit, for: 6) }),
            ("跳一下", { [weak self] in self?.launch(CGVector(dx: 0, dy: 600), spin: 0) }),
            ("转个圈", { [weak self] in self?.spinJump() }),
            ("伸懒腰", { [weak self] in self?.enter(.stretch, for: 2.6) }),
            ("舔舔爪", { [weak self] in self?.enter(.groom, for: 4) }),
            ("揣手手趴着", { [weak self] in self?.enter(.loaf, for: 12) }),
            ("踩奶", { [weak self] in self?.enter(.knead, for: 4); self?.say("踩踩奶～") }),
            ("挠挠耳朵", { [weak self] in self?.enter(.scratch, for: 2.4) }),
            ("挥挥手", { [weak self] in self?.flash("wave", 2.2); self?.say("嗨～") }),
            ("翻肚皮", { [weak self] in self?.flash("belly", 3); self?.say("摸摸肚子嘛") }),
            ("跳支舞", { [weak self] in self?.enter(.dance, for: 8); self?.say("跟着节奏摇～") }),
            ("睡一会儿", { [weak self] in self?.fallAsleep(45) }),
            ("去屏幕边偷看", { [weak self] in self?.goPeek() }),
            ("跳到窗口上", { [weak self] in
                guard let self else { return }
                if let j = self.windowJump() { self.jump(to: j) } else { self.say("附近没有能跳的窗口") }
            }),
        ]
        for (title, action) in list { acts.addItem(ClosureMenuItem(title, enabled: isGrounded) { action() }) }
        let actItem = NSMenuItem(title: "动作", action: nil, keyEquivalent: "")
        actItem.submenu = acts
        menu.addItem(actItem)

        menu.addItem(ClosureMenuItem("跟着鼠标走", checked: followsCursor) { [weak self] in self?.toggleFollow() })
        let sizes = NSMenu()
        for (title, value) in [("小", CGFloat(80)), ("中", CGFloat(110)), ("大", CGFloat(150))] {
            sizes.addItem(ClosureMenuItem(title, checked: abs(size - value) < 1) { [weak self] in self?.setSize(value) })
        }
        let sizeItem = NSMenuItem(title: "大小", action: nil, keyEquivalent: "")
        sizeItem.submenu = sizes
        menu.addItem(sizeItem)
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem("回小岛") { [weak self] in self?.callHome() })
        NSMenu.popUpContextMenu(menu, with: event, for: view)
    }

    // MARK: - Preview (UIReview only)

    func preview(_ scene: String) {
        guard UIReview.isEnabled else { return }
        if scene == "walktest" || scene == "runtest" {
            // QA: let her really walk / run back and forth (not frozen) so the gait can be filmed.
            bringOut()
            let run = scene == "runtest"
            previewFloor = screenFrame.midY - 170
            pos = CGPoint(x: screenFrame.midX - 200, y: floorY)
            vel = .zero
            enter(.sit, for: 600)
            stage?.backdrop = CGRect(x: screenFrame.midX - 380 - screenFrame.minX, y: floorY - 40 - screenFrame.minY, width: 760, height: 420)
            let rect = CGRect(x: screenFrame.midX - 380, y: screenFrame.maxY - (floorY - 40 + 420), width: 760, height: 420)
            try? "\(Int(rect.minX)),\(Int(rect.minY)),\(Int(rect.width)),\(Int(rect.height))".write(toFile: "/tmp/meow-desk-rect.txt", atomically: true, encoding: .utf8)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                guard let self else { return }
                self.bubble = nil
                Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        if self.mode != .walk && self.mode != .run {
                            let left = self.pos.x > self.screenFrame.midX
                            self.go(to: self.screenFrame.midX + (left ? -300 : 300), run: run)
                        }
                    }
                }
            }
            return
        }
        if scene == "droptest" {
            // QA: pick her up mid-screen and let go (no button is held), then report where she settled.
            bringOut()
            let start = CGPoint(x: screenFrame.midX, y: screenFrame.midY + 120)
            previewMouse = start
            beginCarry(at: start)
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
                guard let self else { return }
                let line = "mode=\(self.mode) support=\(self.support) y=\(Int(self.pos.y)) start=\(Int(start.y - self.grab.dy)) floor=\(Int(self.floorY)) sprites=\(self.sprites.count)"
                try? line.write(toFile: "/tmp/meow-desk-state.txt", atomically: true, encoding: .utf8)
            }
            return
        }
        bringOut()
        previewFreeze = true
        previewFloor = screenFrame.midY - 170
        pos = CGPoint(x: screenFrame.midX - 60, y: floorY)
        facing = 1
        stage?.backdrop = CGRect(x: screenFrame.midX - 380 - screenFrame.minX, y: floorY - 40 - screenFrame.minY, width: 760, height: 420)
        stage?.needsDisplay = true
        let t = Self.now
        switch scene {
        case "pet":
            enter(.sit)
            rig.beginTouch(at: CGPoint(x: 100, y: 70), in: CGSize(width: 200, height: 200))
            emit("heart.fill", color: heartColor, count: 3)
            say("呼噜呼噜…", seconds: 60)
        case "carry-joy", "carry-kick", "carry-scared":
            pos.y = floorY + 150
            enter(.carried)
            modeStart = t - 2
            carryMood = scene == "carry-joy" ? .happy : scene == "carry-kick" ? .struggling : .scared
            carryPhase = 0.3
            tilt = scene == "carry-kick" ? -8 : 4
            say(scene == "carry-joy" ? "这样好舒服～" : scene == "carry-kick" ? "放我下来！" : "啊啊啊——", seconds: 60)
        case "carry":
            pos.y = floorY + 150
            enter(.carried)
            tilt = 16
            rig.beginTouch(at: CGPoint(x: 120, y: 185), in: CGSize(width: 200, height: 200))
            say("飞咯～", seconds: 60)
        case "yarn":
            activeToys.insert(.yarn)
            yarn = Body(p: CGPoint(x: pos.x + artWidth * 0.62, y: floorY + 18), v: .zero, angle: 0.6, grounded: true)
            enter(.sit)
            rig.beginTouch(at: CGPoint(x: 140, y: 185), in: CGSize(width: 200, height: 200))
            say("看我的！", seconds: 60)
        case "box":
            activeToys.insert(.box)
            boxX = pos.x
            boxY = floorY
            enter(.box)
            say("如果合适，我就坐进去", seconds: 60)
        case "sleep":
            enter(.sleep)
            requestLoad(.sleep)
            for i in 0..<3 { particles.append(Particle(symbol: "z", isText: true, color: NSColor(white: 0.92, alpha: 1), p: CGPoint(x: artWidth * 0.2 + CGFloat(i) * 14, y: size * 0.55 + CGFloat(i) * 22), v: .zero, born: t - Double(i) * 0.6, life: 600, size: size * 0.12)) }
        case "dizzy":
            enter(.dizzy)
            tilt = -3
            say("眼冒金星～", seconds: 60)
        case "feather":
            activeToys.insert(.feather)
            previewMouse = CGPoint(x: pos.x + 210, y: floorY + 230)
            enter(.crouch)
            say("羽毛！", seconds: 60)
        case "laser":
            activeToys.insert(.laser)
            previewMouse = CGPoint(x: pos.x + 230, y: floorY + 8)
            facing = 1
            enter(.run)
            hopPhase = 1.2
            say("红点点！别跑！", seconds: 60)
        case "fish":
            enter(.eat)
            requestLoad(.eat)
            emit("heart.fill", color: heartColor, count: 2)
            particles = particles.map { var p = $0; p.life = 600; p.v = .zero; return p }
            say("小鱼干！", seconds: 60)
        case "groom", "loaf", "knead", "scratch":
            enter(["groom": .groom, "loaf": .loaf, "knead": .knead, "scratch": .scratch][scene]!)
        case "belly", "love", "highfive", "angry", "surprised", "wave", "bliss":
            enter(.sit)
            flash(scene, 600)
            say(["belly": "揉肚子！", "love": "最喜欢你了", "highfive": "击掌！", "angry": "哼！", "surprised": "吓我一跳", "wave": "嗨～", "bliss": "呼噜呼噜…"][scene]!, seconds: 60)
        case "run":
            enter(.run)
            hopPhase = 1.2
        case "dance":
            enter(.dance)
            requestLoad(.form(.chill))
            say("这首好听～", seconds: 60)
        default:
            enter(.sit)
            say("出来玩咯！", seconds: 60)
        }
        if scene == "pet" || scene == "yarn" { particles = particles.map { var p = $0; p.life = 600; p.v = .zero; return p } }
        modeUntil = .infinity
        let rect = CGRect(x: screenFrame.midX - 380, y: screenFrame.maxY - (floorY - 40 + 420), width: 760, height: 420)
        try? "\(Int(rect.minX)),\(Int(rect.minY)),\(Int(rect.width)),\(Int(rect.height))".write(toFile: "/tmp/meow-desk-rect.txt", atomically: true, encoding: .utf8)
    }
}

// MARK: - Views

final class DeskStageView: NSView {
    weak var pet: DesktopPetController?
    var backdrop: CGRect?
    override var isOpaque: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        guard let backdrop else { return }
        // UIReview only: a neutral "desktop" so preview captures do not include real screen content.
        let path = NSBezierPath(roundedRect: backdrop, xRadius: 18, yRadius: 18)
        NSGradient(colors: [NSColor(calibratedRed: 0.16, green: 0.18, blue: 0.27, alpha: 1), NSColor(calibratedRed: 0.32, green: 0.25, blue: 0.36, alpha: 1)])?.draw(in: path, angle: 90)
        NSColor(white: 1, alpha: 0.08).setFill()
        NSBezierPath(rect: CGRect(x: backdrop.minX, y: backdrop.minY, width: backdrop.width, height: 40)).fill()
    }
    override func mouseDown(with event: NSEvent) { MainActor.assumeIsolated { pet?.pointerDown(event) } }
    override func mouseDragged(with event: NSEvent) { MainActor.assumeIsolated { pet?.pointerDragged(event) } }
    override func mouseUp(with event: NSEvent) { MainActor.assumeIsolated { pet?.pointerUp(event) } }
    override func rightMouseDown(with event: NSEvent) { MainActor.assumeIsolated { pet?.contextMenu(event, in: self) } }
    override func scrollWheel(with event: NSEvent) { MainActor.assumeIsolated { pet?.scrolled(event) } }
}

final class DeskCatView: NSView {
    weak var pet: DesktopPetController?
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        guard let c = NSGraphicsContext.current?.cgContext else { return }
        c.interpolationQuality = .high
        MainActor.assumeIsolated { pet?.drawCat(in: c, bounds: bounds) }
    }
}

final class DeskToyView: NSView {
    weak var pet: DesktopPetController?
    let kind: DeskToy
    init(kind: DeskToy) { self.kind = kind; super.init(frame: .zero) }
    required init?(coder: NSCoder) { nil }
    override var isOpaque: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        guard let c = NSGraphicsContext.current?.cgContext else { return }
        MainActor.assumeIsolated { pet?.drawToy(kind, in: c, bounds: bounds) }
    }
}

// MARK: - Procedural props (never the cat)

enum DeskArt {
    struct Anim: @unchecked Sendable {
        let frames: [CGImage]
        let aspect: CGFloat
        /// The cat's bounds in frame 0, normalised to the frame (y down). Used to anchor feet/head.
        let box: CGRect
        /// How many full gait cycles the walk/run clips contain (frames map to distance walked).
        static let gaitCycles: [String: Int] = ["walk": 4, "run": 6]
    }
    nonisolated static func decodeAnim(_ url: URL, maxSide: Int) -> Anim? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let n = CGImageSourceGetCount(src)
        guard n > 1 else { return nil }
        let opts = [kCGImageSourceThumbnailMaxPixelSize: maxSide,
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceShouldCacheImmediately: true] as CFDictionary
        var frames: [CGImage] = []
        frames.reserveCapacity(n)
        for i in 0..<n {
            guard let f = CGImageSourceCreateThumbnailAtIndex(src, i, opts) else { continue }
            frames.append(f)
        }
        guard let first = frames.first else { return nil }
        let w = first.width, h = first.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(first, in: CGRect(x: 0, y: 0, width: w, height: h))
        var minX = w, maxX = -1, minY = h, maxY = -1
        for y in 0..<h { for x in 0..<w where px[(y * w + x) * 4 + 3] > 24 {
            if x < minX { minX = x }; if x > maxX { maxX = x }; if y < minY { minY = y }; if y > maxY { maxY = y }
        } }
        guard maxX > minX, maxY > minY else { return nil }
        let box = CGRect(x: CGFloat(minX) / CGFloat(w), y: CGFloat(minY) / CGFloat(h),
                         width: CGFloat(maxX - minX + 1) / CGFloat(w), height: CGFloat(maxY - minY + 1) / CGFloat(h))
        return Anim(frames: frames, aspect: CGFloat(w) / CGFloat(max(1, h)), box: box)
    }
    enum BoxPart { case back, front }

    /// Fraction of the image height that is transparent below the cat's feet.
    static func bottomInset(_ image: CGImage) -> CGFloat {
        let h = 120
        let w = max(1, Int(CGFloat(image.width) / CGFloat(max(1, image.height)) * CGFloat(h)))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = ctx.data else { return 0 }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let bytes = data.bindMemory(to: UInt8.self, capacity: w * h * 4)
        for row in stride(from: h - 1, through: 0, by: -1) {
            for x in 0..<w where bytes[(row * w + x) * 4 + 3] > 40 {
                return CGFloat(h - 1 - row) / CGFloat(h)
            }
        }
        return 0
    }

    /// Crop transparent margins so each pose's feet sit on the ground and sizes compare fairly.
    static func cropToAlpha(_ image: CGImage) -> CGImage {
        let w = image.width, h = image.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = ctx.data else { return image }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let bytes = data.bindMemory(to: UInt8.self, capacity: w * h * 4)
        var minX = w, minY = h, maxX = -1, maxY = -1
        for y in 0..<h { for x in 0..<w where bytes[(y * w + x) * 4 + 3] > 24 {
            if x < minX { minX = x }; if x > maxX { maxX = x }; if y < minY { minY = y }; if y > maxY { maxY = y }
        } }
        guard maxX > minX, maxY > minY else { return image }
        return image.cropping(to: CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)) ?? image
    }

    static func drawYarn(_ c: CGContext, center p: CGPoint, radius r: CGFloat, angle: CGFloat) {
        c.saveGState()
        c.setShadow(offset: CGSize(width: 0, height: -2), blur: 4, color: NSColor(white: 0, alpha: 0.35).cgColor)
        c.setFillColor(NSColor(calibratedRed: 0.93, green: 0.6, blue: 0.66, alpha: 1).cgColor)
        c.fillEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
        c.restoreGState()
        c.saveGState()
        c.addEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
        c.clip()
        c.translateBy(x: p.x, y: p.y)
        c.rotate(by: angle)
        c.setStrokeColor(NSColor(calibratedRed: 1, green: 0.82, blue: 0.85, alpha: 0.9).cgColor)
        c.setLineWidth(1.6)
        for i in 0..<5 {
            let o = CGFloat(i - 2) * r * 0.38
            c.addEllipse(in: CGRect(x: -r * 1.4 + o * 0.3, y: o - r * 0.5, width: r * 2.8, height: r))
        }
        c.strokePath()
        c.setStrokeColor(NSColor(calibratedRed: 0.8, green: 0.45, blue: 0.52, alpha: 0.7).cgColor)
        c.setLineWidth(1.2)
        c.addArc(center: CGPoint(x: r * 0.2, y: -r * 0.1), radius: r * 0.7, startAngle: 0.4, endAngle: 2.6, clockwise: false)
        c.strokePath()
        c.restoreGState()
        c.setStrokeColor(NSColor(calibratedRed: 0.93, green: 0.6, blue: 0.66, alpha: 1).cgColor)
        c.setLineWidth(1.4)
        c.move(to: CGPoint(x: p.x + r * 0.8, y: p.y - r * 0.6))
        c.addCurve(to: CGPoint(x: p.x + r * 1.55, y: p.y - r * 1.05), control1: CGPoint(x: p.x + r * 1.2, y: p.y - r * 0.4), control2: CGPoint(x: p.x + r * 1.1, y: p.y - r * 1.1))
        c.strokePath()
    }

    static func drawFish(_ c: CGContext, rect r: CGRect) {
        let body = CGRect(x: r.minX, y: r.minY + r.height * 0.1, width: r.width * 0.74, height: r.height * 0.8)
        c.setFillColor(NSColor(calibratedRed: 0.98, green: 0.72, blue: 0.5, alpha: 1).cgColor)
        c.fillEllipse(in: body)
        c.move(to: CGPoint(x: body.maxX - 3, y: r.midY))
        c.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
        c.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        c.closePath()
        c.fillPath()
        c.setFillColor(NSColor(white: 0.1, alpha: 1).cgColor)
        c.fillEllipse(in: CGRect(x: body.minX + body.width * 0.2, y: body.midY, width: 3, height: 3))
        c.setStrokeColor(NSColor(calibratedRed: 0.86, green: 0.55, blue: 0.36, alpha: 1).cgColor)
        c.setLineWidth(1)
        for i in 1...2 {
            let x = body.minX + body.width * (0.38 + CGFloat(i) * 0.16)
            c.move(to: CGPoint(x: x, y: body.minY + 3)); c.addLine(to: CGPoint(x: x - 2, y: body.maxY - 3))
        }
        c.strokePath()
    }

    static func drawBox(_ c: CGContext, rect r: CGRect, part: BoxPart, flipped: Bool) {
        let up: CGFloat = flipped ? -1 : 1
        let topY = flipped ? r.minY : r.maxY
        let face = NSColor(calibratedRed: 0.82, green: 0.69, blue: 0.55, alpha: 1)
        let dark = NSColor(calibratedRed: 0.42, green: 0.33, blue: 0.26, alpha: 1)
        let flap = NSColor(calibratedRed: 0.74, green: 0.6, blue: 0.47, alpha: 1)
        switch part {
        case .back:
            // Opening and the two back flaps.
            c.setFillColor(dark.cgColor)
            c.fill(CGRect(x: r.minX + 3, y: flipped ? topY - 8 : topY - 2, width: r.width - 6, height: 10))
            c.setFillColor(flap.cgColor)
            c.move(to: CGPoint(x: r.minX + 4, y: topY + up * 6))
            c.addLine(to: CGPoint(x: r.minX + r.width * 0.42, y: topY + up * 6))
            c.addLine(to: CGPoint(x: r.minX + r.width * 0.36, y: topY + up * 24))
            c.addLine(to: CGPoint(x: r.minX + 10, y: topY + up * 22))
            c.closePath()
            c.move(to: CGPoint(x: r.maxX - 4, y: topY + up * 6))
            c.addLine(to: CGPoint(x: r.maxX - r.width * 0.42, y: topY + up * 6))
            c.addLine(to: CGPoint(x: r.maxX - r.width * 0.36, y: topY + up * 24))
            c.addLine(to: CGPoint(x: r.maxX - 10, y: topY + up * 22))
            c.closePath()
            c.fillPath()
        case .front:
            let path = CGPath(roundedRect: r, cornerWidth: 3, cornerHeight: 3, transform: nil)
            c.saveGState()
            c.setShadow(offset: CGSize(width: 0, height: flipped ? 2 : -2), blur: 5, color: NSColor(white: 0, alpha: 0.3).cgColor)
            c.setFillColor(face.cgColor)
            c.addPath(path); c.fillPath()
            c.restoreGState()
            // Front flaps folded outwards.
            c.setFillColor(flap.cgColor)
            c.move(to: CGPoint(x: r.minX, y: topY))
            c.addLine(to: CGPoint(x: r.minX - 10, y: topY + up * 10))
            c.addLine(to: CGPoint(x: r.minX + r.width * 0.3, y: topY + up * 12))
            c.addLine(to: CGPoint(x: r.minX + r.width * 0.34, y: topY))
            c.closePath()
            c.move(to: CGPoint(x: r.maxX, y: topY))
            c.addLine(to: CGPoint(x: r.maxX + 10, y: topY + up * 10))
            c.addLine(to: CGPoint(x: r.maxX - r.width * 0.3, y: topY + up * 12))
            c.addLine(to: CGPoint(x: r.maxX - r.width * 0.34, y: topY))
            c.closePath()
            c.fillPath()
            c.setStrokeColor(NSColor(calibratedRed: 0.62, green: 0.5, blue: 0.4, alpha: 0.8).cgColor)
            c.setLineWidth(1)
            c.move(to: CGPoint(x: r.midX, y: topY)); c.addLine(to: CGPoint(x: r.midX, y: topY - up * r.height * 0.35))
            c.strokePath()
        }
    }

    static func drawLaser(_ c: CGContext, center p: CGPoint) {
        let colors = [NSColor(calibratedRed: 1, green: 0.2, blue: 0.25, alpha: 0.55).cgColor, NSColor(calibratedRed: 1, green: 0.2, blue: 0.25, alpha: 0).cgColor] as CFArray
        if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
            c.drawRadialGradient(g, startCenter: p, startRadius: 0, endCenter: p, endRadius: 16, options: [])
        }
        c.setFillColor(NSColor(calibratedRed: 1, green: 0.35, blue: 0.38, alpha: 1).cgColor)
        c.fillEllipse(in: CGRect(x: p.x - 4.5, y: p.y - 4.5, width: 9, height: 9))
        c.setFillColor(NSColor(white: 1, alpha: 0.8).cgColor)
        c.fillEllipse(in: CGRect(x: p.x - 1.5, y: p.y - 0.5, width: 3, height: 3))
    }

    static func drawFeather(_ c: CGContext, tip: CGPoint, handle: CGPoint, sway: CGFloat) {
        c.setStrokeColor(NSColor(white: 0.85, alpha: 0.9).cgColor)
        c.setLineWidth(1.2)
        c.move(to: handle)
        c.addQuadCurve(to: CGPoint(x: tip.x + 8, y: tip.y + 26), control: CGPoint(x: (handle.x + tip.x) / 2 + sway * 2, y: handle.y - 20))
        c.strokePath()
        c.saveGState()
        c.translateBy(x: tip.x + 8, y: tip.y + 26)
        c.rotate(by: (200 + sway * 3) * .pi / 180)
        let colors: [NSColor] = [NSColor(calibratedRed: 0.97, green: 0.72, blue: 0.8, alpha: 1), NSColor(calibratedRed: 0.72, green: 0.86, blue: 0.95, alpha: 1)]
        for (i, color) in colors.enumerated() {
            c.saveGState()
            c.rotate(by: CGFloat(i == 0 ? -0.22 : 0.22))
            c.setFillColor(color.cgColor)
            c.fillEllipse(in: CGRect(x: -5, y: 0, width: 10, height: 30))
            c.restoreGState()
        }
        c.setStrokeColor(NSColor(white: 1, alpha: 0.7).cgColor)
        c.setLineWidth(0.8)
        c.move(to: .zero); c.addLine(to: CGPoint(x: 0, y: 30))
        c.strokePath()
        c.restoreGState()
    }
}
