import AppKit
import Combine
import Foundation

struct ManusError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// Thin client for https://api.manus.ai v2. Responses are parsed as loose JSON
/// because only a handful of fields are needed.
struct ManusAPI: Sendable {
    let key: String
    private static let base = URL(string: "https://api.manus.ai/v2/")!

    func get(_ endpoint: String, _ query: [String: String] = [:]) async throws -> [String: Any] {
        var components = URLComponents(url: Self.base.appendingPathComponent(endpoint), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { components.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } }
        var request = URLRequest(url: components.url!)
        request.timeoutInterval = 25
        return try await send(request)
    }

    func post(_ endpoint: String, _ body: [String: Any]) async throws -> [String: Any] {
        var request = URLRequest(url: Self.base.appendingPathComponent(endpoint))
        request.httpMethod = "POST"
        request.timeoutInterval = 40
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return try await send(request)
    }

    private func send(_ original: URLRequest) async throws -> [String: Any] {
        var request = original
        request.setValue(key, forHTTPHeaderField: "x-manus-api-key")
        let (data, response) = try await URLSession.shared.data(for: request)
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if json["ok"] as? Bool == true { return json }
        let error = json["error"] as? [String: Any]
        let message = error?["message"] as? String ?? "Manus 返回了错误（HTTP \(status)）"
        if status == 401 || status == 403 { throw ManusError(message: "API 密钥无效或没有权限：\(message)") }
        if status == 429 { throw ManusError(message: "请求太频繁，稍后再试") }
        throw ManusError(message: message)
    }

    static func messages(_ json: [String: Any]) -> [[String: Any]] {
        json["messages"] as? [[String: Any]] ?? []
    }
}

struct ManusTask: Identifiable, Equatable {
    let id: String
    var title: String
    var status: String
    var credits: Int
    var url: URL?
    var updatedAt: Date
    var backgroundJobs: Bool?
    var completionVerified = false

    init?(_ json: [String: Any]) {
        guard let id = json["id"] as? String else { return nil }
        self.id = id
        title = (json["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "未命名任务"
        status = json["status"] as? String ?? "unknown"
        backgroundJobs = json["has_running_background_jobs"] as? Bool
        credits = (json["credit_usage"] as? NSNumber)?.intValue ?? 0
        url = (json["task_url"] as? String).flatMap(URL.init(string:)) ?? URL(string: "https://manus.im/app/\(id)")
        updatedAt = Date(timeIntervalSince1970: (json["updated_at"] as? NSNumber)?.doubleValue ?? Date().timeIntervalSince1970)
    }

    var statusTitle: String {
        switch status {
        case "running": return "运行中"
        case "waiting": return "等你处理"
        case "error": return "出错了"
        case "stopped": return completionVerified ? "已完成" : backgroundJobs == true ? "后台处理中" : "已停止 · 待核实"
        default: return "状态未知"
        }
    }
}

/// A pending decision Manus is waiting on, rendered as Gongzhu's "card".
struct ManusPending: Identifiable, Equatable {
    enum Kind: Equatable { case confirm, question, other }
    let id: String
    let taskID: String
    let taskTitle: String
    let kind: Kind
    let eventID: String?
    let eventType: String
    let text: String
    let options: [String]
    let acceptsBoolean: Bool
    let url: URL?
}

@MainActor
final class ManusStore: ObservableObject {
    @Published private(set) var tasks: [ManusTask] = []
    @Published private(set) var pending: [ManusPending] = []
    @Published private(set) var balance: Int?
    @Published private(set) var lastError: String?
    @Published private(set) var lastSync: Date?
    @Published private(set) var askBusy = false
    @Published private(set) var loadingCredentials = false
    @Published private(set) var defaultMainAvailable: Bool?
    var needsConversationChoice: Bool { conversation.targetID == "agent-default-main_task" && defaultMainAvailable == false }
    var onDefaultTarget: Bool { conversation.targetID == "agent-default-main_task" }
    private var cachedAPI: ManusAPI?
    private var credentialTask: Task<Void, Never>?
    private var credentialGeneration = UUID()

    lazy var conversation = ManusConversationStore(apiProvider: { [weak self] in self?.api }, defaults: MeowDefaults.shared, preview: UIReview.isEnabled)
    private lazy var utilitySession: ManusUtilitySession = {
        let session = ManusUtilitySession(defaults: MeowDefaults.shared, preview: UIReview.isEnabled)
        session.onCreated = { [weak self] id in
            self?.rememberInternal(id)
            self?.seenCredits[id] = 0
        }
        return session
    }()
    private var credentialsAttempted = false

    var onToast: ((IslandToast) -> Void)?
    var onCredits: ((Int) -> Void)?
    var onTaskFinished: ((ManusTask) -> Void)?

    private let settings: SettingsStore
    private let defaults = MeowDefaults.shared
    private var loop: Task<Void, Never>?
    private var seenCredits: [String: Int]
    private var lastStatus: [String: String] = [:]
    private var firstPollDone = false
    private var completionCandidates: Set<String> = []
    private var verifiedCompletions: Set<String> = []
    private var lastCompletionProbe: [String: Date] = [:]
    private var internalIDs: Set<String>
    private var lastBalanceCheck = Date.distantPast
    private var cancellables = Set<AnyCancellable>()

    init(settings: SettingsStore) {
        self.settings = settings
        seenCredits = defaults.dictionary(forKey: "manus.seenCredits") as? [String: Int] ?? [:]
        internalIDs = Set(defaults.stringArray(forKey: "manus.internalIDs") ?? [])
        if UIReview.isEnabled {
            if UIReview.variant == "choose-thread" { defaultMainAvailable = false; conversation.defaultReadable = false }
            tasks = [
                ["id": "preview-research", "title": "整理本周的灵感与参考", "status": "running", "credit_usage": 82],
                ["id": "preview-design", "title": "设计公主的新造型", "status": "stopped", "credit_usage": 54],
                ["id": "preview-notes", "title": "把会议笔记整理成摘要", "status": "stopped", "credit_usage": 14],
            ].compactMap(ManusTask.init)
            if UIReview.variant == "wing-idle" || UIReview.variant == "music-only" { tasks = tasks.filter { $0.status != "running" } }
            if UIReview.variant == "manus-wait" {
                pending = [ManusPending(id: "preview-wait", taskID: "preview-research", taskTitle: "整理本周的灵感与参考", kind: .confirm, eventID: nil, eventType: "confirm", text: "要把整理结果发到你的邮箱吗？", options: [], acceptsBoolean: true, url: nil)]
            }
            return
        }
        settings.$manusConnected
            .dropFirst()
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] connected in
                MainActor.assumeIsolated { connected ? self?.start() : self?.stop() }
            }
            .store(in: &cancellables)
        Task { [weak self] in self?.reloadCredentials() }
    }

    var api: ManusAPI? { cachedAPI }

    func reloadCredentials() {
        guard !UIReview.isEnabled, !loadingCredentials else { return }
        loadingCredentials = true
        credentialsAttempted = true
        let generation = credentialGeneration
        credentialTask = Task { [weak self] in
            // Security.framework may wait for a system dialog. Never occupy MainActor.
            let key = await Task.detached(priority: .utility) { Keychain.read("manus") }.value
            guard let self, !Task.isCancelled, self.credentialGeneration == generation else { return }
            self.loadingCredentials = false
            self.credentialTask = nil
            self.cachedAPI = key.map(ManusAPI.init(key:))
            self.settings.markManusConnection(self.cachedAPI != nil)
            if let api = self.cachedAPI {
                self.start()
                Task { [weak self] in await self?.checkMainCapability(api) }
            }
        }
    }
    private func checkMainCapability(_ api: ManusAPI) async {
        let available: Bool
        do {
            let value = try await api.get("task.detail", ["task_id": "agent-default-main_task"])
            // Detail alone is not enough: some accounts pass detail but fail listMessages with "agent not found".
            let page = try await api.get("task.listMessages", ["task_id": "agent-default-main_task", "order": "desc", "limit": "1", "verbose": "false"])
            available = value["task"] is [String: Any] && page["ok"] as? Bool != false
        } catch { available = false }
        guard cachedAPI?.key == api.key else { return }
        defaultMainAvailable = available
        conversation.defaultReadable = available
    }

    /// Runs the capability probe once if it has not finished yet.
    func ensureMainCapability() async {
        guard defaultMainAvailable == nil, let api = cachedAPI else { return }
        await checkMainCapability(api)
    }

    func markDefaultUnavailable() {
        defaultMainAvailable = false
        conversation.defaultReadable = false
    }

    func refreshConversationTargets() async {
        if let api = cachedAPI { await checkMainCapability(api) }
        await conversation.refreshDirectory()
        await conversation.refreshMessages()
    }

    var connected: Bool { settings.manusConnected }
    var running: [ManusTask] { tasks.filter { $0.status == "running" || $0.backgroundJobs == true } }

    func markDelivered(_ id: String) {
        completionCandidates.remove(id)
        verifiedCompletions.insert(id)
        if let index = tasks.firstIndex(where: { $0.id == id }) { tasks[index].completionVerified = true }
    }
    var visibleTasks: [ManusTask] { tasks }

    // MARK: Polling

    func start() {
        guard cachedAPI != nil else { if !credentialsAttempted { reloadCredentials() }; return }
        guard loop == nil else { return }
        loop?.cancel()
        firstPollDone = false
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.poll()
                let busy = !self.running.isEmpty || !self.pending.isEmpty
                try? await Task.sleep(nanoseconds: UInt64((busy ? 12 : 45) * 1_000_000_000))
            }
        }
    }

    func stop() {
        conversation.resetConnection()
        utilitySession.resetConnection()
        credentialsAttempted = true
        credentialGeneration = UUID()
        credentialTask?.cancel()
        credentialTask = nil
        loadingCredentials = false
        cachedAPI = nil
        defaultMainAvailable = nil
        loop?.cancel()
        loop = nil
        tasks = []
        pending = []
        balance = nil
    }

    func refreshNow() {
        Task { await poll() }
    }

    private func poll() async {
        guard let api else { return }
        do {
            let json = try await api.get("task.list", ["limit": "50", "order": "desc", "scope": "all"])
            let list = (json["data"] as? [[String: Any]] ?? []).compactMap(ManusTask.init)
            lastError = nil
            lastSync = Date()
            await absorb(list, api: api)
            if Date().timeIntervalSince(lastBalanceCheck) > 300 {
                lastBalanceCheck = Date()
                if let credits = try? await api.get("usage.availableCredits"),
                   let data = credits["data"] as? [String: Any],
                   let total = (data["total_credits"] as? NSNumber)?.intValue {
                    balance = total
                }
            }
        } catch {
            lastError = error.localizedDescription
        }
    }

    private func absorb(_ list: [ManusTask], api: ManusAPI) async {
        var gained = 0
        for task in list {
            if firstPollDone, let seen = seenCredits[task.id], task.credits > seen {
                gained += task.credits - seen
            }
            seenCredits[task.id] = task.credits
        }
        if seenCredits.count > 300 {
            let keep = Set(list.map(\.id))
            seenCredits = seenCredits.filter { keep.contains($0.key) }
        }
        defaults.set(seenCredits, forKey: "manus.seenCredits")
        if gained > 0 { onCredits?(gained) }

        let visible = list.filter { !internalIDs.contains($0.id) }
        var newPending: [ManusPending] = []
        for task in visible {
            let previous = lastStatus[task.id]
            if task.status == "waiting" {
                if let existing = pending.first(where: { $0.taskID == task.id }) {
                    newPending.append(existing)
                } else if let card = await loadPending(task, api: api) {
                    newPending.append(card)
                    if firstPollDone || previous == nil {
                        onToast?(IslandToast(symbol: "sparkles", text: "Manus 在等你：\(card.text)", state: .agent, duration: 6, priority: 3, url: task.url, kind: "manus-wait", icon: ManusAppIcon.image))
                    }
                }
            }
            if firstPollDone, ["running", "waiting"].contains(previous ?? ""), task.status == "stopped", settings.manusWatcher {
                completionCandidates.insert(task.id)
            }
            if completionCandidates.contains(task.id), !verifiedCompletions.contains(task.id), task.status == "stopped",
               Date().timeIntervalSince(lastCompletionProbe[task.id] ?? .distantPast) > 45 {
                lastCompletionProbe[task.id] = Date()
                onTaskFinished?(task)
            }
            if firstPollDone, previous != nil, previous != "error", task.status == "error" {
                onToast?(IslandToast(symbol: "exclamationmark.triangle.fill", text: "「\(task.title)」出错了，去看看吧", state: .agent, duration: 6, priority: 2, url: task.url, icon: ManusAppIcon.image))
            }
            lastStatus[task.id] = task.status
        }
        pending = newPending
        tasks = visible.map { item in
            var value = item
            value.completionVerified = verifiedCompletions.contains(item.id)
            return value
        }
        firstPollDone = true
    }

    private func loadPending(_ task: ManusTask, api: ManusAPI) async -> ManusPending? {
        guard let json = try? await api.get("task.listMessages", ["task_id": task.id, "order": "desc", "limit": "20"]) else { return nil }
        let messages = ManusAPI.messages(json)
        let waiting = messages.first { ($0["status_update"] as? [String: Any])?["agent_status"] as? String == "waiting" }
        let detail = (waiting?["status_update"] as? [String: Any])?["status_detail"] as? [String: Any] ?? [:]
        let type = detail["waiting_for_event_type"] as? String ?? ""
        let ask = messages.first { $0["assistant_message"] != nil }?["assistant_message"] as? [String: Any]
        let question = ask?["content"] as? String ?? ""
        let options = (ask?["question_expectation"] as? [String: Any])?["options"] as? [String] ?? []

        if type == "messageAskUser" || type == "cascadeAskUser" || (type.isEmpty && !question.isEmpty) {
            return ManusPending(id: task.id + type, taskID: task.id, taskTitle: task.title, kind: .question, eventID: nil, eventType: type,
                                text: Self.clip(question.isEmpty ? "Manus 有个问题想问你" : question, 120), options: Array(options.prefix(4)), acceptsBoolean: false, url: task.url)
        }
        let schema = detail["confirm_input_schema"] as? [String: Any]
        let properties = schema?["properties"] as? [String: Any] ?? [:]
        let description = detail["waiting_description"] as? String ?? "需要你确认一个操作"
        let boolean = properties["accept"] != nil
        return ManusPending(id: task.id + type, taskID: task.id, taskTitle: task.title, kind: boolean ? .confirm : .other,
                            eventID: detail["waiting_for_event_id"] as? String, eventType: type, text: Self.clip(description, 120),
                            options: [], acceptsBoolean: boolean, url: task.url)
    }

    // MARK: Actions

    func confirm(_ card: ManusPending, accept: Bool) {
        guard let api, let eventID = card.eventID else { return }
        Task {
            do {
                let result = try await api.post("task.confirmAction", ["task_id": card.taskID, "event_id": eventID, "input": ["accept": accept]])
                guard result["confirmed"] as? Bool == true else { throw ManusError(message: "Manus 尚未接收这个确认，请打开原任务核对") }
                pending.removeAll { $0.id == card.id }
                onToast?(IslandToast(symbol: accept ? "checkmark.circle.fill" : "xmark.circle.fill", text: accept ? "已允许，Manus 继续干活啦" : "已拒绝这个操作", state: .agent, duration: 3))
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                await poll()
            } catch {
                onToast?(IslandToast(symbol: "exclamationmark.triangle.fill", text: "确认失败：\(error.localizedDescription)", state: .agent, duration: 5))
            }
        }
    }

    func answer(_ card: ManusPending, text: String) {
        guard let api, !text.isEmpty else { return }
        Task {
            do {
                _ = try await api.post("task.sendMessage", ["task_id": card.taskID, "message": ["content": text]])
                pending.removeAll { $0.id == card.id }
                onToast?(IslandToast(symbol: "paperplane.fill", text: "已回复 Manus：\(text)", state: .agent, duration: 3))
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                await poll()
            } catch {
                onToast?(IslandToast(symbol: "exclamationmark.triangle.fill", text: "回复失败：\(error.localizedDescription)", state: .agent, duration: 5))
            }
        }
    }

    /// Hands a request from the island to a normal, visible Manus task.
    func quickAsk(_ text: String) {
        let prompt = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let api, !prompt.isEmpty, !askBusy else { return }
        askBusy = true
        Task {
            defer { askBusy = false }
            do {
                let json = try await api.post("task.create", ["message": ["content": prompt], "locale": "zh-CN"])
                let title = json["task_title"] as? String ?? prompt
                onToast?(IslandToast(symbol: "paperplane.fill", text: "交给 Manus 啦：\(title)", state: .agent, duration: 4, url: (json["task_url"] as? String).flatMap(URL.init(string:))))
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                await poll()
            } catch {
                onToast?(IslandToast(symbol: "exclamationmark.triangle.fill", text: "发送失败：\(error.localizedDescription)", state: .agent, duration: 5))
            }
        }
    }

    // MARK: Background jobs used by AI features

    /// Internal text features share one private companion; ordinary chat never calls this.
    func run(_ prompt: String, title: String, schema: [String: Any], attachments: [[String: Any]] = [], profile: String = "lite", timeout: TimeInterval = 240) async throws -> [String: Any] {
        guard let api else { throw ManusError(message: loadingCredentials ? "正在等待系统钥匙串授权，设置仍可使用" : "还没有连接 Manus") }
        defer {
            if let id = utilitySession.taskID {
                rememberInternal(id)
                Task { await settleCredits(id, api: api) }
            }
        }
        return try await utilitySession.run(api: api, prompt: prompt, title: title, schema: schema, attachments: attachments, profile: profile, timeout: timeout)
    }

    func resetUtilityReference() { utilitySession.resetLocalReference() }

    /// Starts a visible task with attachments and waits for an image attachment in the reply.
    func runForImage(_ prompt: String, title: String, attachments: [[String: Any]], timeout: TimeInterval = 1500) async throws -> (URL, URL?) {
        guard let api else { throw ManusError(message: "还没有连接 Manus") }
        let created = try await api.post("task.create", [
            "message": ["content": [["type": "text", "text": prompt]] + attachments],
            "title": "喵岛 · \(title)",
            "locale": "zh-CN",
        ])
        guard let taskID = created["task_id"] as? String else { throw ManusError(message: "Manus 没有返回任务编号") }
        let taskURL = (created["task_url"] as? String).flatMap(URL.init(string:))
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            try await Task.sleep(nanoseconds: 10_000_000_000)
            let detail = try await api.get("task.detail", ["task_id": taskID])
            let status = (detail["task"] as? [String: Any])?["status"] as? String ?? "running"
            if status == "error" { throw ManusError(message: "Manus 任务出错了") }
            guard status == "stopped" || status == "waiting" else { continue }
            let json = try await api.get("task.listMessages", ["task_id": taskID, "order": "desc", "limit": "30"])
            for message in ManusAPI.messages(json) {
                let attachments = (message["assistant_message"] as? [String: Any])?["attachments"] as? [[String: Any]] ?? []
                if let image = attachments.first(where: { ($0["type"] as? String) == "image" || (($0["content_type"] as? String) ?? "").hasPrefix("image/") }),
                   let link = image["url"] as? String, let url = URL(string: link) {
                    return (url, taskURL)
                }
            }
            if status == "stopped" { throw ManusError(message: "Manus 完成了，但没有返回图片") }
            throw ManusError(message: "Manus 需要你回答问题，请打开任务查看")
        }
        throw ManusError(message: "生成时间太长，请稍后在 Manus 里查看")
    }

    private func settleCredits(_ taskID: String, api: ManusAPI) async {
        guard let detail = try? await api.get("task.detail", ["task_id": taskID]),
              let task = detail["task"] as? [String: Any],
              let credits = (task["credit_usage"] as? NSNumber)?.intValue else { return }
        let seen = seenCredits[taskID] ?? credits
        if credits > seen {
            seenCredits[taskID] = credits
            defaults.set(seenCredits, forKey: "manus.seenCredits")
            onCredits?(credits - seen)
        }
    }

    private func rememberInternal(_ id: String) {
        internalIDs.insert(id)
        if internalIDs.count > 400 { internalIDs = Set(internalIDs.suffix(200)) }
        defaults.set(Array(internalIDs), forKey: "manus.internalIDs")
    }

    /// Validates a key before it is saved.
    static func verify(_ key: String) async throws -> String {
        let api = ManusAPI(key: key)
        let me = try await api.get("user.me")
        let data = me["data"] as? [String: Any] ?? me
        return (data["name"] as? String) ?? (data["nickname"] as? String) ?? (data["email"] as? String) ?? "已连接"
    }

    static func clip(_ text: String, _ limit: Int) -> String {
        let flat = text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        return flat.count > limit ? String(flat.prefix(limit)) + "…" : flat
    }
}
