import Combine
import Foundation

struct DeliveryLink: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let url: URL
}

struct TaskDelivery: Identifiable, Equatable, Sendable {
    let id: String
    let taskID: String
    let title: String
    let summary: String
    let links: [DeliveryLink]
    let taskURL: URL?
    let isVerifiedComplete: Bool
    let statusText: String
}

/// In-memory result inbox. Never creates tasks, reads credentials, opens URLs,
/// downloads attachments, or persists the task's text / temporary signed URLs.
@MainActor
final class DeliveryStore: ObservableObject {
    @Published private(set) var items: [TaskDelivery] = []
    @Published private(set) var isLoading = false
    @Published private(set) var lastError: String?
    var onReady: ((TaskDelivery) -> Void)?

    /// Data (not [String: Any]) crosses the concurrency boundary. This internal
    /// seam also permits deterministic, credential-free offline tests.
    typealias Request = @Sendable (ManusAPI, String, [String: String]) async throws -> Data
    private let request: Request
    private let retryDelay: UInt64
    private let deadline: UInt64
    private let preview: Bool
    private var jobs: [String: Task<Void, Never>] = [:]
    private var timers: [String: Task<Void, Never>] = [:]
    private var generations: [String: UUID] = [:]
    private var seeds: [String: Seed] = [:]
    private var notified: Set<String> = []

    init() {
        request = { api, endpoint, query in
            try await Self.readAPI(api, endpoint, query)
        }
        retryDelay = 2_000_000_000
        deadline = 44_000_000_000
        preview = UIReview.isEnabled
        if preview { items = [Self.sample] }
    }

    /// Internal test initializer; normal app integration uses init().
    init(request: @escaping Request, retryDelayNanoseconds: UInt64 = 2_000_000_000,
         deadlineNanoseconds: UInt64 = 44_000_000_000, preview: Bool = false) {
        self.request = request
        retryDelay = min(retryDelayNanoseconds, 2_000_000_000)
        deadline = min(max(deadlineNanoseconds, 1), 44_000_000_000)
        self.preview = preview
        if preview { items = [Self.sample] }
    }

    func receive(_ task: ManusTask, api: ManusAPI?) {
        let seed = Seed(id: task.id, title: Self.plainText(task.title, limit: 160),
                        url: Self.safeURL(task.url?.absoluteString) ?? Self.taskURL(task.id))
        seeds[task.id] = seed
        // Duplicate finish notifications never extend an in-flight deadline.
        guard jobs[task.id] == nil else { return }
        start(seed, api: api)
    }

    func refresh(_ taskID: String, api: ManusAPI?) {
        guard !taskID.isEmpty else {
            lastError = "无法刷新：缺少任务编号。"
            return
        }
        let seed = seeds[taskID] ?? Seed(id: taskID, title: "Manus 任务", url: Self.taskURL(taskID))
        seeds[taskID] = seed
        cancel(taskID)
        start(seed, api: api)
    }

    func dismiss(_ id: String) {
        cancel(id)
        items.removeAll { $0.id == id }
        seeds.removeValue(forKey: id)
        // Keep notified: dismiss/re-receive must not announce the same task twice.
    }

    private func start(_ seed: Seed, api: ManusAPI?) {
        guard !seed.id.isEmpty else {
            lastError = "无法读取成果：缺少任务编号。"
            return
        }
        if preview {
            let sample = TaskDelivery(id: seed.id, taskID: seed.id, title: "示例 · \(seed.title)",
                                      summary: Self.sample.summary, links: Self.sample.links,
                                      taskURL: Self.sample.taskURL, isVerifiedComplete: true,
                                      statusText: "UIReview 示例 · 非真实任务成果")
            upsert(sample)
            lastError = nil
            return // Never call request or onReady for preview samples.
        }
        pending(seed, status: "待核实 · 正在读取任务与成果")
        guard let api else {
            lastError = "尚未连接 Manus；可打开原任务查看成果。"
            pending(seed, status: "待核实 · 未连接 Manus")
            return
        }
        lastError = nil
        let generation = UUID()
        generations[seed.id] = generation
        jobs[seed.id] = Task { [weak self] in
            guard let self else { return }
            await self.load(seed, api: api, generation: generation)
            self.finish(seed.id, generation: generation)
        }
        timers[seed.id] = Task { [weak self, deadline] in
            do { try await Task.sleep(nanoseconds: deadline) } catch { return }
            guard let self, self.current(seed.id, generation) else { return }
            self.lastError = "成果读取已达到时限；完成状态待核实，请打开原任务或手动刷新。"
            self.pending(seed, status: "待核实 · 读取已超时")
            self.cancel(seed.id)
        }
        isLoading = true
    }

    private func load(_ original: Seed, api: ManusAPI, generation: UUID) async {
        var seed = original
        // Initial read plus exactly two automatic retries, never an infinite poll.
        for attempt in 0...2 {
            guard current(seed.id, generation) else { return }
            do {
                let data = try await request(api, "task.detail", ["task_id": seed.id])
                guard current(seed.id, generation) else { return }
                let detail = try JSONDecoder().decode(DetailEnvelope.self, from: data)
                guard let task = detail.task, task.id == nil || task.id == seed.id else {
                    throw ReadError.invalidResponse
                }
                if let title = task.title, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    seed.title = Self.plainText(title, limit: 160)
                }
                seed.url = Self.safeURL(task.taskURL) ?? seed.url
                seeds[seed.id] = seed
                let message = try await latestAssistant(seed.id, api: api, generation: generation)
                guard current(seed.id, generation) else { return }
                let result = try await extract(message, seed: seed, api: api, generation: generation)
                guard current(seed.id, generation) else { return }
                let verified = task.status == "stopped" && task.background == false
                let delivery = TaskDelivery(id: seed.id, taskID: seed.id, title: seed.title,
                    summary: result.summary.isEmpty ? "暂未找到可显示的文字摘要；可打开原任务查看。" : result.summary,
                    links: result.links, taskURL: seed.url, isVerifiedComplete: verified,
                    statusText: verified ? "已核实完成" : Self.status(task))
                upsert(delivery)
                lastError = task.status == "error" ? "Manus 主任务出错；请打开原任务查看详情。" : result.warning
                if verified {
                    if notified.insert(seed.id).inserted { onReady?(delivery) }
                    return
                }
            } catch {
                guard current(seed.id, generation) else { return }
                // Do not surface server payloads or credentials via localizedDescription.
                lastError = "暂时无法读取 Manus 成果；可打开原任务查看或稍后刷新。"
                pending(seed, status: "待核实 · 读取失败")
            }
            if attempt < 2 {
                do { try await Task.sleep(nanoseconds: retryDelay) } catch { return }
            }
        }
    }

    private func latestAssistant(_ id: String, api: ManusAPI, generation: UUID) async throws -> Assistant? {
        var cursor: String?
        // At most two recent pages; never scan or store a whole conversation.
        for _ in 0..<2 {
            var query = ["task_id": id, "order": "desc", "limit": "100", "verbose": "false"]
            if let cursor { query["cursor"] = cursor }
            let data = try await request(api, "task.listMessages", query)
            guard current(id, generation) else { throw CancellationError() }
            let page = try JSONDecoder().decode(MessagesEnvelope.self, from: data)
            guard page.taskID == nil || page.taskID == id else { throw ReadError.invalidResponse }
            if let message = page.messages.compactMap(\.assistant).first(where: {
                !($0.content ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !($0.attachments ?? []).isEmpty
            }) { return message }
            guard page.hasMore == true, let next = page.nextCursor, !next.isEmpty, next != cursor else { break }
            cursor = next
        }
        return nil
    }

    private func extract(_ message: Assistant?, seed: Seed, api: ManusAPI, generation: UUID) async throws -> Extraction {
        guard let message else { return Extraction(summary: "", links: [], warning: nil) }
        let content = String((message.content ?? "").prefix(32_000))
        let attachments = Array((message.attachments ?? []).prefix(12))
        var links: [DeliveryLink] = []
        var resolvedPaths: [String: URL] = [:]
        var unresolved = false
        var warning: String?
        var fileLookups = 0
        var resolvedFiles: [String: URL] = [:]
        var attemptedFiles: Set<String> = []
        func append(_ title: String, _ url: URL, identity: String? = nil) {
            let id = identity ?? url.absoluteString
            guard links.count < 12, !links.contains(where: { $0.url == url || $0.id == id }) else { return }
            let label = Self.plainText(title, limit: 120)
            links.append(DeliveryLink(id: id,
                                      title: label.isEmpty ? "查看链接" : label, url: url))
        }
        for attachment in attachments {
            var url = Self.safeURL(attachment.url)
            if url == nil, let fileID = attachment.fileID, !fileID.isEmpty {
                url = resolvedFiles[fileID]
                if url == nil, fileLookups < 4, attemptedFiles.insert(fileID).inserted {
                    fileLookups += 1
                    do {
                        let data = try await request(api, "file.detail", ["file_id": fileID])
                        guard current(seed.id, generation) else { throw CancellationError() }
                        let file = try JSONDecoder().decode(FileEnvelope.self, from: data)
                        if file.file?.status == "uploaded", file.file?.id == nil || file.file?.id == fileID,
                           let expiry = file.downloadExpiresAt.flatMap(TimeInterval.init), expiry > Date().timeIntervalSince1970 {
                            url = Self.safeURL(file.downloadURL)
                            resolvedFiles[fileID] = url
                        }
                    } catch {
                        guard current(seed.id, generation) else { throw CancellationError() }
                        warning = "部分附件暂时无法解析；请在原任务中查看。"
                    }
                }
            }
            guard let url else {
                unresolved = true
                if attachment.fileID != nil { warning = "部分附件暂时无法解析；请在原任务中查看。" }
                continue
            }
            if let path = attachment.path, path.hasPrefix("/"), !path.hasPrefix("//") {
                resolvedPaths[path] = url
            }
            let identity = attachment.fileUID.map { "file:\($0):\(attachment.versionUID ?? "")" }
            append(attachment.filename ?? "查看附件", url, identity: identity)
        }
        // Parse link destinations first; never turn rejected protocols into HTTP links.
        let pattern = #"!?\[([^\]\n]*)\]\(\s*(<[^>\n]*>|[^\s\n]*?)(?:\s+\"[^\"\n]*\")?\s*\)"#
        let regex = try NSRegularExpression(pattern: pattern)
        let original = content as NSString
        var text = content
        for match in regex.matches(in: content, range: NSRange(location: 0, length: original.length)).reversed() {
            let label = original.substring(with: match.range(at: 1))
            var destination = original.substring(with: match.range(at: 2))
            if destination.hasPrefix("<"), destination.hasSuffix(">") { destination = String(destination.dropFirst().dropLast()) }
            if let url = Self.safeURL(destination) { append(label, url) }
            else if let path = destination.removingPercentEncoding, let url = resolvedPaths[path] { append(label, url) }
            else { unresolved = true }
            if let range = Range(match.range, in: text) { text.replaceSubrange(range, with: label) }
        }
        if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) {
            let source = text as NSString
            for match in detector.matches(in: text, range: NSRange(location: 0, length: source.length)) {
                if let url = Self.safeURL(source.substring(with: match.range)) {
                    append(url.host ?? "查看链接", url)
                }
            }
        }
        if unresolved, let taskURL = seed.url {
            // A task link is explicitly labelled as fallback, never as a fake download.
            append("在原任务中查看未解析附件或链接", taskURL)
        }
        return Extraction(summary: Self.plainText(text, limit: 420), links: links, warning: warning)
    }

    private func pending(_ seed: Seed, status: String) {
        let old = items.first { $0.id == seed.id }
        upsert(TaskDelivery(id: seed.id, taskID: seed.id, title: seed.title,
                            summary: old?.summary ?? "正在核实成果；也可以先打开原任务。",
                            links: old?.links ?? [], taskURL: seed.url,
                            isVerifiedComplete: false, statusText: status))
    }

    private func upsert(_ delivery: TaskDelivery) {
        if let index = items.firstIndex(where: { $0.id == delivery.id }) { items[index] = delivery }
        else { items.insert(delivery, at: 0) }
    }

    private func current(_ id: String, _ generation: UUID) -> Bool {
        generations[id] == generation && !Task.isCancelled
    }

    private func finish(_ id: String, generation: UUID) {
        guard generations[id] == generation else { return }
        jobs.removeValue(forKey: id)
        timers.removeValue(forKey: id)?.cancel()
        generations.removeValue(forKey: id)
        isLoading = !jobs.isEmpty
    }

    private func cancel(_ id: String) {
        generations.removeValue(forKey: id)
        jobs.removeValue(forKey: id)?.cancel()
        timers.removeValue(forKey: id)?.cancel()
        isLoading = !jobs.isEmpty
    }

    private static func status(_ task: DetailTask) -> String {
        if task.background == true { return "待核实 · 后台工作仍在进行" }
        if task.background == nil { return "待核实 · 后台工作状态未知" }
        switch task.status {
        case "running": return "待核实 · 主任务仍在运行"
        case "waiting": return "待核实 · 等待你的处理"
        case "error": return "待核实 · 主任务出错"
        default: return "待核实 · 任务状态未知"
        }
    }

    /// Allowlist only explicit HTTP(S), with a non-empty host and no credentials,
    /// control characters, ambiguous backslashes, or whitespace.
    private static func safeURL(_ value: String?) -> URL? {
        guard let value, !value.isEmpty,
              !value.unicodeScalars.contains(where: { CharacterSet.whitespacesAndNewlines.contains($0) || CharacterSet.controlCharacters.contains($0) }),
              !value.contains("\\"), let components = URLComponents(string: value),
              let scheme = components.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil,
              let url = components.url else { return nil }
        return url
    }

    private static func taskURL(_ id: String) -> URL? {
        guard !id.isEmpty else { return nil }
        return URL(string: "https://manus.im/app/")?.appendingPathComponent(id)
    }

    private static func plainText(_ value: String, limit: Int) -> String {
        var text = value
        let replacements: [(String, String)] = [
            (#"(?s)```.*?```"#, " "),
            (#"(?s)<!--.*?-->|<[^>]*>"#, " "),
            (#"!?\[([^\]]*)\]\([^\n]*?\)"#, "$1"),
            (#"(?m)^\s{0,3}(?:#{1,6}\s+|>\s*|[-*+]\s+|\d+\.\s+)"#, ""),
            (#"[`*_~]"#, ""),
            (#"[\x00-\x1F\x7F]"#, " "),
            (#"\s+"#, " ")
        ]
        for (pattern, replacement) in replacements {
            text = text.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
        }
        for (entity, character) in [("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&nbsp;", " ")] {
            text = text.replacingOccurrences(of: entity, with: character)
        }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.count > limit ? String(text.prefix(max(0, limit - 1))) + "…" : text
    }

    /// Keep ManusAPI's loose JSON strictly outside the main-actor boundary.
    nonisolated private static func readAPI(_ api: ManusAPI, _ endpoint: String, _ query: [String: String]) async throws -> Data {
        let response = try await api.get(endpoint, query)
        return try JSONSerialization.data(withJSONObject: response)
    }

    private static var sample: TaskDelivery {
        TaskDelivery(id: "delivery-ui-sample", taskID: "delivery-ui-sample", title: "示例 · 本周灵感整理",
                     summary: "这是 UIReview 专用示例，不是真实任务结果。灵感已整理为三个主题，可在成果卡片中查看摘要与链接。",
                     links: [DeliveryLink(id: "sample-link", title: "示例链接（Manus 官网）", url: URL(string: "https://manus.im/")!)],
                     taskURL: URL(string: "https://manus.im/"), isVerifiedComplete: true,
                     statusText: "UIReview 示例 · 非真实任务成果")
    }

    private struct Seed { let id: String; var title: String; var url: URL? }
    private struct Extraction { let summary: String; let links: [DeliveryLink]; let warning: String? }
    private enum ReadError: Error { case invalidResponse }
    private struct DetailEnvelope: Decodable { let task: DetailTask? }
    private struct DetailTask: Decodable {
        let id: String?
        let title: String?
        let status: String?
        let taskURL: String?
        let background: Bool?
        enum CodingKeys: String, CodingKey {
            case id, title, status
            case taskURL = "task_url", background = "has_running_background_jobs"
        }
    }
    private struct MessagesEnvelope: Decodable {
        let taskID: String?
        let messages: [Event]
        let hasMore: Bool?
        let nextCursor: String?
        enum CodingKeys: String, CodingKey {
            case messages
            case taskID = "task_id", hasMore = "has_more", nextCursor = "next_cursor"
        }
    }
    private struct Event: Decodable {
        let assistant: Assistant?
        enum CodingKeys: String, CodingKey { case assistant = "assistant_message" }
    }
    private struct Assistant: Decodable { let content: String?; let attachments: [Attachment]? }
    private struct Attachment: Decodable {
        let filename: String?
        let url: String?
        let path: String?
        let fileID: String?
        let fileUID: String?
        let versionUID: String?
        enum CodingKeys: String, CodingKey {
            case filename, url, path
            case fileID = "file_id", fileUID = "file_uid", versionUID = "version_uid"
        }
    }
    private struct FileEnvelope: Decodable {
        let file: FileMetadata?
        let downloadURL: String?
        let downloadExpiresAt: String?
        enum CodingKeys: String, CodingKey {
            case file
            case downloadURL = "download_url", downloadExpiresAt = "download_expires_at"
        }
    }
    private struct FileMetadata: Decodable { let id: String?; let status: String? }
}
