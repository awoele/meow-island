import AppKit
import Combine

/// Watches the frontmost app and resolves Gongzhu's state.
/// Priority: paused > pinned > user rule > built-in rule > daily.
@MainActor
final class PetController: ObservableObject {
    @Published private(set) var state: PetState = .chill
    @Published private(set) var appName = "访达"
    @Published private(set) var bundleID: String?
    @Published private(set) var source: RuleSource = .fallback
    @Published private(set) var appIcon: NSImage?

    /// Called once for each app that no rule recognises, so Manus can classify it.
    var onUnknownApp: ((String, String) -> Void)?

    private let settings: SettingsStore
    private let ownBundleID = Bundle.main.bundleIdentifier
    private var pending: DispatchWorkItem?
    private var cancellables = Set<AnyCancellable>()

    init(settings: SettingsStore) {
        self.settings = settings
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(appDidActivate(_:)),
            name: NSWorkspace.didActivateApplicationNotification,
            object: nil
        )
        if let app = NSWorkspace.shared.frontmostApplication { adopt(app) } else { resolve() }

        settings.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.resolve() } }
            .store(in: &cancellables)
    }

    @objc private func appDidActivate(_ notification: Notification) {
        guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
        // Opening MeowIsland's own settings must not turn the cat into "unknown app".
        guard app.bundleIdentifier != ownBundleID else { return }
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.adopt(app) }
        }
        pending = work
        // Wait until the user settles on an app, so fast Command-Tab does not flicker.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    private func adopt(_ app: NSRunningApplication) {
        guard app.bundleIdentifier != ownBundleID else { return }
        bundleID = app.bundleIdentifier
        appName = app.localizedName ?? app.bundleIdentifier ?? "未知软件"
        appIcon = app.icon
        resolve()
    }

    func resolve() {
        if settings.paused {
            if source != .paused { source = .paused }
            return
        }
        if let pinned = settings.pinned {
            apply(pinned, .pinned)
            return
        }
        let result = RuleEngine.resolve(bundleID: bundleID, appName: appName, customRules: settings.customRules, aiRules: settings.aiRules)
        apply(result.0, result.1)
        if result.1 == .fallback, let bundleID, !RuleEngine.neverAsk.contains(bundleID) {
            onUnknownApp?(bundleID, appName)
        }
    }

    private func apply(_ newState: PetState, _ newSource: RuleSource) {
        if source != newSource { source = newSource }
        if state != newState { state = newState }
    }
}
