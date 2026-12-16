import AppKit
import Combine
import CoreGraphics
import CryptoKit
import Foundation

/// Notification actions only; this never edits a Dock badge or marks messages as read.
@MainActor
final class NotificationActions: ObservableObject {
    @Published private(set) var mutedApps: [String: Date] = [:]

    private static let storageKey = "notificationMute.apps"
    private let defaults: UserDefaults?
    private let clock: () -> Date
    private let calendar: Calendar

    /// Pass nil defaults and an injected clock for fully in-memory policy tests.
    init(defaults: UserDefaults? = .standard,
         now: @escaping () -> Date = Date.init,
         calendar: Calendar = .current) {
        self.defaults = defaults
        self.clock = now
        self.calendar = calendar
        guard !UIReview.isEnabled,
              let stored = defaults?.dictionary(forKey: Self.storageKey) else { return }
        let instant = now()
        for (name, value) in stored {
            guard let clean = AttentionPolicy.canonicalAppName(name),
                  let deadline = value as? Date,
                  AttentionPolicy.isFuture(deadline, relativeTo: instant) else { continue }
            let identity = AttentionPolicy.appIdentity(clean)
            if let old = mutedApps.first(where: { AttentionPolicy.appIdentity($0.key) == identity }) {
                if old.value >= deadline { continue }
                mutedApps.removeValue(forKey: old.key)
            }
            mutedApps[clean] = deadline
        }
        // Drop stale or malformed entries, but touch only our own names/date dictionary.
        persist()
    }

    /// True means macOS accepted an activation/open request, not that a window is ready.
    /// Input is an application *name*, never a path, URL, shell command, or notification link.
    @discardableResult
    func openApp(named name: String) -> Bool {
        guard !UIReview.isEnabled,
              let clean = AttentionPolicy.cleanAppName(name) else { return false }
        let workspace = NSWorkspace.shared
        let normalized = AttentionPolicy.fold(clean)
        let alias = AttentionPolicy.alias(for: clean)
        let running = workspace.runningApplications

        // Prefer the exact running localized name before trying known aliases or installation URLs.
        for app in running where app.localizedName.map({ AttentionPolicy.fold($0) == normalized }) == true {
            if AttentionPolicy.validApplicationURL(app.bundleURL) != nil,
               app.activate(options: [.activateAllWindows]) { return true }
        }
        if let alias {
            for app in running where alias.bundleIDs.contains(app.bundleIdentifier ?? "") ||
                app.localizedName.map({ alias.foldedNames.contains(AttentionPolicy.fold($0)) }) == true {
                if AttentionPolicy.validApplicationURL(app.bundleURL) != nil,
                   app.activate(options: [.activateAllWindows]) { return true }
            }
            for identifier in alias.bundleIDs {
                if let url = workspace.urlForApplication(withBundleIdentifier: identifier),
                   let safe = AttentionPolicy.validApplicationURL(url),
                   Bundle(url: safe)?.bundleIdentifier == identifier,
                   workspace.open(safe) { return true }
            }
        }

        // Only inspect fixed installation directories. No input ever becomes a filesystem path.
        let requestedNames = Set(([clean] + (alias?.names ?? [])).map(AttentionPolicy.fold))
        let roots = [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications/Utilities", isDirectory: true)
        ]
        for root in roots {
            let candidates = (try? FileManager.default.contentsOfDirectory(
                at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]
            )) ?? []
            for candidate in candidates.sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
                where candidate.pathExtension.lowercased() == "app" &&
                    requestedNames.contains(AttentionPolicy.fold(candidate.deletingPathExtension().lastPathComponent)) {
                if let safe = AttentionPolicy.validApplicationURL(candidate), workspace.open(safe) { return true }
            }
        }
        return false
    }

    func muteApp(_ name: String, minutes: Int = 30) {
        guard let clean = AttentionPolicy.canonicalAppName(name) else { return }
        guard let deadline = AttentionPolicy.deadline(minutes: minutes, now: clock()) else {
            unmute(clean)
            return
        }
        removeMatching(clean)
        mutedApps[clean] = deadline
        persist()
    }

    /// Until the next local calendar-day boundary, including DST transitions.
    func muteForToday(_ name: String) {
        guard let clean = AttentionPolicy.canonicalAppName(name) else { return }
        let now = clock()
        guard let tomorrow = calendar.dateInterval(of: .day, for: now)?.end,
              AttentionPolicy.isFuture(tomorrow, relativeTo: now) else { return }
        removeMatching(clean)
        mutedApps[clean] = tomorrow
        persist()
    }

    func unmute(_ name: String) {
        guard let clean = AttentionPolicy.cleanAppName(name) else { return }
        removeMatching(clean)
        persist()
    }

    func isMuted(_ name: String) -> Bool { mutedUntil(name) != nil }

    func mutedUntil(_ name: String) -> Date? {
        refresh()
        guard let clean = AttentionPolicy.cleanAppName(name) else { return nil }
        let identity = AttentionPolicy.appIdentity(clean)
        return mutedApps.filter { AttentionPolicy.appIdentity($0.key) == identity }.values.max()
    }

    /// Optional parent tick; read APIs also prune expired mute entries.
    func refresh() {
        let now = clock()
        let remaining = mutedApps.filter { AttentionPolicy.isFuture($0.value, relativeTo: now) }
        guard remaining != mutedApps else { return }
        mutedApps = remaining
        persist()
    }

    private func removeMatching(_ name: String) {
        let identity = AttentionPolicy.appIdentity(name)
        mutedApps = mutedApps.filter { AttentionPolicy.appIdentity($0.key) != identity }
    }

    private func persist() {
        guard !UIReview.isEnabled, let defaults else { return }
        if mutedApps.isEmpty { defaults.removeObject(forKey: Self.storageKey) }
        else { defaults.set(mutedApps, forKey: Self.storageKey) }
    }
}

/// Local display/speech policy. It creates no timers, observers, network requests, or audio tasks.
@MainActor
final class AttentionCenter: ObservableObject {
    @Published private(set) var reason: String?
    @Published private(set) var deferredCount: Int = 0
    @Published var manualQuietUntil: Date? {
        didSet {
            if let deadline = manualQuietUntil,
               !AttentionPolicy.isFuture(deadline, relativeTo: clock()) {
                manualQuietUntil = nil
            }
            persistManualDeadline()
            publishReason()
        }
    }

    private static let storageKey = "attention.manualQuietUntil"
    private let defaults: UserDefaults?
    private let clock: () -> Date
    private let fullScreenProbe: (NSRunningApplication?) -> Bool
    private var focusing = false
    private var inMeeting = false
    private var meetingAppInFront = false
    private var fullScreenInFront = false
    private var frontmost: NSRunningApplication?
    private var deferredKeys: Set<String> = []
    private var deferredAppKeys: Set<String> = []

    /// The optional probe enables deterministic tests without querying the WindowServer.
    init(defaults: UserDefaults? = .standard,
         now: @escaping () -> Date = Date.init,
         fullScreenProbe: ((NSRunningApplication?) -> Bool)? = nil) {
        self.defaults = defaults
        self.clock = now
        self.fullScreenProbe = fullScreenProbe ?? { app in
            guard !UIReview.isEnabled else { return false }
            return AttentionPolicy.frontmostFillsScreen(app)
        }
        self.reason = nil
        // Read before assigning the observed property: its didSet can persist/remove this key.
        let stored = UIReview.isEnabled ? nil : defaults?.object(forKey: Self.storageKey) as? Date
        self.manualQuietUntil = stored.flatMap {
            AttentionPolicy.isFuture($0, relativeTo: now()) ? $0 : nil
        }
        // Stored expired deadlines are removed immediately, never restored as a new quiet period.
        persistManualDeadline()
        publishReason()
    }

    /// Time-based gating is current even before the next refresh updates the published reason.
    var isQuiet: Bool { currentReason(at: clock()) != nil }

    /// All speech is disallowed while quiet, including priority >= 3 and direct-action HUDs.
    /// UI preview also never authorizes speech.
    var allowsSpeech: Bool { !isQuiet && !UIReview.isEnabled }

    func update(focusing: Bool, inMeeting: Bool, frontmost: NSRunningApplication?) {
        self.focusing = focusing
        self.inMeeting = inMeeting
        self.frontmost = frontmost
        self.meetingAppInFront = AttentionPolicy.isMeetingApplication(
            bundleIdentifier: frontmost?.bundleIdentifier, localizedName: frontmost?.localizedName
        )
        refresh()
    }

    func quiet(for minutes: Int) {
        manualQuietUntil = AttentionPolicy.deadline(minutes: minutes, now: clock())
    }

    /// Cancels manual quiet only. Active focus/meeting/full-screen conditions still apply.
    func resume() {
        manualQuietUntil = nil
        refresh()
    }

    /// Parent may call once a second. No independently running monitor is installed.
    func refresh() {
        if let deadline = manualQuietUntil,
           !AttentionPolicy.isFuture(deadline, relativeTo: clock()) { manualQuietUntil = nil }
        fullScreenInFront = fullScreenProbe(frontmost)
        publishReason()
    }

    /// Only reserved, trusted direct-user-action kinds bypass quiet; notifications must not supply them.
    func shouldDeliver(priority: Int, kind: String? = nil) -> Bool {
        AttentionPolicy.shouldDeliver(quiet: isQuiet, priority: priority, kind: kind)
    }

    /// Call only for a rejected ordinary notification. kind must be its stable opaque event ID,
    /// e.g. "notification:<id>", not a generic "notification" category or its text content.
    /// Deduplicates (canonical app, exact kind) until the digest is consumed. No raw kind is retained.
    func recordDeferred(app: String, kind: String) {
        guard isQuiet, !kind.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let appIdentity = AttentionPolicy.appIdentity(app)
        let key = AttentionPolicy.digestKey(parts: [appIdentity, kind])
        guard deferredKeys.insert(key).inserted else { return }
        deferredAppKeys.insert(AttentionPolicy.digestKey(parts: [appIdentity]))
        deferredCount = deferredKeys.count
    }

    /// One count-only summary after quiet ends; no replay, original text, or unread-badge mutation.
    /// While quiet this returns nil without consuming anything.
    func takeDigest() -> String? {
        refresh()
        guard !isQuiet, deferredCount > 0 else { return nil }
        let summary = "安静期间暂缓了 \(deferredCount) 条通知（\(deferredAppKeys.count) 个应用）。"
        deferredKeys.removeAll(keepingCapacity: false)
        deferredAppKeys.removeAll(keepingCapacity: false)
        deferredCount = 0
        return summary
    }

    private func currentReason(at now: Date) -> String? {
        if let deadline = manualQuietUntil, AttentionPolicy.isFuture(deadline, relativeTo: now) { return "手动安静" }
        if inMeeting { return "会议模式" }
        if meetingAppInFront { return "会议软件在前台" }
        if focusing { return "专注模式" }
        if fullScreenInFront { return "前台窗口铺满屏幕" }
        return nil
    }

    private func publishReason() {
        let next = currentReason(at: clock())
        if reason != next { reason = next }
    }

    private func persistManualDeadline() {
        guard !UIReview.isEnabled, let defaults else { return }
        if let deadline = manualQuietUntil { defaults.set(deadline, forKey: Self.storageKey) }
        else { defaults.removeObject(forKey: Self.storageKey) }
    }
}

// Internal pure policy helpers are intentionally visible to same-module tests, not a service API.
struct AttentionAppAlias {
    let names: [String]
    let bundleIDs: [String]
    var foldedNames: Set<String> { Set(names.map(AttentionPolicy.fold)) }
}

enum AttentionPolicy {
    static let aliases: [AttentionAppAlias] = [
        .init(names: ["微信", "WeChat", "Weixin"], bundleIDs: ["com.tencent.xinWeChat", "com.tencent.WeChat"]),
        .init(names: ["Messages", "信息", "iMessage"], bundleIDs: ["com.apple.MobileSMS"]),
        .init(names: ["Slack"], bundleIDs: ["com.tinyspeck.slackmacgap"]),
        .init(names: ["飞书", "Feishu"], bundleIDs: ["com.electron.lark"]),
        .init(names: ["Lark"], bundleIDs: ["com.larksuite.lark"]),
        .init(names: ["钉钉", "DingTalk"], bundleIDs: ["com.alibaba.DingTalkMac"]),
        .init(names: ["Microsoft Teams", "Teams"], bundleIDs: ["com.microsoft.teams2", "com.microsoft.teams"]),
        .init(names: ["zoom.us", "Zoom"], bundleIDs: ["us.zoom.xos"]),
        .init(names: ["腾讯会议", "Tencent Meeting", "VooV Meeting"], bundleIDs: ["com.tencent.meeting"])
    ]

    static let directInteractionKinds: Set<String> = [
        "volume", "volumeHUD", "hud.volume", "user.volume",
        "brightness", "brightnessHUD", "hud.brightness", "user.brightness",
        "keyboardBacklight", "hud.keyboardBacklight", "user.keyboardBacklight"
    ]

    static func fold(_ value: String) -> String {
        value.precomposedStringWithCanonicalMapping.folding(
            options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX")
        )
    }

    static func cleanAppName(_ value: String) -> String? {
        var clean = value.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping
        guard !clean.isEmpty, clean.count <= 160,
              !clean.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
              !clean.contains("/"), !clean.contains("\\"), !clean.contains(":"),
              !clean.hasPrefix("~"), !clean.hasPrefix(".") else { return nil }
        if clean.lowercased().hasSuffix(".app") { clean = String(clean.dropLast(4)) }
        guard !clean.isEmpty, clean == clean.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        return clean
    }

    static func alias(for name: String) -> AttentionAppAlias? {
        guard let clean = cleanAppName(name) else { return nil }
        return aliases.first { $0.foldedNames.contains(fold(clean)) }
    }

    static func canonicalAppName(_ name: String) -> String? {
        guard let clean = cleanAppName(name) else { return nil }
        return alias(for: clean)?.names.first ?? clean
    }

    static func appIdentity(_ name: String) -> String {
        // Invalid incoming app labels still receive a deterministic, non-content identity for counts.
        fold(canonicalAppName(name) ?? "未知应用")
    }

    static func isFuture(_ date: Date, relativeTo now: Date) -> Bool {
        date.timeIntervalSinceReferenceDate.isFinite && date > now
    }

    static func deadline(minutes: Int, now: Date) -> Date? {
        guard minutes > 0 else { return nil }
        // Defensive upper bound: one year, without Int multiplication/overflow.
        return now.addingTimeInterval(TimeInterval(min(minutes, 525_600)) * 60)
    }

    static func shouldDeliver(quiet: Bool, priority: Int, kind: String?) -> Bool {
        !quiet || priority >= 3 || kind.map { directInteractionKinds.contains($0) } == true
    }

    static func digestKey(parts: [String]) -> String {
        var data = Data()
        for part in parts {
            let bytes = Data(part.utf8)
            // Length prefixes avoid ambiguity from separators in app names or IDs.
            var length = UInt64(bytes.count).bigEndian
            withUnsafeBytes(of: &length) { data.append(contentsOf: $0) }
            data.append(bytes)
        }
        return Data(SHA256.hash(data: data)).base64EncodedString()
    }

    static func isMeetingApplication(bundleIdentifier: String?, localizedName: String?) -> Bool {
        let identifiers: Set<String> = [
            "us.zoom.xos", "com.microsoft.teams", "com.microsoft.teams2", "com.tencent.meeting",
            "com.cisco.webexmeetingsapp", "com.cisco.webex", "com.apple.FaceTime"
        ]
        if let bundleIdentifier, identifiers.contains(bundleIdentifier) { return true }
        let names: Set<String> = Set([
            "zoom.us", "Zoom", "Microsoft Teams", "Teams", "腾讯会议", "Tencent Meeting", "VooV Meeting",
            "Webex", "Cisco Webex Meetings", "FaceTime"
        ].map(fold))
        return localizedName.map { names.contains(fold($0)) } ?? false
    }

    /// Real directory, .app extension, APPL bundle, and an executable located inside that bundle.
    /// This is structural validation, not a code-signing or malware-trust assertion.
    static func validApplicationURL(_ url: URL?) -> URL? {
        guard let url, url.isFileURL else { return nil }
        let resolved = url.standardizedFileURL.resolvingSymlinksInPath()
        guard resolved.pathExtension.lowercased() == "app",
              (try? resolved.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true,
              let bundle = Bundle(url: resolved),
              bundle.object(forInfoDictionaryKey: "CFBundlePackageType") as? String == "APPL",
              let executable = bundle.executableURL?.standardizedFileURL.resolvingSymlinksInPath(),
              executable.path.hasPrefix(resolved.path + "/"),
              FileManager.default.isExecutableFile(atPath: executable.path) else { return nil }
        return resolved
    }

    static func fillsScreen(window: CGRect, screen: CGRect, tolerance: CGFloat = 3) -> Bool {
        let values = [window.minX, window.minY, window.width, window.height,
                      screen.minX, screen.minY, screen.width, screen.height, tolerance]
        guard values.allSatisfy({ $0.isFinite }), tolerance >= 0,
              window.width > 0, window.height > 0, screen.width > 0, screen.height > 0 else { return false }
        return abs(window.minX - screen.minX) <= tolerance &&
            abs(window.minY - screen.minY) <= tolerance &&
            abs(window.maxX - screen.maxX) <= tolerance &&
            abs(window.maxY - screen.maxY) <= tolerance
    }

    @MainActor
    static func frontmostFillsScreen(_ app: NSRunningApplication?) -> Bool {
        guard let app, !app.isTerminated else { return false }
        let screens = NSScreen.screens
        guard let primary = screens.first,
              let windows = CGWindowListCopyWindowInfo(
                [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID
              ) as? [[String: Any]] else { return false }
        // NSScreen uses a bottom-left origin; CGWindow bounds use the primary display's top-left.
        // Use the zero/menu-bar screen, not NSScreen.main (which follows the key window).
        let screenBounds = screens.map { screen in
            CGRect(x: screen.frame.minX, y: primary.frame.maxY - screen.frame.maxY,
                   width: screen.frame.width, height: screen.frame.height)
        }
        // Window list is front-to-back. Only the first visible, normal-layer window of this PID counts.
        for info in windows {
            guard (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == app.processIdentifier,
                  (info[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                  (info[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1 > 0,
                  (info[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue ?? true,
                  let dictionary = info[kCGWindowBounds as String] as? [String: Any] else { continue }
            var bounds = CGRect.zero
            guard CGRectMakeWithDictionaryRepresentation(dictionary as CFDictionary, &bounds),
                  bounds.width > 0, bounds.height > 0 else { continue }
            return screenBounds.contains { fillsScreen(window: bounds, screen: $0) }
        }
        // Missing window metadata is unknown/not fullscreen; no permission request or private fallback.
        return false
    }
}
