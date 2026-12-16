import AppKit
import Combine
import LocalAuthentication
import Security

enum PetSize: String, CaseIterable, Identifiable {
    case small, medium, large
    var id: String { rawValue }
    var title: String {
        switch self {
        case .small: return "小"
        case .medium: return "中"
        case .large: return "大"
        }
    }
    var scale: CGFloat {
        switch self {
        case .small: return 0.85
        case .medium: return 1
        case .large: return 1.2
        }
    }
}

enum MotionMode: String, CaseIterable, Identifiable {
    case always, expandedOnly, still
    var id: String { rawValue }
    var title: String {
        switch self {
        case .always: return "始终播放动画"
        case .expandedOnly: return "仅展开时播放"
        case .still: return "静止（减少动态效果）"
        }
    }
}

@MainActor
final class SettingsStore: ObservableObject {
    private let defaults = MeowDefaults.shared

    @Published var customRules: [String: String] { didSet { defaults.set(customRules, forKey: "customRules") } }
    @Published var customRuleNames: [String: String] { didSet { defaults.set(customRuleNames, forKey: "customRuleNames") } }
    /// Forms that Manus picked for apps the built-in rules did not know.
    @Published var aiRules: [String: String] { didSet { defaults.set(aiRules, forKey: "aiRules") } }
    @Published var aiRuleNames: [String: String] { didSet { defaults.set(aiRuleNames, forKey: "aiRuleNames") } }
    @Published var paused: Bool { didSet { defaults.set(paused, forKey: "paused") } }
    @Published var pinnedRaw: String { didSet { defaults.set(pinnedRaw, forKey: "pinnedState") } }
    @Published var useCustomCat: Bool { didSet { defaults.set(useCustomCat, forKey: "useCustomCat") } }
    @Published var petName: String { didSet { defaults.set(petName, forKey: "petName") } }
    @Published var sizeRaw: String { didSet { defaults.set(sizeRaw, forKey: "petSize") } }
    @Published var motionRaw: String { didSet { defaults.set(motionRaw, forKey: "motionMode") } }
    /// Accent theme: a NoirPalette id, or "page" for one colour per page.
    @Published var themeRaw: String { didSet { defaults.set(themeRaw, forKey: "accentTheme") } }
    @Published var screenID: Int { didSet { defaults.set(screenID, forKey: "screenID") } }
    @Published var showInFullScreen: Bool { didSet { defaults.set(showInFullScreen, forKey: "showInFullScreen") } }
    @Published var islandHidden: Bool { didSet { defaults.set(islandHidden, forKey: "islandHidden") } }
    @Published var autoCutout: Bool { didSet { defaults.set(autoCutout, forKey: "autoCutout") } }
    @Published var stateToasts: Bool { didSet { defaults.set(stateToasts, forKey: "stateToasts") } }
    @Published var restReminder: Bool { didSet { defaults.set(restReminder, forKey: "restReminder") } }
    @Published var chatter: Bool { didSet { defaults.set(chatter, forKey: "chatter") } }

    // System feedback
    @Published var batteryHUD: Bool { didSet { defaults.set(batteryHUD, forKey: "batteryHUD") } }
    @Published var chargingPoses: Bool { didSet { defaults.set(chargingPoses, forKey: "chargingPoses") } }
    @Published var volumeHUD: Bool { didSet { defaults.set(volumeHUD, forKey: "volumeHUD") } }
    @Published var deviceHUD: Bool { didSet { defaults.set(deviceHUD, forKey: "deviceHUD") } }
    @Published var notificationsMirror: Bool { didSet { defaults.set(notificationsMirror, forKey: "notificationsMirror") } }
    @Published var dockBadges: Bool { didSet { defaults.set(dockBadges, forKey: "dockBadges") } }
    @Published var calendarEnabled: Bool { didSet { defaults.set(calendarEnabled, forKey: "calendarEnabled") } }

    // Tools and media
    @Published var clipboardHistory: Bool { didSet { defaults.set(clipboardHistory, forKey: "clipboardHistory") } }
    @Published var lyricsInIsland: Bool { didSet { defaults.set(lyricsInIsland, forKey: "lyricsInIsland") } }
    @Published var launcherApps: [String] { didSet { defaults.set(launcherApps, forKey: "launcherApps") } }

    // Manus and AI
    @Published var manusConnected: Bool
    @Published var kibbleRate: Int { didSet { defaults.set(kibbleRate, forKey: "kibbleRate") } }
    @Published var manusWatcher: Bool { didSet { defaults.set(manusWatcher, forKey: "manusWatcher") } }
    @Published var aiLines: Bool { didSet { defaults.set(aiLines, forKey: "aiLines") } }
    @Published var aiClassify: Bool { didSet { defaults.set(aiClassify, forKey: "aiClassify") } }
    @Published var aiDiary: Bool { didSet { defaults.set(aiDiary, forKey: "aiDiary") } }
    @Published var personality: String { didSet { defaults.set(personality, forKey: "personality") } }
    @Published var windowTitles: Bool { didSet { defaults.set(windowTitles, forKey: "windowTitles") } }
    @Published var voiceEnabled: Bool { didSet { defaults.set(voiceEnabled, forKey: "voiceEnabled") } }
    @Published var aiMemory: String { didSet { defaults.set(String(aiMemory.prefix(1200)), forKey: "aiMemory") } }
    @Published var sceneQuiet: Bool { didSet { defaults.set(sceneQuiet, forKey: "sceneQuiet") } }
    @Published var hotkeyRaw: String { didSet { defaults.set(hotkeyRaw, forKey: "hotkey") } }
    @Published var hotkeyProblem: String?

    init() {
        let d = MeowDefaults.shared
        if !UIReview.isEnabled && !d.bool(forKey: "forms.v2") {
            // Six new forms (2026-11): rewrite saved rules to the new names once.
            func norm(_ rules: [String: String]) -> [String: String] {
                rules.compactMapValues { PetState(rawValue: $0)?.rawValue }
            }
            var custom = norm(d.dictionary(forKey: "customRules") as? [String: String] ?? [:])
            if custom["im.manus.desktop"] == PetState.create.rawValue { custom["im.manus.desktop"] = PetState.agent.rawValue }
            d.set(custom, forKey: "customRules")
            d.set(norm(d.dictionary(forKey: "aiRules") as? [String: String] ?? [:]), forKey: "aiRules")
            if let raw = d.string(forKey: "pinnedState"), let st = PetState(rawValue: raw) { d.set(st.rawValue, forKey: "pinnedState") }
            d.set(true, forKey: "forms.v2")
        }
        customRules = d.dictionary(forKey: "customRules") as? [String: String] ?? [:]
        customRuleNames = d.dictionary(forKey: "customRuleNames") as? [String: String] ?? [:]
        aiRules = d.dictionary(forKey: "aiRules") as? [String: String] ?? [:]
        aiRuleNames = d.dictionary(forKey: "aiRuleNames") as? [String: String] ?? [:]
        if UIReview.isEnabled && UIReview.variant == "settings-stress" {
            aiRules = Dictionary(uniqueKeysWithValues: (1...30).map { ("preview.app.\($0)", "chill") })
            aiRuleNames = Dictionary(uniqueKeysWithValues: (1...30).map { ("preview.app.\($0)", "示例软件 \($0)") })
        }
        paused = d.bool(forKey: "paused")
        pinnedRaw = UIReview.isEnabled ? PetState.chill.rawValue : (d.string(forKey: "pinnedState") ?? "")
        useCustomCat = d.bool(forKey: "useCustomCat")
        petName = d.string(forKey: "petName") ?? "公主"
        sizeRaw = d.string(forKey: "petSize") ?? PetSize.medium.rawValue
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        motionRaw = d.string(forKey: "motionMode") ?? (reduceMotion ? MotionMode.still.rawValue : MotionMode.always.rawValue)
        themeRaw = d.string(forKey: "accentTheme") ?? NoirPalette.byPageID
        if UIReview.isEnabled {
            if CommandLine.arguments.contains("--reduce-motion-preview") { motionRaw = MotionMode.still.rawValue }
            if UIReview.variant == "small-size" { sizeRaw = PetSize.small.rawValue }
            if UIReview.variant == "large-size" { sizeRaw = PetSize.large.rawValue }
        }
        screenID = d.integer(forKey: "screenID")
        showInFullScreen = d.object(forKey: "showInFullScreen") as? Bool ?? true
        islandHidden = d.bool(forKey: "islandHidden")
        autoCutout = d.object(forKey: "autoCutout") as? Bool ?? true
        stateToasts = !UIReview.isEnabled && (d.object(forKey: "stateToasts") as? Bool ?? true)
        restReminder = !UIReview.isEnabled && (d.object(forKey: "restReminder") as? Bool ?? true)
        chatter = !UIReview.isEnabled && (d.object(forKey: "chatter") as? Bool ?? true)

        batteryHUD = !UIReview.isEnabled && (d.object(forKey: "batteryHUD") as? Bool ?? true)
        chargingPoses = !UIReview.isEnabled && (d.object(forKey: "chargingPoses") as? Bool ?? true)
        volumeHUD = !UIReview.isEnabled && (d.object(forKey: "volumeHUD") as? Bool ?? true)
        deviceHUD = !UIReview.isEnabled && (d.object(forKey: "deviceHUD") as? Bool ?? true)
        notificationsMirror = !UIReview.isEnabled && (d.object(forKey: "notificationsMirror") as? Bool ?? true)
        dockBadges = !UIReview.isEnabled && (d.object(forKey: "dockBadges") as? Bool ?? true)
        calendarEnabled = !UIReview.isEnabled && (d.object(forKey: "calendarEnabled") as? Bool ?? true)

        clipboardHistory = !UIReview.isEnabled && (d.object(forKey: "clipboardHistory") as? Bool ?? true)
        lyricsInIsland = d.bool(forKey: "lyricsInIsland")
        launcherApps = d.stringArray(forKey: "launcherApps") ?? Self.defaultLauncher()

        manusConnected = UIReview.isEnabled || d.bool(forKey: "manus.connectedCached")
        kibbleRate = d.object(forKey: "kibbleRate") as? Int ?? 50
        manusWatcher = d.object(forKey: "manusWatcher") as? Bool ?? true
        aiLines = !UIReview.isEnabled && (d.object(forKey: "aiLines") as? Bool ?? true)
        aiClassify = !UIReview.isEnabled && (d.object(forKey: "aiClassify") as? Bool ?? true)
        aiDiary = !UIReview.isEnabled && (d.object(forKey: "aiDiary") as? Bool ?? true)
        personality = d.string(forKey: "personality") ?? "傲娇但很黏人，贪吃，最爱小鱼干，怕吸尘器，喜欢趴在主人的键盘上，偶尔假装高冷。"
        windowTitles = !UIReview.isEnabled && d.bool(forKey: "windowTitles")
        voiceEnabled = !UIReview.isEnabled && d.bool(forKey: "voiceEnabled")
        aiMemory = d.string(forKey: "aiMemory") ?? ""
        sceneQuiet = d.object(forKey: "sceneQuiet") as? Bool ?? true
        hotkeyRaw = d.string(forKey: "hotkey") ?? MeowHotKeyChoice.optionSpace.rawValue
    }

    var pinned: PetState? { PetState(rawValue: pinnedRaw) }
    var size: PetSize { PetSize(rawValue: sizeRaw) ?? .medium }
    var motion: MotionMode { MotionMode(rawValue: motionRaw) ?? .always }
    var displayName: String { petName.isEmpty ? "公主" : petName }

    func setRule(bundleID: String, name: String, state: PetState) {
        customRuleNames[bundleID] = name
        customRules[bundleID] = state.rawValue
    }

    func removeRule(bundleID: String) {
        customRules.removeValue(forKey: bundleID)
        customRuleNames.removeValue(forKey: bundleID)
    }

    func removeAIRule(bundleID: String) {
        aiRules.removeValue(forKey: bundleID)
        aiRuleNames.removeValue(forKey: bundleID)
    }

    func markManusConnection(_ connected: Bool) {
        manusConnected = connected
        MeowDefaults.shared.set(connected, forKey: "manus.connectedCached")
    }

    func saveManusKey(_ key: String?) async throws {
        let clean = key?.trimmingCharacters(in: .whitespacesAndNewlines)
        try await Task.detached(priority: .userInitiated) {
            if let clean, !clean.isEmpty { try Keychain.write("manus", clean) }
            else { try Keychain.delete("manus") }
        }.value
        markManusConnection(clean?.isEmpty == false)
    }

    private static func defaultLauncher() -> [String] {
        [
            "/Applications/Manus Studio.app",
            "/Applications/Manus.app",
            "/Applications/ChatGPT.app",
            "/Applications/Spotify.app",
            "/System/Applications/Notes.app",
            "/System/Applications/Calendar.app",
            "/System/Applications/Utilities/Terminal.app",
            "/System/Applications/System Settings.app",
        ].filter { FileManager.default.fileExists(atPath: $0) }
    }
}

/// Development-phase key storage: a private file only this macOS account can read
/// (~/Library/Application Support/MeowIsland/secrets, folder 0700, file 0600).
/// A self-signed build without a Team ID is recognised by the keychain through its code hash,
/// so every rebuild asked for the login password. Move back to keychain-only once the app
/// is signed with a real Developer ID. Never stored in UserDefaults.
enum LocalSecretFile {
    static var directory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/MeowIsland/secrets", isDirectory: true)
    }
    private static func url(_ account: String) -> URL { directory.appendingPathComponent(account) }

    static func read(_ account: String) -> String? {
        guard let data = try? Data(contentsOf: url(account)),
              let value = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty else { return nil }
        return value
    }
    static func write(_ account: String, _ value: String) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        let target = url(account)
        try Data(value.utf8).write(to: target, options: [.atomic])
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
    }
    static func delete(_ account: String) {
        try? FileManager.default.removeItem(at: url(account))
    }
}

enum Keychain {
    private static let service = "com.shane.meowisland"

    static func read(_ account: String, allowUI: Bool = true) -> String? {
        guard !UIReview.isEnabled else { return nil }
        if let value = LocalSecretFile.read(account) { return value }
        // One-time migration: read the old keychain item (the last prompt), then keep it in the private file.
        guard let value = keychainRead(account, allowUI: allowUI) else { return nil }
        try? LocalSecretFile.write(account, value)
        return value
    }

    private static func keychainRead(_ account: String, allowUI: Bool) -> String? {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        if !allowUI {
            // This is a legacy login-keychain item, not a data-protection item.
            // Keep the verified fail-without-prompt query for diagnostics only.
            query[kSecUseAuthenticationUI as String] = kSecUseAuthenticationUIFail
        }
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data,
              let value = String(data: data, encoding: .utf8), !value.isEmpty else { return nil }
        return value
    }

    static func write(_ account: String, _ value: String) throws {
        guard !UIReview.isEnabled else { return }
        do { try LocalSecretFile.write(account, value) }
        catch { throw ManusError(message: "未能把连接保存到本机文件（\(error.localizedDescription)）。") }
    }

    /// Kept for when the app goes back to keychain storage under a Developer ID signature.
    static func keychainWrite(_ account: String, _ value: String) throws {
        guard !UIReview.isEnabled else { return }
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service, kSecAttrAccount as String: account]
        let update: [String: Any] = [kSecValueData as String: Data(value.utf8)]
        var status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var new = query
            new[kSecValueData as String] = Data(value.utf8)
            new[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            status = SecItemAdd(new as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw ManusError(message: "系统未能保存连接（\(status)）；原有密钥没有被主动删除。") }
    }

    static func delete(_ account: String) throws {
        guard !UIReview.isEnabled else { return }
        LocalSecretFile.delete(account)
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service, kSecAttrAccount as String: account]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw ManusError(message: "系统未能删除连接（\(status)）。") }
    }
}
