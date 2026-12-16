import Foundation
import Combine
import CryptoKit

struct ManusAgentOption: Identifiable, Equatable {
    let id: String
    let name: String
    let taskID: String
}

struct ManusConversationEntry: Identifiable, Equatable {
    let id: String
    let role: String
    let text: String
    let date: Date
}

/// Optional deterministic test seam. The live implementation delegates to the app's ManusAPI.
/// Keep this in the same Swift module as ManusAPI/ManusTask (Swift 5, macOS 14+).
@MainActor
struct ManusConversationTransport {
    var get: (ManusAPI, String, [String: String]) async throws -> [String: Any]
    var post: (ManusAPI, String, [String: Any]) async throws -> [String: Any]
    var now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    var sleep: (TimeInterval) async throws -> Void = { seconds in
        try await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
    }

    static var live: Self {
        Self(get: { try await $0.get($1, $2) }, post: { try await $0.post($1, $2) })
    }
}

@MainActor
final class ManusConversationStore: ObservableObject {
    @Published private(set) var agents: [ManusAgentOption] = []
    @Published private(set) var messages: [ManusConversationEntry] = []
    @Published private(set) var targetID = "agent-default-main_task"
    @Published private(set) var targetTitle = "我的 Manus（个人主会话）"
    @Published private(set) var isSending = false
    @Published private(set) var isRefreshing = false
    @Published private(set) var lastError: String?
    @Published private(set) var status: String?

    // Receipt of text and verified completion deliberately have different meanings.
    @Published private(set) var lastSendAcknowledged = false
    @Published private(set) var replyConfirmed = false
    @Published private(set) var completionVerified = false
    @Published private(set) var remoteStatus: String?
    @Published private(set) var hasRunningBackgroundJobs: Bool?

    var taskURL: URL? {
        if let resolvedURL { return resolvedURL }
        let id = resolvedTaskID ?? targetID
        guard id != Self.defaultTaskID, !id.isEmpty, !preview else { return nil }
        return URL(string: "https://manus.im/app/")?.appendingPathComponent(id)
    }

    /// Suitable for a SwiftUI `.task(id:)`; contains only a one-way credential digest and target ID.
    var targetKey: String { "\(preview ? "preview" : fingerprint ?? "disconnected"):\(targetID)" }

    private static let defaultTaskID = "agent-default-main_task"
    private static let defaultTitle = "我的 Manus（个人主会话）"
    // Process-wide, not just view/store-wide. Held until a cancelled POST has actually unwound.
    private static var sendOwner: UUID?
    private let apiProvider: () -> ManusAPI?
    private let defaults: UserDefaults?
    private let preview: Bool
    private let transport: ManusConversationTransport
    private var fingerprint: String?
    private var generation = UUID()
    private var directoryRequest: UUID?
    private var messageRequest: UUID?
    private var refreshes = Set<UUID>()
    private var sendTask: Task<String, Error>?
    private var sendToken: UUID?
    private var locallyStoppedToken: UUID?
    private var postAttempted = false
    private var resolvedTaskID: String?
    private var resolvedURL: URL?

    private struct Context {
        let api: ManusAPI
        let fingerprint: String
        let generation: UUID
        let targetID: String
    }

    private struct Event {
        let id: String
        let type: String
        let text: String
        let date: Date
        let agentStatus: String?
    }

    private struct Window {
        let events: [Event] // chronological server order, never lexicographic event-ID order
        let complete: Bool
    }

    private enum WaitFailure: Error { case deadline, boundaryUnavailable }

    init(apiProvider: @escaping () -> ManusAPI?, defaults: UserDefaults? = nil, preview: Bool = false) {
        self.apiProvider = apiProvider
        self.defaults = preview ? nil : (defaults ?? .standard)
        self.preview = preview
        self.transport = .live
        initialize()
    }

    /// Tests supply all I/O and a monotonic clock; no URLSession or account is needed.
    init(apiProvider: @escaping () -> ManusAPI?, defaults: UserDefaults? = nil,
         preview: Bool = false, transport: ManusConversationTransport) {
        self.apiProvider = apiProvider
        self.defaults = preview ? nil : (defaults ?? .standard)
        self.preview = preview
        self.transport = transport
        initialize()
    }

    private func initialize() {
        if preview {
            agents = [ManusAgentOption(id: "preview-agent", name: "示例 Agent（预览）", taskID: "preview-thread")]
            messages = Self.previewEntries
            status = "预览样例 · 不连接真实账户"
        } else {
            synchronizeCredential(apiProvider())
        }
    }

    func chooseDefault() { choose(id: Self.defaultTaskID, title: Self.defaultTitle) }

    static let islandTitle = "喵岛会话"
    /// Set by ManusStore after probing. Until it is true we never poll the default main session,
    /// so an unreadable account does not keep surfacing "agent not found".
    var defaultReadable: Bool?

    /// Used only when the default personal main session cannot be read. Creates ONE
    /// dedicated task with the user's first message, switches to it (persisted per
    /// account), and waits for its first reply. Every later message continues it.
    func startIslandThread(_ text: String, timeout: TimeInterval = 180) async throws -> String {
        let prompt = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else { throw ManusError(message: "请输入要发送的文字") }
        if preview { return try await send(prompt, timeout: timeout) }
        let base = try connection()
        guard Self.sendOwner == nil, !isSending else {
            throw ManusError(message: "本机已有一条发送或等待正在进行；未重复发送")
        }
        let token = UUID()
        Self.sendOwner = token
        isSending = true
        defer {
            if Self.sendOwner == token { Self.sendOwner = nil }
            isSending = false
        }
        lastError = nil
        status = "正在建立喵岛会话（只建这一次）…"
        let deadline = transport.now() + min(timeout, 600)
        let created = try await request(base, deadline: deadline) {
            try await self.transport.post(base.api, "task.create", [
                "message": ["content": prompt], "title": "喵岛 · 公主陪聊", "locale": "zh-CN",
            ])
        }
        guard let taskID = created["task_id"] as? String, !taskID.isEmpty else {
            status = "未建立会话"
            throw ManusError(message: "Manus 没有返回会话编号，请稍后再试")
        }
        choose(id: taskID, title: Self.islandTitle)
        resolvedURL = Self.safeTaskURL(created["task_url"] as? String)
        rememberTaskID(taskID)
        let context = try connection()
        lastSendAcknowledged = true
        status = "已建立喵岛会话 · 等待回复"
        while transport.now() < deadline {
            try await transport.sleep(2)
            try validate(context)
            guard let window = try? await latestWindow(context, deadline: deadline) else { continue }
            messages = Self.entries(window.events)
            if let first = window.events.firstIndex(where: { $0.type == "user_message" }),
               let reply = window.events.dropFirst(first + 1).first(where: {
                   $0.type == "assistant_message" && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
                replyConfirmed = true
                status = "喵岛会话 · 已收到回复"
                return reply.text
            }
        }
        status = "已发送 · 回复待核实"
        throw ManusError(message: "会话已建立，但还没等到回复；可稍后在 Manus 页同步查看。")
    }

    func chooseAgent(_ agent: ManusAgentOption) {
        guard !agent.id.isEmpty, !agent.taskID.isEmpty else { return }
        choose(id: agent.taskID, title: agent.name.isEmpty ? "未命名 Agent" : agent.name)
    }

    func chooseTask(_ task: ManusTask) {
        choose(id: task.id, title: task.title)
        if !preview { resolvedURL = Self.safeTaskURL(task.url?.absoluteString) }
    }

    private func choose(id: String, title: String) {
        guard !id.isEmpty else { return }
        if !preview { synchronizeCredential(apiProvider()) }
        guard id != targetID || title != targetTitle else { return }
        invalidateView()
        targetID = id
        targetTitle = title
        if preview {
            messages = Self.previewEntries
            status = "预览样例 · 不连接真实账户"
        } else {
            persistTarget()
        }
    }

    func refreshDirectory() async {
        guard !preview else { return }
        guard let context = try? connection() else { return }
        let token = beginRefresh()
        directoryRequest = token
        defer { endRefresh(token) }
        do {
            let json = try await request(context, deadline: transport.now() + 30) {
                try await self.transport.get(context.api, "agent.list", [:])
            }
            try validate(context)
            guard directoryRequest == token else { return }
            guard let data = json["data"] as? [[String: Any]] else {
                throw ManusError(message: "Agent 列表格式无效，未更改当前会话")
            }
            var seen = Set<String>()
            agents = data.compactMap { item in
                guard let id = item["id"] as? String, !id.isEmpty,
                      let taskID = item["task_id"] as? String, !taskID.isEmpty,
                      seen.insert(id).inserted else { return nil }
                let nickname = item["nickname"] as? String ?? ""
                return ManusAgentOption(id: id, name: nickname.isEmpty ? "未命名 Agent" : nickname, taskID: taskID)
            }
            lastError = nil
        } catch {
            guard isCurrent(context), directoryRequest == token, !Self.isCancellation(error) else { return }
            lastError = safeError(error, api: context.api)
        }
    }

    func refreshMessages() async {
        guard !preview, !isSending else { return }
        if targetID == Self.defaultTaskID && defaultReadable != true { return }
        guard let context = try? connection() else { return }
        let token = beginRefresh()
        messageRequest = token
        defer { endRefresh(token) }
        do {
            let deadline = transport.now() + 35
            let window = try await latestWindow(context, deadline: deadline)
            try validate(context)
            guard messageRequest == token else { return }
            // A send owns the active timeline; a slower history refresh must not replace it.
            if !isSending { messages = Self.entries(window.events) }
            let detail = try await readDetail(context, deadline: deadline)
            try validate(context)
            guard messageRequest == token else { return }
            if !isSending {
                applyDetail(detail, latestStatus: window.events.last(where: { $0.type == "status_update" })?.agentStatus,
                            roundStopped: false, receivedReply: false)
                lastError = nil
            }
        } catch {
            guard isCurrent(context), messageRequest == token, !Self.isCancellation(error), !isSending else { return }
            lastError = safeError(error, api: context.api)
            status = "对话或运行状态待核实"
        }
    }

    func send(_ text: String, timeout: TimeInterval = 180) async throws -> String {
        let prompt = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else { throw ManusError(message: "请输入要发送的文字") }
        guard timeout.isFinite, timeout > 0 else { throw ManusError(message: "等待时限必须为正数") }
        if preview {
            let reply = "【预览样例】这是一条本地演示回复，未发送到 Manus。"
            messages.append(.init(id: UUID().uuidString, role: "user", text: prompt, date: Date()))
            messages.append(.init(id: UUID().uuidString, role: "assistant", text: reply, date: Date()))
            status = "预览样例 · 未发送到 Manus"
            return reply
        }
        let context = try connection()
        guard Self.sendOwner == nil, !isSending else {
            throw ManusError(message: "本机已有一条发送或等待正在进行；未重复发送")
        }
        let token = UUID()
        Self.sendOwner = token
        sendToken = token
        isSending = true
        // Invalidate an older read even if it returns after this entire send has finished.
        messageRequest = nil
        lastSendAcknowledged = false
        replyConfirmed = false
        completionVerified = false
        postAttempted = false
        lastError = nil
        status = "正在核对原会话与事件基线…"
        let deadline = transport.now() + min(timeout, 600)
        let task = Task { try await self.performSend(prompt, context: context, deadline: deadline) }
        sendTask = task
        defer {
            if Self.sendOwner == token { Self.sendOwner = nil }
            if sendToken == token {
                sendTask = nil
                sendToken = nil
                locallyStoppedToken = nil
                isSending = false
            }
        }
        do {
            return try await withTaskCancellationHandler(operation: { try await task.value }, onCancel: { task.cancel() })
        } catch {
            if isCurrent(context), locallyStoppedToken != token {
                if Self.isCancellation(error) {
                    status = postAttempted ? "已取消本地等待；发送结果及远程运行状态待核实" : "已取消；未发送"
                } else if lastSendAcknowledged {
                    status = "已发送 · 答复待核实（远程可能仍在运行）"
                    lastError = "消息已发送，但尚未确认本轮答复。请在原会话核对，勿自动重发。"
                } else if postAttempted {
                    status = "发送结果待核实 · 未自动重试"
                    lastError = "发送请求未获确认，消息可能已送达。请先在 Manus 核对，避免重复发送。"
                } else {
                    status = "未发送"
                    lastError = error is WaitFailure ? "核对会话超时；未发送" : safeError(error, api: context.api)
                }
            }
            if lastSendAcknowledged, !Self.isCancellation(error), isCurrent(context) {
                throw ManusError(message: "消息已发送，但在时限内未确认本轮答复；远程可能仍在运行，请打开原会话核对。")
            }
            if postAttempted, !Self.isCancellation(error), isCurrent(context) {
                throw ManusError(message: "发送结果待核实，消息可能已送达；未自动重试，请先检查原会话。")
            }
            throw error
        }
    }

    private func performSend(_ prompt: String, context: Context, deadline: TimeInterval) async throws -> String {
        // Refuse known active old runs rather than mistaking their late output for this turn.
        let detail = try await readDetail(context, deadline: deadline)
        try validate(context)
        if detail["status"] as? String == "running" || detail["has_running_background_jobs"] as? Bool == true {
            applyDetail(detail, latestStatus: nil, roundStopped: false, receivedReply: false)
            throw ManusError(message: "原会话或后台工作仍在运行；本条未发送，请稍后明确重试")
        }
        // This GET is intentionally immediately before the one and only POST.
        let baseline = try await latestWindow(context, deadline: deadline)
        try validate(context)
        guard baseline.complete || !baseline.events.isEmpty else { throw WaitFailure.boundaryUnavailable }
        if baseline.events.last(where: { $0.type == "status_update" })?.agentStatus == "running" {
            throw ManusError(message: "可见事件显示先前轮次仍在运行；本条未发送，请先核对原会话")
        }
        let boundary = baseline.events.last?.id
        let baselineIDs = Set(baseline.events.map(\.id))
        messages = Self.entries(baseline.events)
        try checkDeadline(deadline)
        status = "正在发送到原会话（不会新建任务）…"
        let receipt = try await request(context, deadline: deadline) {
            self.postAttempted = true
            return try await self.transport.post(context.api, "task.sendMessage", ["task_id": context.targetID, "message": ["content": prompt]])
        }
        try validate(context)
        guard receipt["ok"] as? Bool == true else { throw ManusError(message: "未收到发送确认") }
        try validateResponseTaskID(receipt["task_id"] as? String, context: context)
        lastSendAcknowledged = true
        rememberTaskID(receipt["task_id"] as? String)
        status = "已发送 · 等待本轮可见答复"
        var failures = 0
        while transport.now() < deadline {
            try validate(context)
            do {
                let window = try await followingWindow(context, boundary: boundary, deadline: deadline)
                try validate(context)
                // No attribution on a truncated window or one lacking the explicit inclusive boundary.
                guard window.complete else { throw WaitFailure.boundaryUnavailable }
                let fresh = window.events.filter { !baselineIDs.contains($0.id) }
                var merged = baseline.events
                var seen = baselineIDs
                for event in fresh where seen.insert(event.id).inserted { merged.append(event) }
                messages = Self.entries(merged)
                let anchors = fresh.indices.filter { fresh[$0].type == "user_message" && Self.canonical(fresh[$0].text) == Self.canonical(prompt) }
                if anchors.count == 1, let anchor = anchors.first {
                    let after = Array(fresh.dropFirst(anchor + 1))
                    // An intervening user or duplicate same-text anchor is ambiguous (other device/client).
                    let nextUser = after.firstIndex(where: { $0.type == "user_message" }) ?? after.endIndex
                    let candidates = after[..<nextUser]
                    if nextUser == after.endIndex,
                       let reply = candidates.first(where: { $0.type == "assistant_message" && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
                        replyConfirmed = true
                        status = "已收到本轮回复 · 运行状态待核实"
                        let latestStatus = candidates.last(where: { $0.type == "status_update" })?.agentStatus
                        // A stopped event must follow the reply, not belong to a previous run.
                        let replyIndex = after.firstIndex(where: { $0.id == reply.id })!
                        let roundStopped = after.dropFirst(replyIndex + 1).last(where: { $0.type == "status_update" })?.agentStatus == "stopped"
                        do {
                            let current = try await readDetail(context, deadline: deadline)
                            try validate(context)
                            applyDetail(current, latestStatus: latestStatus, roundStopped: roundStopped, receivedReply: true)
                        } catch {
                            try validate(context)
                            // The correlated text is still valid, but never claim the task is complete.
                            completionVerified = false
                            status = "已收到本轮回复 · 运行状态待核实"
                        }
                        return reply.text
                    }
                    status = nextUser == after.endIndex ? "已发送 · 已确认用户事件，等待本轮答复" : "已发送 · 会话出现其他输入，答复归属待核实"
                } else {
                    status = anchors.isEmpty ? "已发送 · 等待确认本轮用户事件" : "已发送 · 同文用户事件不唯一，答复归属待核实"
                }
                failures = 0
            } catch {
                try validate(context)
                if transport.now() >= deadline { break }
                failures = min(failures + 1, 4)
                status = "已发送 · 读取事件失败，正在退避等待（答复待核实）"
            }
            let delay = failures == 0 ? 1.5 : min(12, pow(2, Double(failures)))
            try await transport.sleep(min(delay, max(0, deadline - transport.now())))
        }
        throw WaitFailure.deadline
    }

    /// Cancels only our local async wait. Never calls task.stop or any remote mutation.
    func stopLocalWait() {
        guard let sendToken else { return }
        locallyStoppedToken = sendToken
        sendTask?.cancel()
        status = postAttempted ? "已停止本地等待；远程可能仍在运行，请在 Manus 核对" : "已停止本地等待；未发送"
    }

    /// Call immediately when credentials/disconnection changes. Does not read Keychain itself.
    func resetConnection() {
        if let fingerprint {
            defaults?.removeObject(forKey: preferenceKey(fingerprint, "targetID"))
            defaults?.removeObject(forKey: preferenceKey(fingerprint, "targetTitle"))
        }
        invalidateView()
        fingerprint = nil
        agents = []
        targetID = Self.defaultTaskID
        targetTitle = Self.defaultTitle
        status = preview ? "预览样例 · 不连接真实账户" : "连接已重置；本地缓存已清理"
        if preview { messages = Self.previewEntries }
    }

    private func latestWindow(_ context: Context, deadline: TimeInterval) async throws -> Window {
        let json = try await request(context, deadline: deadline) {
            try await self.transport.get(context.api, "task.listMessages", ["task_id": context.targetID, "order": "desc", "limit": "200", "verbose": "false"])
        }
        try validateResponseTaskID(json["task_id"] as? String, context: context)
        let events = try Self.parsePage(json)
        return Window(events: Array(events.reversed()), complete: json["has_more"] as? Bool != true)
    }

    private func followingWindow(_ context: Context, boundary: String?, deadline: TimeInterval) async throws -> Window {
        var all: [Event] = []
        var positions: [String: Int] = [:]
        var cursor: String?
        var usedCursors = Set<String>()
        // Bounded public-event traversal. A cap hit means no success, never a guessed reply.
        for _ in 0..<20 {
            try validate(context)
            var query = ["task_id": context.targetID, "order": "asc", "limit": "200", "verbose": "false"]
            if let cursor { query["cursor"] = cursor }
            else if let boundary { query["start_event_id"] = boundary }
            let json = try await request(context, deadline: deadline) {
                try await self.transport.get(context.api, "task.listMessages", query)
            }
            try validateResponseTaskID(json["task_id"] as? String, context: context)
            for event in try Self.parsePage(json) {
                if let index = positions[event.id] { all[index] = event }
                else { positions[event.id] = all.count; all.append(event) }
            }
            if json["has_more"] as? Bool != true {
                if let boundary, all.first?.id != boundary { throw WaitFailure.boundaryUnavailable }
                return Window(events: all, complete: true)
            }
            guard let next = json["next_cursor"] as? String, !next.isEmpty, usedCursors.insert(next).inserted else {
                throw WaitFailure.boundaryUnavailable
            }
            cursor = next
        }
        return Window(events: all, complete: false)
    }

    private func readDetail(_ context: Context, deadline: TimeInterval) async throws -> [String: Any] {
        let json = try await request(context, deadline: deadline) {
            try await self.transport.get(context.api, "task.detail", ["task_id": context.targetID])
        }
        guard let task = json["task"] as? [String: Any] else { throw ManusError(message: "缺少任务状态，无法核实原会话") }
        try validateResponseTaskID(task["id"] as? String, context: context)
        return task
    }

    private func validateResponseTaskID(_ id: String?, context: Context) throws {
        if context.targetID != Self.defaultTaskID, let id, id != context.targetID {
            throw ManusError(message: "返回的会话与所选目标不一致；请在 Manus 核对")
        }
    }

    private func applyDetail(_ detail: [String: Any], latestStatus: String?, roundStopped: Bool, receivedReply: Bool) {
        rememberTaskID(detail["id"] as? String)
        if let url = Self.safeTaskURL(detail["task_url"] as? String) { resolvedURL = url }
        remoteStatus = detail["status"] as? String
        hasRunningBackgroundJobs = detail["has_running_background_jobs"] as? Bool
        completionVerified = receivedReply && roundStopped && latestStatus == "stopped" && remoteStatus == "stopped" && hasRunningBackgroundJobs == false
        let prefix = receivedReply ? "已收到本轮回复 · " : ""
        if hasRunningBackgroundJobs == true { status = prefix + "后台仍在运行" }
        else if remoteStatus == "running" || latestStatus == "running" { status = prefix + "正在运行" }
        else if remoteStatus == "waiting" || latestStatus == "waiting" { status = prefix + "等待用户处理（请查看原会话）" }
        else if completionVerified { status = prefix + "本轮已完成（已核对后台状态）" }
        else if remoteStatus == "error" { status = prefix + "远程报告错误，请查看原会话" }
        else if remoteStatus == "stopped", hasRunningBackgroundJobs == false { status = prefix + "主 Agent 已停止；本轮完成情况待核实" }
        else { status = prefix + "运行与后台状态待核实" }
    }

    /// Adds cancellation/deadline propagation to the app's otherwise fixed-timeout API requests.
    private func request(_ context: Context, deadline: TimeInterval,
                         operation: @escaping @MainActor () async throws -> [String: Any]) async throws -> [String: Any] {
        try validate(context)
        try checkDeadline(deadline)
        let remaining = max(0, deadline - transport.now())
        let network = Task {
            // An unstructured Task can start after its parent was cancelled or the target changed.
            try self.validate(context)
            try self.checkDeadline(deadline)
            return try await operation()
        }
        let timer = Task {
            do {
                try await Task.sleep(nanoseconds: UInt64(remaining * 1_000_000_000))
                network.cancel()
            } catch { /* timer cancelled after normal network completion */ }
        }
        defer { timer.cancel() }
        do {
            let result = try await withTaskCancellationHandler(operation: { try await network.value }, onCancel: { network.cancel() })
            try validate(context)
            try checkDeadline(deadline)
            return result
        } catch {
            try validate(context)
            try checkDeadline(deadline)
            throw error
        }
    }

    private func connection() throws -> Context {
        let api = apiProvider()
        synchronizeCredential(api)
        guard let api, !api.key.isEmpty, let fingerprint else {
            lastError = "尚未连接 Manus"
            status = "未连接"
            throw ManusError(message: "尚未连接 Manus")
        }
        return Context(api: api, fingerprint: fingerprint, generation: generation, targetID: targetID)
    }

    private func synchronizeCredential(_ api: ManusAPI?) {
        let newFingerprint = api.flatMap { $0.key.isEmpty ? nil : Self.digest($0.key) }
        guard newFingerprint != fingerprint else { return }
        invalidateView()
        agents = []
        fingerprint = newFingerprint
        targetID = Self.defaultTaskID
        targetTitle = Self.defaultTitle
        if let newFingerprint,
           let id = defaults?.string(forKey: preferenceKey(newFingerprint, "targetID")), !id.isEmpty {
            targetID = id
            targetTitle = defaults?.string(forKey: preferenceKey(newFingerprint, "targetTitle")) ?? Self.defaultTitle
        }
    }

    private func validate(_ context: Context) throws {
        let api = apiProvider()
        synchronizeCredential(api)
        try Task.checkCancellation()
        guard isCurrent(context) else { throw CancellationError() }
    }

    private func isCurrent(_ context: Context) -> Bool {
        context.fingerprint == fingerprint && context.generation == generation && context.targetID == targetID
    }

    private func invalidateView() {
        sendTask?.cancel()
        generation = UUID()
        directoryRequest = nil
        messageRequest = nil
        refreshes.removeAll()
        isRefreshing = false
        messages = []
        lastError = nil
        status = nil
        lastSendAcknowledged = false
        replyConfirmed = false
        completionVerified = false
        remoteStatus = nil
        hasRunningBackgroundJobs = nil
        resolvedTaskID = nil
        resolvedURL = nil
    }

    private func beginRefresh() -> UUID {
        let token = UUID()
        refreshes.insert(token)
        isRefreshing = true
        return token
    }

    private func endRefresh(_ token: UUID) {
        refreshes.remove(token)
        isRefreshing = !refreshes.isEmpty
    }

    private func persistTarget() {
        guard !preview, let fingerprint else { return }
        defaults?.set(targetID, forKey: preferenceKey(fingerprint, "targetID"))
        defaults?.set(targetTitle, forKey: preferenceKey(fingerprint, "targetTitle"))
    }

    private func preferenceKey(_ fingerprint: String, _ suffix: String) -> String {
        "manus.conversation.v1.\(fingerprint).\(suffix)"
    }

    private func rememberTaskID(_ id: String?) {
        guard let id, !id.isEmpty, id != Self.defaultTaskID else { return }
        resolvedTaskID = id
    }

    private func checkDeadline(_ deadline: TimeInterval) throws {
        if transport.now() >= deadline { throw WaitFailure.deadline }
    }

    private func safeError(_ error: Error, api: ManusAPI) -> String {
        if error.localizedDescription.localizedCaseInsensitiveContains("agent not found") {
            return "读不到个人主会话，已改用喵岛会话。"
        }
        let message = error.localizedDescription
        return api.key.isEmpty ? message : message.replacingOccurrences(of: api.key, with: "[凭据已隐藏]")
    }

    private static func digest(_ key: String) -> String {
        SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private static func isCancellation(_ error: Error) -> Bool {
        error is CancellationError || (error as? URLError)?.code == .cancelled
    }

    private static func safeTaskURL(_ value: String?) -> URL? {
        guard let value, let url = URL(string: value), url.scheme == "https", url.user == nil, url.password == nil,
              let host = url.host?.lowercased(), ["manus.im", "www.manus.im", "manus.ai", "www.manus.ai"].contains(host) else { return nil }
        return url
    }

    private static func canonical(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping
    }

    private static func parsePage(_ json: [String: Any]) throws -> [Event] {
        guard let raw = json["messages"] as? [[String: Any]] else { throw ManusError(message: "消息列表格式无效") }
        var seen = Set<String>()
        var events: [Event] = []
        for item in raw {
            // Missing IDs are not safe boundaries or correlation anchors: fail closed before a POST.
            guard let id = item["id"] as? String, !id.isEmpty else { throw WaitFailure.boundaryUnavailable }
            guard seen.insert(id).inserted else { continue }
            let type = item["type"] as? String ?? ""
            let allowed = ["user_message", "assistant_message", "error_message", "status_update", "user_stop"]
            // Preserve opaque IDs for boundaries; never inspect unknown/tool/reasoning payloads.
            let payload = allowed.contains(type) ? item[type] as? [String: Any] ?? [:] : [:]
            let isVisible = payload["visibility"] == nil || payload["visibility"] as? String == "visible"
            let text = isVisible ? visibleText(payload["content"]) : ""
            let timestamp = (item["timestamp"] as? NSNumber)?.doubleValue
            let date = timestamp.map { Date(timeIntervalSince1970: $0 / 1000) } ?? .distantPast
            events.append(Event(id: id, type: type, text: text, date: date, agentStatus: type == "status_update" ? payload["agent_status"] as? String : nil))
        }
        return events
    }

    private static func visibleText(_ content: Any?) -> String {
        if let text = content as? String { return text }
        guard let parts = content as? [[String: Any]] else { return "" }
        return parts.compactMap { part -> String? in
            guard part["type"] as? String == "text",
                  part["visibility"] == nil || part["visibility"] as? String == "visible" else { return nil }
            return part["text"] as? String
        }.joined(separator: "\n")
    }

    private static func entries(_ events: [Event]) -> [ManusConversationEntry] {
        events.compactMap { event in
            let role: String
            switch event.type {
            case "user_message": role = "user"
            case "assistant_message": role = "assistant"
            case "error_message": role = "error"
            default: return nil
            }
            guard !event.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return ManusConversationEntry(id: event.id, role: role, text: event.text, date: event.date)
        }
    }

    private static var previewEntries: [ManusConversationEntry] {
        [ManusConversationEntry(id: "preview-user", role: "user", text: "【预览样例】继续我们的主会话。", date: Date(timeIntervalSince1970: 0)),
         ManusConversationEntry(id: "preview-assistant", role: "assistant", text: "【预览样例】这里展示已有会话，不会逐句新建任务。", date: Date(timeIntervalSince1970: 1))]
    }
}
