import AppKit
import Combine
import SwiftUI

enum WingKind: String {
    case voice, thinking, quiet, manusWaiting, meeting, focus, manusRunning, battery, music, app
}

struct WingItem: Identifiable, Equatable {
    let kind: WingKind
    var symbol: String?
    var icon: NSImage?
    var text: String?
    var tint: Color
    var progress: Double?
    var pulse = false
    var spin = false
    /// Small status dot on the icon's top-right corner (Manus states).
    var dot: Color?
    var id: String { kind.rawValue }

    static func == (a: WingItem, b: WingItem) -> Bool {
        a.kind == b.kind && a.symbol == b.symbol && a.text == b.text && a.progress == b.progress && a.icon === b.icon && a.pulse == b.pulse && a.dot == b.dot
    }
}

/// The single place that decides what the island shows.
/// Left wing: always the cat, in `pose`. Right wing: `wing`, rotating through active items by priority.
@MainActor
final class ActivityCenter: ObservableObject {
    @Published private(set) var items: [WingItem] = []
    @Published private(set) var wing: WingItem?
    @Published private(set) var pose: CatPose = .form(.chill)

    var onPoseToast: ((IslandToast) -> Void)?
    var quietProvider: (() -> Bool)?
    var voiceProvider: (() -> (listening: Bool, speaking: Bool))?
    var thinkingProvider: (() -> Bool)?

    let settings: SettingsStore
    let pet: PetController
    let companion: CompanionStore
    let system: SystemMonitor
    let media: MediaMonitor
    let calendar: CalendarStore
    let manus: ManusStore

    private var temporary: (pose: CatPose, until: Date)?
    /// Tier C: one-off hint (plugged in / fully charged) shown for a few seconds, never resident.
    private var flash: (item: WingItem, until: Date)?
    private var rotation = 0
    private var ticks = 0
    private var timer: Timer?
    private var cancellables = Set<AnyCancellable>()
    private var manusIcon: NSImage? { ManusAppIcon.image }

    init(settings: SettingsStore, pet: PetController, companion: CompanionStore, system: SystemMonitor, media: MediaMonitor, calendar: CalendarStore, manus: ManusStore) {
        self.settings = settings
        self.pet = pet
        self.companion = companion
        self.system = system
        self.media = media
        self.calendar = calendar
        self.manus = manus

        let publishers: [AnyPublisher<Void, Never>] = [
            pet.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
            system.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
            media.$now.map { _ in () }.eraseToAnyPublisher(),
            media.$artwork.map { _ in () }.eraseToAnyPublisher(),
            calendar.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
            manus.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
            settings.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
        ]
        Publishers.MergeMany(publishers)
            .debounce(for: .milliseconds(120), scheduler: DispatchQueue.main)
            .sink { [weak self] in MainActor.assumeIsolated { self?.refresh() } }
            .store(in: &cancellables)

        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer?.tolerance = 0.2
        refresh()
    }

    // MARK: Poses

    func play(_ pose: CatPose, for seconds: Double) {
        temporary = (pose, Date().addingTimeInterval(seconds))
        refresh()
    }

    func handle(_ event: SystemEvent) {
        let tint = meowSage
        switch event {
        case let .pluggedIn(level):
            if settings.chargingPoses { play(.sleep, for: 25) }
            flashWing(WingItem(kind: .battery, symbol: "battery.100percent.bolt", text: "\(level)", tint: meowSage, progress: Double(level) / 100))
            if settings.batteryHUD {
                onPoseToast?(IslandToast(symbol: "battery.100percent.bolt", text: "插上电啦，\(settings.displayName)窝起来打个盹", state: nil, duration: 3.5, kind: "battery", progress: Double(level) / 100, tint: tint, detail: "\(level)%"))
            }
        case let .unplugged(level):
            if settings.chargingPoses { play(.stretch, for: 6) }
            if settings.batteryHUD {
                onPoseToast?(IslandToast(symbol: "battery.75percent", text: "拔掉电源，伸个懒腰起床！", state: nil, duration: 3.2, kind: "battery", progress: Double(level) / 100, tint: meowIvory, detail: "\(level)%"))
            }
        case .fullyCharged:
            if settings.chargingPoses { play(.stretch, for: 6) }
            flashWing(WingItem(kind: .battery, symbol: "battery.100percent", text: "100", tint: meowSage, progress: 1))
            if settings.batteryHUD {
                onPoseToast?(IslandToast(symbol: "battery.100percent", text: "电充满啦，精神满满！", state: nil, duration: 3.5, kind: "battery", progress: 1, tint: tint, detail: "100%"))
            }
        case let .lowBattery(level):
            if settings.batteryHUD {
                onPoseToast?(IslandToast(symbol: "battery.25percent", text: "只剩 \(level)% 电了，\(settings.displayName)好困…快充电", state: nil, duration: 5, priority: 2, kind: "battery", progress: Double(level) / 100, tint: meowAlert, detail: "\(level)%"))
            }
        case let .volume(value, muted):
            guard settings.volumeHUD else { return }
            let symbol = muted || value < 0.01 ? "speaker.slash.fill" : value < 0.34 ? "speaker.wave.1.fill" : value < 0.67 ? "speaker.wave.2.fill" : "speaker.wave.3.fill"
            onPoseToast?(IslandToast(symbol: symbol, text: muted ? "已静音" : "音量", state: nil, duration: 1.6, priority: 0, kind: "volume", progress: muted ? 0 : Double(value), tint: meowIvory, detail: muted ? nil : "\(Int((value * 100).rounded()))"))
        case let .outputDevice(name, headphones):
            guard settings.deviceHUD else { return }
            onPoseToast?(IslandToast(symbol: headphones ? (name.lowercased().contains("airpods") ? "airpods" : "headphones") : "hifispeaker.fill", text: headphones ? "\(name) 已连接" : "声音切换到 \(name)", state: nil, duration: 3, kind: "device", tint: manusBlue))
        }
        refresh()
    }

    private func computePose() -> CatPose {
        if let temporary, temporary.until > Date() { return temporary.pose }
        if temporary != nil { temporary = nil }
        if settings.chargingPoses, system.battery.present {
            if system.isLowBattery { return .sleepy }
            if system.battery.pluggedIn && system.battery.charging && CompanionStore.idleSeconds() > 120 { return .sleep }
        }
        if quietProvider?() == true { return .sleep }
        if settings.manusWatcher, !manus.running.isEmpty, pet.state == .chill, pet.source != .pinned { return .form(.agent) }
        return .form(pet.state)
    }

    // MARK: Wing

    /// Right-wing tiers (see 喵岛-收起态右侧显示逻辑.md):
    /// A needs you now — resident, first one wins; C one-off hint — a few seconds;
    /// B ongoing — rotates among itself every 6 s; D current app — only when nothing else is going on.
    private func flashWing(_ item: WingItem, seconds: Double = 4) {
        flash = (item, Date().addingTimeInterval(seconds))
    }

    private func tierA() -> [WingItem] {
        var result: [WingItem] = []
        if let voice = voiceProvider?(), voice.listening || voice.speaking {
            result.append(WingItem(kind: .voice, symbol: "waveform", tint: meowMint, pulse: true))
        } else if thinkingProvider?() == true {
            result.append(WingItem(kind: .thinking, symbol: "sparkles", tint: meowLilac, spin: true))
        }
        if settings.calendarEnabled, calendar.isRelevant, let minutes = calendar.minutesUntilNext, minutes <= 2 {
            result.append(WingItem(kind: .meeting, symbol: "calendar", text: minutes == 0 ? "中" : "\(minutes)m", tint: meowAlert, pulse: true))
        }
        if settings.manusWatcher, !manus.pending.isEmpty {
            result.append(WingItem(kind: .manusWaiting, symbol: manusIcon == nil ? "sparkles" : nil, icon: manusIcon, text: manus.pending.count > 1 ? "\(manus.pending.count)" : nil, tint: manusWaitTint, pulse: true))
        }
        return result
    }

    private func tierB() -> [WingItem] {
        var result: [WingItem] = []
        if settings.manusWatcher, !manus.running.isEmpty {
            result.append(WingItem(kind: .manusRunning, symbol: manusIcon == nil ? "sparkles" : nil, icon: manusIcon, text: manus.running.count > 1 ? "\(manus.running.count)" : nil, tint: manusBlue, spin: true))
        }
        if companion.focus != .idle {
            let minutes = Int((companion.focusRemaining / 60).rounded(.up))
            result.append(WingItem(kind: .focus, symbol: "timer", text: "\(minutes)", tint: pet.state.theme, progress: companion.focusProgress))
        }
        if media.isPlaying {
            result.append(WingItem(kind: .music, symbol: media.artwork == nil ? "music.note" : nil, icon: media.artwork, text: nil, tint: PetState.chill.theme))
        }
        if settings.calendarEnabled, calendar.isRelevant, let minutes = calendar.minutesUntilNext, minutes > 2 {
            result.append(WingItem(kind: .meeting, symbol: "calendar", text: "\(minutes)m", tint: meowAlert))
        }
        if system.isLowBattery {
            let level = system.battery.level
            result.append(WingItem(kind: .battery, symbol: "battery.25percent", text: "\(level)", tint: meowAlert, progress: Double(level) / 100))
        }
        return result
    }

    /// Everything currently eligible, in display priority (A, C, B, D).
    private func buildItems() -> [WingItem] {
        var result = tierA()
        if let flash, flash.until > Date() { result.append(flash.item) } else if flash != nil { flash = nil }
        let ongoing = tierB()
        result += ongoing
        if result.isEmpty {
            result.append(WingItem(kind: .app, symbol: pet.appIcon == nil ? pet.state.symbol : nil, icon: pet.appIcon, text: nil, tint: pet.state.theme))
        }
        return result
    }

    private func refresh() {
        let newPose = computePose()
        if newPose != pose { pose = newPose }
        let newItems = buildItems()
        if newItems != items { items = newItems }
        pickWing()
    }

    private func pickWing() {
        let next: WingItem?
        if let urgent = tierA().first {
            next = urgent                                   // A: resident
        } else if let flash, flash.until > Date() {
            next = flash.item                               // C: brief hint
        } else {
            let ongoing = items.filter { $0.kind != .app }
            next = ongoing.isEmpty ? items.first : ongoing[rotation % ongoing.count]   // B rotates, else D
        }
        guard let next else { wing = nil; return }
        if wing != next {
            withAnimation(.spring(response: 0.45, dampingFraction: 0.82)) { wing = next }
        }
    }

    private func tick() {
        ticks += 1
        if ticks % 6 == 0 { rotation += 1 }
        refresh()
    }
}


/// The real Manus app icon (Manus Studio is `im.manus.desktop`), looked up once.
@MainActor
enum ManusAppIcon {
    static let image: NSImage? = {
        for id in ["im.manus.desktop", "com.manus.desktop", "ai.manus.desktop"] {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) { return NSWorkspace.shared.icon(forFile: url.path) }
        }
        for path in ["/Applications/Manus Studio.app", "/Applications/Manus.app"] where FileManager.default.fileExists(atPath: path) {
            return NSWorkspace.shared.icon(forFile: path)
        }
        return nil
    }()
}
