import AppKit
import Combine
import CoreGraphics
import SwiftUI

struct IslandToast: Identifiable, Equatable {
    let id = UUID()
    let symbol: String
    let text: String
    let state: PetState?
    var duration: Double = 3.2
    /// Higher priority toasts are never replaced by lower ones while visible.
    var priority = 1
    var url: URL?
    /// Toasts with the same kind replace each other immediately (volume, battery).
    var kind: String?
    var progress: Double?
    var icon: NSImage?
    var tint: Color?
    var detail: String?
    var body: String?
    var sourceApp: String?

    var color: Color { tint ?? state?.theme ?? meowCoral }

    static func == (a: IslandToast, b: IslandToast) -> Bool { a.id == b.id && a.progress == b.progress && a.text == b.text }
}

enum FocusPhase: Equatable {
    case idle
    case running(end: Date, total: TimeInterval)
    case paused(remaining: TimeInterval, total: TimeInterval)
}

/// Local-only companion state. Stores aggregated seconds per form per day, never app names or history.
@MainActor
final class CompanionStore: ObservableObject {
    @Published private(set) var reaction: String?
    @Published var lastAILine: String?
    @Published private(set) var focus: FocusPhase = .idle
    @Published var focusMinutes: Int { didSet { defaults.set(focusMinutes, forKey: "focusMinutes") } }
    @Published private(set) var todaySeconds: [String: Double]
    @Published private(set) var focusDoneToday: Int
    @Published private(set) var focusSecondsToday: Double
    @Published private(set) var now = Date()

    @Published private(set) var kibble: Int
    @Published private(set) var kibbleToday: Int
    @Published private(set) var creditsToday: Int

    var currentState: PetState = .chill
    var onToast: ((IslandToast) -> Void)?
    private var lastMealToast: Date?
    private var pendingMealCredits = 0
    private var pendingMealServings = 0
    var onEat: (() -> Void)?
    var aiLine: (() -> String?)?
    private var creditRemainder: Int

    private let defaults = MeowDefaults.shared
    private let settings: SettingsStore
    private var timer: Timer?
    private var reactionWork: DispatchWorkItem?
    private var dayKey: String
    private var activeSeconds: Double = 0
    private var nextChatter: Double
    private var ticks = 0

    static let presets = [15, 25, 45, 60]

    init(settings: SettingsStore) {
        self.settings = settings
        let d = MeowDefaults.shared
        let key = Self.key(for: Date())
        dayKey = key
        todaySeconds = d.dictionary(forKey: "stats.\(key)") as? [String: Double] ?? [:]
        focusDoneToday = d.integer(forKey: "focusDone.\(key)")
        focusSecondsToday = d.double(forKey: "focusSeconds.\(key)")
        focusMinutes = d.object(forKey: "focusMinutes") as? Int ?? 25
        nextChatter = Double.random(in: 540...900)
        kibble = d.integer(forKey: "companion.kibble")
        kibbleToday = UIReview.isEnabled ? 3 : d.integer(forKey: "kibbleToday.\(key)")
        creditsToday = UIReview.isEnabled ? 150 : d.integer(forKey: "creditsToday.\(key)")
        creditRemainder = d.integer(forKey: "companion.creditRemainder")

        guard !UIReview.isEnabled else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer?.tolerance = 0.2
    }

    // MARK: Derived text

    func statusLine(for state: PetState) -> String {
        if let reaction { return reaction }
        if let lastAILine { return lastAILine }
        return state.line
    }

    var todayTotal: Double { todaySeconds.values.reduce(0, +) }

    func seconds(for state: PetState) -> Double { todaySeconds[state.rawValue] ?? 0 }

    /// Read-only daily snapshot; today's unsaved ticks always come from memory.
    /// Visual review synthesizes the last seven days without consulting defaults.
    func seconds(onDay date: Date) -> [String: Double] {
        if UIReview.isEnabled {
            let calendar = Calendar.current
            let daysAgo = calendar.dateComponents([.day], from: calendar.startOfDay(for: date),
                                                  to: calendar.startOfDay(for: now)).day ?? -1
            guard (0...6).contains(daysAgo) else { return [:] }
            let minutes: [[Double]] = [
                [32, 58, 24, 16, 35, 15],
                [25, 86, 36, 22, 43, 28],
                [18, 41, 28, 14, 24, 15],
                [30, 96, 44, 26, 48, 36],
                [24, 70, 32, 20, 40, 24],
                [20, 52, 24, 18, 30, 16],
                [28, 82, 38, 22, 46, 24],
            ]
            let values = minutes[6 - daysAgo]
            return Dictionary(uniqueKeysWithValues: PetState.allCases.enumerated().map {
                ($0.element.rawValue, values[$0.offset] * 60)
            })
        }
        let key = Self.key(for: date)
        if key == dayKey { return todaySeconds }
        return defaults.dictionary(forKey: "stats.\(key)") as? [String: Double] ?? [:]
    }

    /// Read-only completed focus sessions and seconds for the requested day.
    func focus(onDay date: Date) -> (done: Int, seconds: Double) {
        if UIReview.isEnabled {
            let calendar = Calendar.current
            let daysAgo = calendar.dateComponents([.day], from: calendar.startOfDay(for: date),
                                                  to: calendar.startOfDay(for: now)).day ?? -1
            guard (0...6).contains(daysAgo) else { return (0, 0) }
            let sessions = [3, 4, 2, 5, 4, 2, 4][6 - daysAgo]
            return (sessions, Double(sessions) * 25 * 60)
        }
        let key = Self.key(for: date)
        if key == dayKey { return (focusDoneToday, focusSecondsToday) }
        return (defaults.integer(forKey: "focusDone.\(key)"), defaults.double(forKey: "focusSeconds.\(key)"))
    }

    var focusProgress: Double {
        switch focus {
        case .idle: return 0
        case let .running(end, total): return min(1, max(0, 1 - end.timeIntervalSince(now) / total))
        case let .paused(remaining, total): return min(1, max(0, 1 - remaining / total))
        }
    }

    var focusRemaining: TimeInterval {
        switch focus {
        case .idle: return TimeInterval(focusMinutes * 60)
        case let .running(end, _): return max(0, end.timeIntervalSince(now))
        case let .paused(remaining, _): return remaining
        }
    }

    var isFocusing: Bool {
        if case .running = focus { return true }
        return false
    }

    // MARK: Interactions

    /// Manus credits become kibble. The rate is credits per serving.
    func addCredits(_ credits: Int) {
        guard credits > 0 else { return }
        creditsToday += credits
        let rate = max(1, settings.kibbleRate)
        let total = creditRemainder + credits
        let servings = total / rate
        creditRemainder = total % rate
        defaults.set(creditRemainder, forKey: "companion.creditRemainder")
        defaults.set(creditsToday, forKey: "creditsToday.\(dayKey)")
        guard servings > 0 else { return }
        // Kibble is eaten right away: no buttons, Gongzhu just eats what Manus earned.
        kibble += servings
        kibbleToday += servings
        defaults.set(kibble, forKey: "companion.kibble")
        defaults.set(kibbleToday, forKey: "kibbleToday.\(dayKey)")
        onEat?()
        react(["咔嚓咔嚓，Manus 牌猫粮真香！", "这一口是辛苦钱的味道～", "吃饱了才有力气盯着你干活", "Manus 又给我加餐啦"].randomElement()!)
        save()
        // While Manus works, credits arrive every few seconds; a banner each time made the island
        // pulse constantly. Show one summary at most every 20 minutes.
        pendingMealCredits += credits
        pendingMealServings += servings
        if let last = lastMealToast, Date().timeIntervalSince(last) < 20 * 60 { return }
        lastMealToast = Date()
        let c = pendingMealCredits, n = pendingMealServings
        pendingMealCredits = 0; pendingMealServings = 0
        onToast?(IslandToast(symbol: "takeoutbag.and.cup.and.straw.fill", text: "Manus 用了 \(c) 积分，\(settings.displayName)吃了 \(n) 份猫粮", state: nil, duration: 3.5, kind: "meal", tint: fishOrange))
    }

    func say(_ text: String) { react(text, seconds: 6) }

    private func react(_ text: String, seconds: Double = 2.6) {
        reactionWork?.cancel()
        reaction = text
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.reaction = nil }
        }
        reactionWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
        save()
    }

    // MARK: Focus

    func toggleFocus() {
        switch focus {
        case .idle:
            let total = TimeInterval(focusMinutes * 60)
            focus = .running(end: Date().addingTimeInterval(total), total: total)
            onToast?(IslandToast(symbol: "timer", text: "开始专注 \(focusMinutes) 分钟，我陪着你", state: currentState))
        case let .running(end, total):
            focus = .paused(remaining: max(0, end.timeIntervalSinceNow), total: total)
        case let .paused(remaining, total):
            focus = .running(end: Date().addingTimeInterval(remaining), total: total)
        }
        now = Date()
    }

    func stopFocus() {
        focus = .idle
        now = Date()
    }

    private func finishFocus(total: TimeInterval) {
        focus = .idle
        focusDoneToday += 1
        focusSecondsToday += total
        defaults.set(focusDoneToday, forKey: "focusDone.\(dayKey)")
        defaults.set(focusSecondsToday, forKey: "focusSeconds.\(dayKey)")
        NSSound(named: "Glass")?.play()
        onToast?(IslandToast(symbol: "checkmark.seal.fill", text: "专注完成！今天第 \(focusDoneToday) 个番茄，歇一会儿吧", state: currentState, duration: 6))
    }

    // MARK: Clock

    private func tick() {
        let date = Date()
        now = date
        ticks += 1

        let key = Self.key(for: date)
        if key != dayKey {
            dayKey = key
            todaySeconds = [:]
            focusDoneToday = 0
            focusSecondsToday = 0
            kibbleToday = 0
            creditsToday = 0
        }

        if case let .running(end, total) = focus, end <= date {
            finishFocus(total: total)
        }

        let idle = Self.idleSeconds()
        if idle < 120 {
            todaySeconds[currentState.rawValue, default: 0] += 1
            activeSeconds += 1
            nextChatter -= 1
        } else if idle > 300 {
            activeSeconds = 0
        }

        if settings.restReminder && activeSeconds >= 3600 && !isFocusing {
            activeSeconds = 0
            onToast?(IslandToast(symbol: "cup.and.saucer.fill", text: "已经忙了一小时啦，起来伸个懒腰、喝口水～", state: currentState, duration: 6))
        }

        if nextChatter <= 0 {
            nextChatter = Double.random(in: 540...900)
            if settings.chatter && !isFocusing {
                let line = aiLine?() ?? chatterLine()
                onToast?(IslandToast(symbol: "quote.bubble.fill", text: line, state: currentState, duration: 4.5, kind: "chatter"))
            }
        }

        if ticks % 30 == 0 { save() }
    }

    private func chatterLine() -> String {
        let pool: [PetState: [String]] = [
            .agent: ["AI 在干活，我盯着呢", "进度条又往前走啦", "等它做完一起检查吧"],
            .surf: ["刷到好玩的给我看看", "别刷太久，眼睛要休息哦", "这个看起来好有意思"],
            .chat: ["今天和谁聊得最开心？", "回完消息记得休息眼睛", "有好消息要告诉我哦"],
            .study: ["这一段写得真漂亮", "卡住了就喝口水再想", "划个重点，我帮你记着"],
            .create: ["这个配色好可爱！", "灵感快记下来！", "先画个草稿也很棒"],
            .chill: ["摸会儿鱼也没关系喵～", "这首好好听，单曲循环！", "今天也要开开心心的"],
        ]
        return pool[currentState]?.randomElement() ?? currentState.line
    }

    func save() {
        guard !UIReview.isEnabled else { return }
        defaults.set(todaySeconds, forKey: "stats.\(dayKey)")
    }

    // MARK: Helpers

    static func key(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    /// System-wide time since the last keyboard or mouse input. Needs no extra permission.
    static func idleSeconds() -> Double {
        guard let any = CGEventType(rawValue: ~0) else { return 0 }
        return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: any)
    }

    static func clock(_ interval: TimeInterval) -> String {
        let total = Int(interval.rounded(.up))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    static func duration(_ seconds: Double) -> String {
        let minutes = Int(seconds / 60)
        if minutes < 1 { return seconds > 0 ? "不到 1 分钟" : "0 分钟" }
        if minutes < 60 { return "\(minutes) 分钟" }
        return minutes % 60 == 0 ? "\(minutes / 60) 小时" : "\(minutes / 60) 小时 \(minutes % 60) 分"
    }
}
