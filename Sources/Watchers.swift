import AppKit
import ApplicationServices
import Combine
import EventKit

struct MirroredNotification: Identifiable, Equatable {
    let id: String
    let app: String
    let title: String
    let body: String
    let date: Date
    var icon: NSImage? { Accessibility.icon(forAppNamed: app) }
}

enum Accessibility {
    static var trusted: Bool { AXIsProcessTrusted() }

    static func requestTrust() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value
    }

    static func string(_ element: AXUIElement, _ name: String) -> String? {
        attribute(element, name) as? String
    }

    static func children(_ element: AXUIElement) -> [AXUIElement] {
        attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
    }

    static func icon(forAppNamed name: String) -> NSImage? {
        if let app = NSWorkspace.shared.runningApplications.first(where: { $0.localizedName == name }) { return app.icon }
        for folder in ["/Applications", "/System/Applications", "/System/Applications/Utilities"] {
            let path = "\(folder)/\(name).app"
            if FileManager.default.fileExists(atPath: path) { return NSWorkspace.shared.icon(forFile: path) }
        }
        return nil
    }

    /// Title of the focused window in the frontmost app. Only used when the user turns it on.
    static func focusedWindowTitle(pid: pid_t) -> String? {
        guard trusted else { return nil }
        let app = AXUIElementCreateApplication(pid)
        guard let window = attribute(app, kAXFocusedWindowAttribute) else { return nil }
        let title = string(window as! AXUIElement, kAXTitleAttribute)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return title?.isEmpty == false ? title : nil
    }
}

/// Mirrors notification banners and Dock badges into the island.
/// Reads only what macOS already shows on screen, through the Accessibility API.
@MainActor
final class NotificationWatcher: ObservableObject {
    @Published private(set) var recent: [MirroredNotification] = []
    @Published private(set) var badges: [String: String] = [:]
    @Published private(set) var trusted = Accessibility.trusted

    var onNotification: ((MirroredNotification) -> Void)?
    var onBadge: ((String, String) -> Void)?

    private let settings: SettingsStore
    private var timer: Timer?
    private var seen: [String: Date] = [:]
    private var ticks = 0
    private var badgesPrimed = false
    private var badgeEmptyScans = 0
    private var goneBadges: [String: (label: String, at: Date)] = [:]

    init(settings: SettingsStore) {
        self.settings = settings
        if UIReview.isEnabled {
            trusted = true
            badges = ["Slack": "3", "Messages": "15", "微信": "76"]
            recent = [MirroredNotification(id: "ui-preview", app: "Messages", title: "妈妈", body: "今晚回家吃饭吗？", date: Date().addingTimeInterval(-120)),
                      MirroredNotification(id: "ui-preview-2", app: "Slack", title: "#design", body: "新版首页的截图我看过了，很清爽。", date: Date().addingTimeInterval(-900)),
                      MirroredNotification(id: "ui-preview-3", app: "WeChat", title: "小林", body: "周末一起去看展吗", date: Date().addingTimeInterval(-3600))]
            return
        }
        timer = Timer.scheduledTimer(withTimeInterval: 0.8, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer?.tolerance = 0.3
    }

    var unreadTotal: Int {
        badges.values.reduce(0) { $0 + (Int($1) ?? 1) }
    }

    func clear() { recent = [] }

    private func tick() {
        ticks += 1
        if ticks % 5 == 1 { trusted = Accessibility.trusted }
        guard trusted else { return }
        if settings.notificationsMirror { scanBanners() }
        if settings.dockBadges, ticks % 6 == 0 { scanBadges() }
    }

    private func scanBanners() {
        guard let center = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.notificationcenterui").first else { return }
        let app = AXUIElementCreateApplication(center.processIdentifier)
        let windows = Accessibility.attribute(app, kAXWindowsAttribute) as? [AXUIElement] ?? []
        guard !windows.isEmpty else { return }
        var found: [MirroredNotification] = []
        for window in windows { collect(window, depth: 0, into: &found) }
        let now = Date()
        seen = seen.filter { now.timeIntervalSince($0.value) < 600 }
        for item in found where seen[item.id] == nil {
            seen[item.id] = now
            recent.insert(item, at: 0)
            if recent.count > 20 { recent.removeLast(recent.count - 20) }
            onNotification?(item)
        }
    }

    private func collect(_ element: AXUIElement, depth: Int, into result: inout [MirroredNotification]) {
        guard depth < 9 else { return }
        if Accessibility.string(element, kAXSubroleAttribute) == "AXNotificationCenterBanner" {
            if let item = parse(element) { result.append(item) }
            return
        }
        for child in Accessibility.children(element) { collect(child, depth: depth + 1, into: &result) }
    }

    private func parse(_ banner: AXUIElement) -> MirroredNotification? {
        var title = "", subtitle = "", body = ""
        for child in Accessibility.children(banner) {
            let value = Accessibility.string(child, kAXValueAttribute) ?? ""
            switch Accessibility.string(child, kAXIdentifierAttribute) {
            case "title": title = value
            case "subtitle": subtitle = value
            case "body": body = value
            default: break
            }
        }
        let description = Accessibility.string(banner, kAXDescriptionAttribute) ?? ""
        // The description starts with the app name, followed by "title, subtitle, body".
        var app = ""
        if !title.isEmpty, let range = description.range(of: " " + title) {
            app = String(description[..<range.lowerBound])
        } else if let space = description.firstIndex(of: " ") {
            app = String(description[..<space])
        }
        if app.isEmpty { app = "通知" }
        let headline = [title, subtitle].filter { !$0.isEmpty }.joined(separator: " · ")
        guard !headline.isEmpty || !body.isEmpty else { return nil }
        let identity = Accessibility.string(banner, kAXIdentifierAttribute) ?? "\(app)|\(headline)|\(body)"
        return MirroredNotification(id: identity, app: app, title: headline, body: body, date: Date())
    }

    private func scanBadges() {
        guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { return }
        let root = AXUIElementCreateApplication(dock.processIdentifier)
        var next: [String: String] = [:]
        for list in Accessibility.children(root) {
            for item in Accessibility.children(list) {
                guard let label = Accessibility.string(item, "AXStatusLabel"), !label.isEmpty,
                      let name = Accessibility.string(item, kAXTitleAttribute) else { continue }
                next[name] = label
            }
        }
        // An empty list while badges were showing is the Dock reloading, not "all read".
        if next.isEmpty && !badges.isEmpty && badgeEmptyScans < 2 { badgeEmptyScans += 1; return }
        badgeEmptyScans = 0
        let now = Date()
        for (name, label) in badges where next[name] == nil { goneBadges[name] = (label, now) }
        goneBadges = goneBadges.filter { now.timeIntervalSince($0.value.at) < 180 && next[$0.key] == nil }
        if badgesPrimed {
            for (name, label) in next {
                let prior = badges[name] ?? goneBadges[name]?.label
                let old = Int(prior ?? "0") ?? 0
                let new = Int(label) ?? (prior == nil ? 1 : old)
                if new > old { onBadge?(name, label) }
            }
        }
        badgesPrimed = true
        if next != badges { badges = next }
    }
}

struct MeetingInfo: Equatable {
    let title: String
    let start: Date
    let end: Date
    let location: String?
    let url: URL?
}

/// Upcoming and ongoing events from the system calendar (EventKit).
@MainActor
final class CalendarStore: ObservableObject {
    @Published private(set) var next: MeetingInfo?
    @Published private(set) var today: [MeetingInfo] = []
    @Published private(set) var authorized = false
    // Calendar page (Agenda.swift): today's events, next 7 days of events + dated reminders.
    @Published var agendaToday: [AgendaItem] = []
    @Published var upcoming: [AgendaDay] = []
    @Published var agendaAuthorized = false
    @Published var remindersAuthorized = false
    @Published var completing: Set<String> = []

    var onSoon: ((MeetingInfo) -> Void)?

    let store = EKEventStore()
    private let settings: SettingsStore
    private var timer: Timer?
    private var announced: Set<String> = []

    init(settings: SettingsStore) {
        self.settings = settings
        if UIReview.isEnabled { loadPreviewAgenda(); return }
        authorized = Self.hasAccess
        NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
        reload()
    }

    static var hasAccess: Bool {
        EKEventStore.authorizationStatus(for: .event) == .fullAccess
    }

    func requestAccess() {
        Task {
            let granted = (try? await store.requestFullAccessToEvents()) ?? false
            authorized = granted
            reload()
        }
    }

    /// Minutes until the next meeting, or 0 when it is already running.
    var minutesUntilNext: Int? {
        guard let next else { return nil }
        let delta = next.start.timeIntervalSinceNow
        return delta <= 0 ? 0 : Int((delta / 60).rounded(.up))
    }

    var isRelevant: Bool {
        guard let minutes = minutesUntilNext else { return false }
        return minutes <= 15
    }

    func reload() {
        reloadAgenda()
        authorized = Self.hasAccess
        guard settings.calendarEnabled, authorized else {
            next = nil
            today = []
            return
        }
        let now = Date()
        let endOfDay = Calendar.current.date(bySettingHour: 23, minute: 59, second: 59, of: now) ?? now.addingTimeInterval(86_400)
        let predicate = store.predicateForEvents(withStart: now.addingTimeInterval(-3600 * 4), end: endOfDay, calendars: nil)
        let events = store.events(matching: predicate)
            .filter { !$0.isAllDay && $0.endDate > now }
            .sorted { $0.startDate < $1.startDate }
        today = events.prefix(6).map(Self.info)
        next = events.first.map(Self.info)
        if let next, let minutes = minutesUntilNext, minutes <= 5 {
            let key = "\(next.title)|\(next.start.timeIntervalSince1970)"
            if !announced.contains(key) {
                announced.insert(key)
                onSoon?(next)
            }
        }
    }

    static func info(_ event: EKEvent) -> MeetingInfo {
        var link = event.url
        if link == nil, let notes = event.notes ?? event.location {
            let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
            link = detector?.firstMatch(in: notes, range: NSRange(notes.startIndex..., in: notes))?.url
        }
        return MeetingInfo(title: event.title ?? "会议", start: event.startDate, end: event.endDate, location: event.location, url: link)
    }
}
