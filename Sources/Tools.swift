import AppKit
import EventKit
import Combine
import UniformTypeIdentifiers

struct ShelfItem: Identifiable, Equatable, Codable {
    var id = UUID()
    let path: String
    let added: Date
    /// Only populated by the in-memory visual review fixtures.
    var previewTitle: String? = nil
    var url: URL { URL(fileURLWithPath: path) }
    var name: String { UIReview.isEnabled ? (previewTitle ?? url.lastPathComponent) : url.lastPathComponent }
    var exists: Bool { FileManager.default.fileExists(atPath: path) }
    var icon: NSImage {
        if UIReview.isEnabled, let previewTitle,
           let type = UTType(filenameExtension: (previewTitle as NSString).pathExtension) {
            return NSWorkspace.shared.icon(for: type)
        }
        return NSWorkspace.shared.icon(forFile: path)
    }
}

struct ClipItem: Identifiable, Equatable, Codable {
    var id = UUID()
    let text: String
    let date: Date
    var app: String?
}

struct TodoItem: Identifiable, Equatable, Codable {
    var id = UUID()
    var text: String
    var done = false
    /// Set when the item lives in Apple Reminders (calendarItemIdentifier).
    var reminderID: String?
    var listName: String?
    var due: Date?
}

struct RunningToolApp: Identifiable {
    let id: String
    let name: String
    let url: URL
    let bundleID: String?
    let pid: pid_t?
    var icon: NSImage { NSWorkspace.shared.icon(forFile: url.path) }
}

/// Small everyday tools that live in the island. Everything stays in local UserDefaults.
@MainActor
final class ToolsStore: ObservableObject {
    @Published private(set) var shelf: [ShelfItem] = [] { didSet { save(shelf, "tools.shelf") } }
    @Published private(set) var clips: [ClipItem] = [] { didSet { save(clips, "tools.clips") } }
    @Published var note: String { didSet { defaults.set(note, forKey: "tools.note") } }
    @Published private(set) var todos: [TodoItem] = [] { didSet { if !remindersLinked { save(todos, "tools.todos") } } }
    /// True when todos are read from / written to Apple Reminders.
    @Published private(set) var remindersLinked = false
    @Published private(set) var remindersMessage: String?
    private let reminderStore = EKEventStore()
    private var reminderUUIDs: [String: UUID] = [:]
    private var hiddenDone: Set<String> = Set(MeowDefaults.shared.stringArray(forKey: "tools.reminders.hiddenDone") ?? [])
    private var reminderObserver: NSObjectProtocol?
    @Published private(set) var runningApps: [RunningToolApp] = []
    private var workspaceObservers: Set<AnyCancellable> = []

    var onShelfAdd: ((Int) -> Void)?

    private let defaults = MeowDefaults.shared
    private let settings: SettingsStore
    private var changeCount = 0
    private var timer: Timer?
    private var ignoreNextCopy = false

    init(settings: SettingsStore) {
        self.settings = settings
        note = MeowDefaults.shared.string(forKey: "tools.note") ?? ""
        shelf = load("tools.shelf") ?? []
        clips = load("tools.clips") ?? []
        todos = load("tools.todos") ?? []
        shelf.removeAll { !$0.exists }
        if UIReview.isEnabled {
            loadPreviewTools()
            return
        }
        changeCount = NSPasteboard.general.changeCount
        if Self.remindersAuthorized, defaults.bool(forKey: "tools.reminders.linked") { linkReminders(migrate: false) }
        refreshRunningApps()
        let center = NSWorkspace.shared.notificationCenter
        center.publisher(for: NSWorkspace.didLaunchApplicationNotification)
            .merge(with: center.publisher(for: NSWorkspace.didTerminateApplicationNotification))
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshRunningApps() }
            }
            .store(in: &workspaceObservers)
        timer = Timer.scheduledTimer(withTimeInterval: 0.8, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pollPasteboard() }
        }
        timer?.tolerance = 0.3
    }

    // MARK: Shelf

    @discardableResult
    func addToShelf(_ urls: [URL]) -> Int {
        var seen = Set(shelf.map(\.path))
        var incoming: [ShelfItem] = []
        for url in urls.prefix(128) where url.isFileURL {
            let path = url.standardizedFileURL.path
            guard seen.insert(path).inserted else { continue }
            incoming.append(ShelfItem(path: path, added: Date()))
            if incoming.count == 24 { break }
        }
        guard !incoming.isEmpty else { return 0 }
        // One publish and one persistence write, even for a multi-file drop.
        shelf = Array((incoming + shelf).prefix(24))
        onShelfAdd?(incoming.count)
        return incoming.count
    }

    func removeFromShelf(_ item: ShelfItem) { shelf.removeAll { $0.id == item.id } }
    func clearShelf() { shelf.removeAll() }

    func airDrop(_ items: [ShelfItem]) {
        guard !UIReview.isEnabled else { return }
        let urls = items.filter(\.exists).map(\.url)
        guard !urls.isEmpty, let service = NSSharingService(named: .sendViaAirDrop) else { return }
        NSApp.activate(ignoringOtherApps: true)
        service.perform(withItems: urls)
    }

    func reveal(_ item: ShelfItem) {
        guard !UIReview.isEnabled else { return }
        NSWorkspace.shared.activateFileViewerSelecting([item.url])
    }
    func open(_ item: ShelfItem) {
        guard !UIReview.isEnabled else { return }
        NSWorkspace.shared.open(item.url)
    }

    // MARK: Clipboard

    private func pollPasteboard() {
        guard !UIReview.isEnabled else { return }
        let board = NSPasteboard.general
        guard board.changeCount != changeCount else { return }
        changeCount = board.changeCount
        if ignoreNextCopy {
            ignoreNextCopy = false
            return
        }
        guard settings.clipboardHistory else { return }
        let types = board.types ?? []
        // Respect password managers that mark secrets as concealed or transient.
        let private_ = ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType", "org.nspasteboard.AutoGeneratedType", "com.agilebits.onepassword"]
        if types.contains(where: { private_.contains($0.rawValue) }) { return }
        guard let text = board.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty, text.count < 20_000 else { return }
        clips.removeAll { $0.text == text }
        clips.insert(ClipItem(text: text, date: Date(), app: NSWorkspace.shared.frontmostApplication?.localizedName), at: 0)
        if clips.count > 30 { clips.removeLast(clips.count - 30) }
    }

    func copy(_ text: String) {
        guard !UIReview.isEnabled else { return }
        ignoreNextCopy = false
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(text, forType: .string)
    }

    func removeClip(_ item: ClipItem) { clips.removeAll { $0.id == item.id } }
    func clearClips() { clips.removeAll() }

    // MARK: Todos (Apple Reminders when linked, local fallback otherwise)

    static var remindersAuthorized: Bool { EKEventStore.authorizationStatus(for: .reminder) == .fullAccess }
    static var remindersDenied: Bool {
        let status = EKEventStore.authorizationStatus(for: .reminder)
        return status == .denied || status == .restricted
    }

    /// Ask for Reminders access (system prompt), then move open local todos into
    /// the default Reminders list once and use Reminders as the source of truth.
    func connectReminders() {
        guard !UIReview.isEnabled else { return }
        if Self.remindersAuthorized { linkReminders(migrate: true); return }
        if Self.remindersDenied {
            remindersMessage = "提醒事项权限已关闭，请在系统设置 › 隐私与安全性 › 提醒事项中打开喵岛。"
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Reminders")!)
            return
        }
        Task {
            let granted = (try? await reminderStore.requestFullAccessToReminders()) ?? false
            if granted { linkReminders(migrate: true) }
            else { remindersMessage = "没有获得提醒事项权限，待办仍保存在本机。" }
        }
    }

    func disconnectReminders() {
        guard !UIReview.isEnabled else { return }
        if let reminderObserver { NotificationCenter.default.removeObserver(reminderObserver) }
        reminderObserver = nil
        remindersLinked = false
        defaults.set(false, forKey: "tools.reminders.linked")
        todos = (load("tools.todos") as [TodoItem]?) ?? []
        remindersMessage = "已断开提醒事项，系统里的提醒不会被删除。"
    }

    private func linkReminders(migrate: Bool) {
        guard !UIReview.isEnabled else { return }
        guard reminderStore.defaultCalendarForNewReminders() != nil else {
            remindersMessage = "提醒事项里没有默认列表，请先在“提醒事项”App 中建一个列表。"
            return
        }
        if migrate, !remindersLinked {
            let local = todos.filter { !$0.done && $0.reminderID == nil }
            for item in local.reversed() { _ = createReminder(item.text) }
            if !local.isEmpty { try? reminderStore.commit() }
            if !local.isEmpty { remindersMessage = "已把 \(local.count) 项本机待办移到提醒事项。" }
        }
        save(todos, "tools.todos")
        remindersLinked = true
        defaults.set(true, forKey: "tools.reminders.linked")
        if reminderObserver == nil {
            reminderObserver = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: reminderStore, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.reloadReminders() }
            }
        }
        reloadReminders()
    }

    func reloadReminders() {
        guard !UIReview.isEnabled, remindersLinked else { return }
        let store = reminderStore
        let startOfDay = Calendar.current.startOfDay(for: Date())
        let open = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
        let done = store.predicateForCompletedReminders(withCompletionDateStarting: startOfDay, ending: nil, calendars: nil)
        store.fetchReminders(matching: open) { [weak self] openItems in
            let openRows = (openItems ?? []).map(Self.row)
            store.fetchReminders(matching: done) { doneItems in
                let doneRows = (doneItems ?? []).map(Self.row)
                DispatchQueue.main.async { [weak self] in
                    MainActor.assumeIsolated { self?.applyReminders(open: openRows, done: doneRows) }
                }
            }
        }
    }

    private struct ReminderRow: Sendable { let id: String; let title: String; let done: Bool; let list: String; let due: Date?; let created: Date? }
    nonisolated private static func row(_ r: EKReminder) -> ReminderRow {
        ReminderRow(id: r.calendarItemIdentifier, title: r.title ?? "未命名提醒", done: r.isCompleted,
                    list: r.calendar?.title ?? "提醒事项", due: r.dueDateComponents?.date, created: r.creationDate)
    }

    private func applyReminders(open: [ReminderRow], done: [ReminderRow]) {
        guard remindersLinked else { return }
        func item(_ r: ReminderRow) -> TodoItem {
            let uuid = reminderUUIDs[r.id] ?? UUID()
            reminderUUIDs[r.id] = uuid
            return TodoItem(id: uuid, text: r.title, done: r.done, reminderID: r.id, listName: r.list, due: r.due)
        }
        let openSorted = open.sorted {
            switch ($0.due, $1.due) {
            case let (a?, b?): return a < b
            case (_?, nil): return true
            case (nil, _?): return false
            default: return ($0.created ?? .distantPast) > ($1.created ?? .distantPast)
            }
        }
        todos = openSorted.map(item) + done.filter { !hiddenDone.contains($0.id) }.map(item)
    }

    private func reminder(for item: TodoItem) -> EKReminder? {
        guard let id = item.reminderID else { return nil }
        return reminderStore.calendarItem(withIdentifier: id) as? EKReminder
    }

    private func createReminder(_ text: String) -> EKReminder? {
        guard let list = reminderStore.defaultCalendarForNewReminders() else { return nil }
        let r = EKReminder(eventStore: reminderStore)
        r.title = text
        r.calendar = list
        r.dueDateComponents = nil
        do { try reminderStore.save(r, commit: false); return r } catch { remindersMessage = "写入提醒事项失败：\(error.localizedDescription)"; return nil }
    }

    func addTodo(_ text: String) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        if remindersLinked {
            guard !UIReview.isEnabled else { return }
            if let r = createReminder(value) {
                try? reminderStore.commit()
                let uuid = UUID(); reminderUUIDs[r.calendarItemIdentifier] = uuid
                todos.insert(TodoItem(id: uuid, text: value, reminderID: r.calendarItemIdentifier, listName: r.calendar?.title), at: 0)
            }
            return
        }
        todos.insert(TodoItem(text: value), at: 0)
    }

    func toggleTodo(_ item: TodoItem) {
        guard let index = todos.firstIndex(where: { $0.id == item.id }) else { return }
        if remindersLinked {
            guard !UIReview.isEnabled else { return }
            guard let r = reminder(for: item) else { reloadReminders(); return }
            r.isCompleted.toggle()
            do { try reminderStore.save(r, commit: true) } catch { remindersMessage = "同步失败：\(error.localizedDescription)"; return }
        }
        todos[index].done.toggle()
        todos.sort { !$0.done && $1.done }
    }

    /// In Reminders mode this deletes the reminder from Apple Reminders as well.
    func removeTodo(_ item: TodoItem) {
        if remindersLinked, let r = reminder(for: item) {
            guard !UIReview.isEnabled else { return }
            do { try reminderStore.remove(r, commit: true) } catch { remindersMessage = "删除失败：\(error.localizedDescription)"; return }
        }
        todos.removeAll { $0.id == item.id }
    }

    /// Hides completed items from the island. Reminders keeps its completed history.
    func clearDone() {
        if remindersLinked {
            hiddenDone.formUnion(todos.filter(\.done).compactMap(\.reminderID))
            defaults.set(Array(hiddenDone.suffix(400)), forKey: "tools.reminders.hiddenDone")
        }
        todos.removeAll(where: \.done)
    }
    var openTodos: Int { todos.filter { !$0.done }.count }
    var undatedTodos: [TodoItem] { todos.filter { $0.due == nil } }

    /// The tools page never clears dated reminders that are shown on Focus.
    func clearUndatedDone() {
        if remindersLinked {
            guard !UIReview.isEnabled else { return }
            hiddenDone.formUnion(undatedTodos.filter(\.done).compactMap(\.reminderID))
            defaults.set(Array(hiddenDone.suffix(400)), forKey: "tools.reminders.hiddenDone")
        }
        todos.removeAll { $0.due == nil && $0.done }
    }

    // MARK: Launcher

    var launcher: [URL] {
        if UIReview.isEnabled { return Self.previewLauncherPaths.map { URL(fileURLWithPath: $0) } }
        return settings.launcherApps.map { URL(fileURLWithPath: $0) }.filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    func launch(_ url: URL) {
        guard !UIReview.isEnabled else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    var runningLauncherApps: [RunningToolApp] {
        let favorites = launcher
        let paths = Set(favorites.map { $0.resolvingSymlinksInPath().path })
        let ids = Set(favorites.compactMap { Bundle(url: $0)?.bundleIdentifier })
        return runningApps.filter { app in
            !paths.contains(app.url.resolvingSymlinksInPath().path)
                && !(app.bundleID.map { ids.contains($0) } ?? false)
        }
    }

    private func refreshRunningApps() {
        guard !UIReview.isEnabled else { return }
        let ownID = Bundle.main.bundleIdentifier
        let ownPath = Bundle.main.bundleURL.resolvingSymlinksInPath().path
        var seen: Set<String> = []
        runningApps = NSWorkspace.shared.runningApplications.compactMap { app -> RunningToolApp? in
            guard app.activationPolicy == .regular, !app.isTerminated,
                  app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
                  ownID == nil || app.bundleIdentifier != ownID,
                  let url = app.bundleURL, url.resolvingSymlinksInPath().path != ownPath else { return nil }
            let key = app.bundleIdentifier ?? url.resolvingSymlinksInPath().path
            guard seen.insert(key).inserted else { return nil }
            return RunningToolApp(id: "\(key)-\(app.processIdentifier)",
                                  name: app.localizedName ?? url.deletingPathExtension().lastPathComponent,
                                  url: url, bundleID: app.bundleIdentifier, pid: app.processIdentifier)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func liveApplication(_ app: RunningToolApp) -> NSRunningApplication? {
        guard !UIReview.isEnabled, let pid = app.pid,
              let live = NSRunningApplication(processIdentifier: pid),
              live.activationPolicy == .regular, !live.isTerminated,
              live.bundleURL?.resolvingSymlinksInPath() == app.url.resolvingSymlinksInPath() else { return nil }
        return live
    }

    func activate(_ app: RunningToolApp) {
        liveApplication(app)?.activate(options: [])
    }

    func quit(_ app: RunningToolApp) {
        // Normal termination only; the app may ask to save unsaved work.
        liveApplication(app)?.terminate()
    }

    // MARK: In-memory review fixtures (no system app enumeration or pasteboard access)

    private static let previewLauncherPaths = [
        "/System/Applications/Notes.app", "/System/Applications/Calendar.app",
        "/System/Applications/Reminders.app", "/System/Applications/Preview.app",
        "/System/Applications/Utilities/Terminal.app", "/System/Applications/System Settings.app",
        "/System/Applications/Utilities/Activity Monitor.app"
    ]

    private func loadPreviewTools() {
        let now = Date()
        shelf = [
            ShelfItem(path: "/System/Applications/Preview.app", added: now, previewTitle: "设计草稿.pdf"),
            ShelfItem(path: "/System/Applications/Notes.app", added: now, previewTitle: "灵感清单.txt"),
            ShelfItem(path: "/System/Applications/Calendar.app", added: now, previewTitle: "封面参考.png")
        ]
        clips = [
            ClipItem(text: "先把重要的事，轻轻放在手边。", date: now.addingTimeInterval(-120)),
            ClipItem(text: "周末一起去看展", date: now.addingTimeInterval(-600)),
            ClipItem(text: "设计关键词：留白、秩序、柔和", date: now.addingTimeInterval(-1800)),
            ClipItem(text: "下一步：整理草稿，确认细节", date: now.addingTimeInterval(-3600))
        ]
        let dated = [TodoItem(text: "有日期的示例：明天提交方案", due: now.addingTimeInterval(86400))]
        todos = UIReview.variant == "todo-dated-only" ? dated : [
            TodoItem(text: "整理桌面文件"), TodoItem(text: "给绿植浇水"),
            TodoItem(text: "读几页喜欢的书"), TodoItem(text: "保存今天的灵感", done: true)
        ] + dated
        let sampleApps = [
            ("Safari", "/Applications/Safari.app"), ("访达", "/System/Library/CoreServices/Finder.app"),
            ("音乐", "/System/Applications/Music.app"), ("文本编辑", "/System/Applications/TextEdit.app"),
            ("计算器", "/System/Applications/Calculator.app")
        ]
        runningApps = sampleApps.map { name, path in
            let url = URL(fileURLWithPath: path)
            return RunningToolApp(id: "preview-\(path)", name: name, url: url,
                                  bundleID: Bundle(url: url)?.bundleIdentifier, pid: nil)
        }
    }

    // MARK: Persistence

    private func save<T: Encodable>(_ value: T, _ key: String) {
        if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: key) }
    }

    private func load<T: Decodable>(_ key: String) -> T? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }
}
