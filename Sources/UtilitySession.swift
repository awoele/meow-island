import Foundation
import CoreFoundation
import CryptoKit

/// Deliberately separate from chat / the personal Agent. Internal seam for offline tests.
@MainActor
protocol ManusUtilityTransport {
    var key: String { get }
    func get(_ endpoint: String, _ query: [String: String]) async throws -> [String: Any]
    func post(_ endpoint: String, _ body: [String: Any]) async throws -> [String: Any]
}

extension ManusAPI: ManusUtilityTransport {}

/// Owns only the hidden companion task it creates. Instantiate once per app connection.
/// No keychain access, task deletion/stopping, personal-Agent shortcut, or automatic POST retry.
@MainActor
final class ManusUtilitySession {
    var onCreated: ((String) -> Void)?
    var taskID: String? { scope.flatMap { records[$0]?.taskID } }

    private struct Round: Codable {
        let token: String
        let baselineID: String?
        let firstCreate: Bool
        var marker: String { "[meow-utility-turn:\(token)]" }
    }
    private struct Reference: Codable {
        var taskID: String?
        var pending: Round?
    }
    private final class Context {
        let deadline: ContinuousClock.Instant
        let generation: Int
        let scope: String
        var readRetries = 6  // total additional GET attempts in one run, not per loop
        init(timeout: TimeInterval, generation: Int, scope: String) {
            deadline = ContinuousClock.now.advanced(by: .seconds(timeout))
            self.generation = generation
            self.scope = scope
        }
    }

    private let defaults: UserDefaults?
    private let preview: Bool
    private var scope: String?
    private var records: [String: Reference] = [:]
    private var generation = 0
    private var busy = false
    private var races: [UUID: UtilityRequestRace] = [:]
    private static var activeScopes: Set<String> = []
    private static var networkFlights: [String: Int] = [:]
    private static let preferencePrefix = "meow.manus.utilitySession.v1."
    // Tests can shorten sleeps without changing the public API.
    var pollingInterval: TimeInterval = 1

    /// nil means memory-only. Pass the app's own defaults explicitly for restart persistence.
    /// Preview never reads/writes defaults and rejects run before consulting any transport.
    init(defaults: UserDefaults? = nil, preview: Bool = false) {
        self.defaults = preview ? nil : defaults
        self.preview = preview
    }

    func run(api: ManusAPI, prompt: String, title: String, schema: [String: Any],
             attachments: [[String: Any]] = [], profile: String = "lite",
             timeout: TimeInterval = 240) async throws -> [String: Any] {
        try await run(transport: api, prompt: prompt, title: title, schema: schema,
                      attachments: attachments, profile: profile, timeout: timeout)
    }

    /// Only forgets this credential's local reference, never removes a server task.
    /// This is the explicit escape hatch for a create whose response / ID was lost.
    func resetLocalReference() {
        invalidateConnection()
        if let scope {
            records.removeValue(forKey: scope)
            defaults?.removeObject(forKey: Self.preferencePrefix + scope)
        }
        // Keep the selected credential namespace, so taskID is now nil.
    }

    /// Cancels local waiting and detaches the credential selection. Keeps references for reconnect.
    func resetConnection() {
        invalidateConnection()
        scope = nil
    }

    private func invalidateConnection() {
        generation += 1
        for race in Array(races.values) { race.finish(.failure(CancellationError()), cancelRequest: true) }
    }

    // MARK: Offline-testable implementation (not a second production API)

    func run(transport: any ManusUtilityTransport, prompt: String, title: String,
             schema: [String: Any], attachments: [[String: Any]] = [],
             profile: String = "lite", timeout: TimeInterval = 240) async throws -> [String: Any] {
        guard !preview else { throw failure("预览模式不连接 Manus，也不创建伴随任务") }
        try Task.checkCancellation()
        guard !busy else { throw failure("内部结构化线程正忙，请等待当前请求结束") }
        guard timeout.isFinite, timeout > 0, timeout <= 86_400 else {
            throw failure("timeout 必须在 0 到 86400 秒之间")
        }
        guard !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              schema["type"] as? String == "object",
              JSONSerialization.isValidJSONObject(schema),
              JSONSerialization.isValidJSONObject(attachments) else {
            throw failure("内部请求需要非空 prompt、object 根 schema 和有效 JSON 附件")
        }
        // This module is intentionally lightweight; do not silently upgrade its companion.
        guard profile == "lite" else { throw failure("内部伴随线程仅支持 lite profile") }
        guard !transport.key.isEmpty else { throw failure("没有 Manus API 凭据") }
        let account = SHA256.hash(data: Data(transport.key.utf8)).map { String(format: "%02x", $0) }.joined()
        guard !Self.activeScopes.contains(account), Self.networkFlights[account, default: 0] == 0 else {
            throw failure("该凭据的内部结构化线程正忙（可能仍有未结束的网络请求）")
        }
        busy = true
        Self.activeScopes.insert(account)
        defer { busy = false; Self.activeScopes.remove(account) }
        scope = account
        try restore(account)
        let context = Context(timeout: timeout, generation: generation, scope: account)

        if let previous = records[account], previous.taskID == nil, previous.pending != nil {
            throw failure("上次创建的响应不明，禁止重试创建；请人工核对后显式清除本机引用")
        }

        let round: Round
        let id: String
        if let existing = records[account]?.taskID {
            guard validTaskID(existing) else { throw failure("本机伴随任务引用无效；不会访问已有 Agent") }
            // Recover only by reading the SAME task; never replay an ambiguous POST.
            if let pending = records[account]?.pending {
                let events = try await eventsAfterBaseline(existing, round: pending, transport: transport, context: context)
                let state = try await detail(existing, transport: transport, context: context)
                guard try completedResult(events, round: pending) != nil, isIdle(state) else {
                    throw failure("上一轮尚未核实完成（含结果迟到或发送不明）；保留同一线程，请稍后刷新")
                }
                records[account]?.pending = nil
                try save(account)
            }
            try requireIdle(await detail(existing, transport: transport, context: context))
            let baseline = try await latestEventID(existing, transport: transport, context: context)
            // Recheck after the baseline read; unknown / waiting / busy is never treated as idle.
            try requireIdle(await detail(existing, transport: transport, context: context))
            round = Round(token: UUID().uuidString, baselineID: baseline, firstCreate: false)
            records[account]?.pending = round
            try save(account) // write-ahead before the non-idempotent POST
            let body: [String: Any] = [
                "task_id": existing,
                "message": message(prompt: prompt, round: round, attachments: attachments),
                "agent_profile": "lite",
                "clear_connectors": true,
                "structured_output_schema": schema,
            ]
            let sent = try await request(context) { try await transport.post("task.sendMessage", body) }
            guard Self.boolean(sent["ok"]) == true,
                  sent["task_id"] as? String == existing else {
                throw failure("发送响应不完整，结果不明；不会重发或另建线程")
            }
            id = existing
        } else {
            round = Round(token: UUID().uuidString, baselineID: nil, firstCreate: true)
            records[account] = Reference(taskID: nil, pending: round)
            try save(account) // tombstone survives cancellation / timeout / lost create response
            let body: [String: Any] = [
                "message": message(prompt: prompt, round: round, attachments: attachments),
                "title": "喵岛 · 内部伴随 · \(title)",
                "locale": "zh-CN", "agent_profile": "lite",
                "interactive_mode": false, "hide_in_task_list": true,
                "share_visibility": "private", "structured_output_schema": schema,
            ]
            let created = try await request(context) { [self] in
                let response = try await transport.post("task.create", body)
                // Even a response delivered after the local deadline may recover the ID.
                // Never resurrect a reference explicitly reset while the request was in flight.
                if records[account]?.pending?.token == round.token,
                   Self.boolean(response["ok"]) == true,
                   let returnedID = response["task_id"] as? String, validTaskID(returnedID) {
                    records[account]?.taskID = returnedID
                    try save(account)
                    // Disconnect detaches UI state, but may still recover the old namespace.
                    if generation == context.generation, scope == account { onCreated?(returnedID) }
                }
                return response
            }
            guard Self.boolean(created["ok"]) == true,
                  let createdID = created["task_id"] as? String, validTaskID(createdID) else {
                throw failure("创建响应没有可信任务编号；禁止自动重试创建")
            }
            id = createdID
        }

        while true {
            try check(context)
            let events = try await eventsAfterBaseline(id, round: round, transport: transport, context: context)
            let result = try completedResult(events, round: round)
            let state = try await detail(id, transport: transport, context: context)
            // A fresh result can precede status refresh. Keep it and poll; do not report failure.
            if let result, isIdle(state) {
                try check(context)
                records[account]?.pending = nil
                try save(account)
                guard Self.boolean(result["success"]) == true else {
                    throw failure(result["error"] as? String ?? "Manus 结构化提取未成功")
                }
                guard let value = result["value"] as? [String: Any] else {
                    throw failure("Manus 结构化 value 不是 object")
                }
                return value
            }
            // Ignore transient stale waiting/error if a fresh result already exists.
            if result == nil {
                let status = state["status"] as? String
                if status == "waiting" { throw failure("内部线程需要人工输入或确认；不会自动授权") }
                if status == "error" { throw failure("内部线程出错，保留引用供后续核对") }
            }
            try await pause(context)
        }
    }

    private func message(prompt: String, round: Round, attachments: [[String: Any]]) -> [String: Any] {
        let text = "这是喵岛的内部结构化处理，不是普通聊天。仅处理本轮输入，不复用历史答案；不要执行外部动作。\n" +
                   round.marker + "\n" + prompt
        if attachments.isEmpty { return ["content": text, "connectors": [String]()] }
        return ["content": [["type": "text", "text": text]] + attachments, "connectors": [String]()]
    }

    // MARK: Event boundaries: IDs are opaque. Never compare them lexicographically.

    private func latestEventID(_ id: String, transport: any ManusUtilityTransport,
                               context: Context) async throws -> String? {
        let page = try await read("task.listMessages", ["task_id": id, "order": "desc", "limit": "1", "verbose": "true"],
                                  transport: transport, context: context)
        guard let messages = page["messages"] as? [[String: Any]],
              Self.boolean(page["has_more"]) != nil else { throw failure("事件基线响应不完整") }
        if let returnedTask = page["task_id"] as? String, returnedTask != id {
            throw failure("事件基线属于另一线程")
        }
        guard let event = messages.first else {
            // An existing companion must have its original user event. Empty is an unknown read.
            throw failure("已有伴随线程缺少事件基线，拒绝发送")
        }
        guard let eventID = event["id"] as? String, !eventID.isEmpty else { throw failure("事件缺少 id") }
        return eventID
    }

    private func eventsAfterBaseline(_ id: String, round: Round, transport: any ManusUtilityTransport,
                                     context: Context) async throws -> [[String: Any]] {
        var result: [[String: Any]] = []
        var seenIDs: Set<String> = []
        var seenCursors: Set<String> = []
        var cursor: String?
        for _ in 0..<100 {
            var query = ["task_id": id, "order": "asc", "limit": "200", "verbose": "true"]
            if let cursor { query["cursor"] = cursor }
            else if let baseline = round.baselineID { query["start_event_id"] = baseline }
            let page = try await read("task.listMessages", query, transport: transport, context: context)
            guard let messages = page["messages"] as? [[String: Any]],
                  let hasMore = Self.boolean(page["has_more"]) else { throw failure("事件分页响应不完整") }
            if let returnedTask = page["task_id"] as? String, returnedTask != id {
                throw failure("事件响应属于另一线程")
            }
            for event in messages {
                guard let eventID = event["id"] as? String, !eventID.isEmpty else { throw failure("事件缺少 id") }
                if seenIDs.insert(eventID).inserted { result.append(event) }
            }
            if !hasMore {
                // start_event_id is inclusive. Reject a server ignoring / losing that boundary.
                if let baseline = round.baselineID {
                    guard result.first?["id"] as? String == baseline else { throw failure("事件基线已丢失，拒绝使用历史结果") }
                    result.removeFirst()
                }
                return result
            }
            guard let next = page["next_cursor"] as? String, !next.isEmpty,
                  seenCursors.insert(next).inserted else { throw failure("事件分页游标缺失或重复") }
            cursor = next // never combine cursor and start_event_id
        }
        throw failure("事件分页超过安全上限；保留线程，拒绝不完整历史")
    }

    /// The exact visible user-turn marker is the anchor, not request time or ID ordering.
    /// A result before that event is never eligible, even if returned by a new polling call.
    private func completedResult(_ events: [[String: Any]], round: Round) throws -> [String: Any]? {
        var anchored = false
        var output: [String: Any]?
        for event in events {
            if event["type"] as? String == "user_message" {
                let content = (event["user_message"] as? [String: Any])?["content"] as? String ?? ""
                if content.contains(round.marker), !anchored { anchored = true }
                else { throw failure("伴随线程出现非本轮用户消息；为避免串轮，拒绝继续") }
            }
            guard anchored else { continue }
            if event["type"] as? String == "structured_output_result" {
                guard output == nil,
                      let payload = event["structured_output_result"] as? [String: Any] else {
                    throw failure("本轮结构化结果缺失或多义")
                }
                output = payload
            }
        }
        return output
    }

    // MARK: Completion, deadline, bounded GET retries

    private func detail(_ id: String, transport: any ManusUtilityTransport,
                        context: Context) async throws -> [String: Any] {
        let response = try await read("task.detail", ["task_id": id], transport: transport, context: context)
        guard let task = response["task"] as? [String: Any], task["id"] as? String == id else {
            throw failure("task.detail 缺少可信线程状态")
        }
        return task
    }
    private func isIdle(_ state: [String: Any]) -> Bool {
        state["status"] as? String == "stopped" && Self.boolean(state["has_running_background_jobs"]) == false
    }
    private func requireIdle(_ state: [String: Any]) throws {
        guard isIdle(state) else { throw failure("上一轮未停止、后台仍忙或状态未知，拒绝发送新一轮") }
    }
    private func check(_ context: Context) throws {
        try Task.checkCancellation()
        guard generation == context.generation else { throw CancellationError() }
        guard ContinuousClock.now < context.deadline else {
            throw failure("内部请求到达硬截止；完成状态未知，保留同一线程且不重发")
        }
    }
    private func pause(_ context: Context) async throws {
        try check(context)
        let wake = min(context.deadline, ContinuousClock.now.advanced(by: .seconds(max(0.001, pollingInterval))))
        try await ContinuousClock().sleep(until: wake)
        try check(context)
    }
    private func read(_ endpoint: String, _ query: [String: String], transport: any ManusUtilityTransport,
                      context: Context) async throws -> [String: Any] {
        var localRetries = 2
        while true {
            do {
                let json = try await request(context) { try await transport.get(endpoint, query) }
                guard Self.boolean(json["ok"]) == true else { throw failure("Manus GET 响应未成功") }
                return json
            } catch {
                try check(context)
                if error is CancellationError { throw error }
                guard localRetries > 0, context.readRetries > 0 else { throw error }
                localRetries -= 1
                context.readRetries -= 1
                try await pause(context)
            }
        }
    }

    /// Races an individual request against one monotonic, whole-run deadline. Unlike a task group,
    /// it does not wait indefinitely for a transport that ignores cancellation. Its network fence
    /// remains held until the actual request returns, preventing a second POST during that interval.
    private func request(_ context: Context,
                         operation: @escaping @MainActor () async throws -> [String: Any]) async throws -> [String: Any] {
        try check(context)
        let race = UtilityRequestRace()
        let raceID = UUID()
        races[raceID] = race
        defer { races.removeValue(forKey: raceID) }
        let response: [String: Any] = try await withTaskCancellationHandler(operation: {
            try await withCheckedThrowingContinuation { continuation in
                race.continuation = continuation
                Self.networkFlights[context.scope, default: 0] += 1
                race.request = Task { @MainActor in
                    defer {
                        Self.networkFlights[context.scope, default: 1] -= 1
                        if Self.networkFlights[context.scope] == 0 { Self.networkFlights.removeValue(forKey: context.scope) }
                    }
                    do {
                        // A request Task can be cancelled before its first executor turn.
                        // Do not dispatch its POST just because the continuation already exists.
                        try check(context)
                        race.finish(.success(try await operation()), cancelRequest: false)
                    }
                    catch { race.finish(.failure(error), cancelRequest: false) }
                }
                race.timer = Task { @MainActor in
                    do {
                        try await ContinuousClock().sleep(until: context.deadline)
                        race.finish(.failure(ManusError(message: "内部请求到达硬截止；POST 不会重试，状态待核实")), cancelRequest: true)
                    } catch { /* timer cancelled by result or caller */ }
                }
                if Task.isCancelled { race.finish(.failure(CancellationError()), cancelRequest: true) }
            }
        }, onCancel: {
            Task { @MainActor in race.finish(.failure(CancellationError()), cancelRequest: true) }
        })
        try check(context)
        return response
    }

    // MARK: Local-only references

    private func restore(_ account: String) throws {
        guard let defaults else { return }
        let key = Self.preferencePrefix + account
        guard let data = defaults.data(forKey: key) else { return }
        do {
            let record = try JSONDecoder().decode(Reference.self, from: data)
            guard record.taskID.map(validTaskID) ?? (record.pending != nil) else { throw failure("无效本机引用") }
            records[account] = record
        } catch {
            throw failure("本机伴随引用损坏；不会自动创建替代任务，请显式清除引用")
        }
    }
    private func save(_ account: String) throws {
        guard !preview, let defaults, let reference = records[account] else { return }
        defaults.set(try JSONEncoder().encode(reference), forKey: Self.preferencePrefix + account)
    }
    private func validTaskID(_ id: String) -> Bool {
        !id.isEmpty && id != "agent-default-main_task" && !id.contains("://") && !id.contains("/")
    }
    private static func boolean(_ value: Any?) -> Bool? {
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return nil }
        return number.boolValue
    }
    private func failure(_ message: String) -> ManusError { ManusError(message: message) }
}

/// Main-actor one-shot continuation, including cancellation and late transport responses.
@MainActor
private final class UtilityRequestRace {
    var continuation: CheckedContinuation<[String: Any], Error>?
    var request: Task<Void, Never>?
    var timer: Task<Void, Never>?
    private var finished = false

    func finish(_ result: Result<[String: Any], Error>, cancelRequest: Bool) {
        guard !finished else { return }
        finished = true
        timer?.cancel()
        if cancelRequest { request?.cancel() }
        let waiting = continuation
        continuation = nil
        waiting?.resume(with: result)
    }
}
