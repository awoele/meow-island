import AppKit
import ApplicationServices
import AVFoundation
import Foundation
import Speech

/// Explicit developer launch flag. Every remote operation is GET; no real messages or paid tasks.
@MainActor enum AppDiagnostics {
    static func launchIfRequested(_ app: NSApplication) -> Bool {
        guard let argument = CommandLine.arguments.first(where: { $0.hasPrefix("--connection-report=") || $0.hasPrefix("--ai-smoke-report=") }) else { return false }
        let path = argument.split(separator: "=", maxSplits: 1).last.map(String.init) ?? ""
        guard path.hasPrefix("/"), !FileManager.default.fileExists(atPath: path) else { exit(64) }
        app.setActivationPolicy(.prohibited)
        let run = ConnectionDiagnosticRun(path: path, app: app)
        Task { await run.start() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 35) { run.timeout() }
        app.run()
        return true
    }
}

@MainActor private final class ConnectionDiagnosticRun {
    let path: String
    let app: NSApplication
    var finished = false
    var report: [String: Any] = ["readOnly": true, "createdTasks": 0, "sentMessages": 0,
        "recordedAudio": false, "sharedNotifications": false, "storedMessageBodies": false]
    init(path: String, app: NSApplication) { self.path = path; self.app = app }
    func start() async {
        report["accessibilityTrusted"] = AXIsProcessTrusted()
        report["microphoneStatus"] = AVCaptureDevice.authorizationStatus(for: .audio).rawValue
        report["speechStatus"] = SFSpeechRecognizer.authorizationStatus().rawValue
        guard !UIReview.isEnabled else { report["error"] = "预览不访问账户"; finish(); return }
        let key = await Task.detached(priority: .utility) { Keychain.read("manus", allowUI: false) }.value
        guard !finished else { return }
        guard let key else {
            report["credentialAvailableWithoutPrompt"] = false
            report["error"] = "系统尚未允许静默读取已保存的连接；未进行任何网络检查。请在喵岛正常启动时自行处理 macOS 钥匙串授权。"
            finish(); return
        }
        report["credentialAvailableWithoutPrompt"] = true
        let api = ManusAPI(key: key)
        do {
            _ = try await api.get("user.me")
            report["authenticationOK"] = true
        } catch {
            report["authenticationOK"] = false
            report["error"] = "只读身份检查未通过，请检查网络和账户权限。"
            finish(); return
        }
        guard !finished else { return }
        do {
            let agents = try await api.get("agent.list")
            report["agentDirectoryOK"] = true
            report["agentResponseFields"] = agents.keys.sorted()
            report["agentDataIsArray"] = agents["data"] is [[String: Any]]
            if let object = agents["data"] as? [String: Any] { report["agentDataFields"] = object.keys.sorted() }
            report["agentCount"] = (agents["data"] as? [[String: Any]] ?? []).count
        } catch { report["agentDirectoryOK"] = false }
        guard !finished else { return }
        do {
            let tasks = try await api.get("task.list", ["scope": "all", "limit": "5", "order": "desc"])
            report["personalTaskListOK"] = true
            report["sampleTaskCount"] = (tasks["data"] as? [[String: Any]] ?? []).count
            if let first = (tasks["data"] as? [[String: Any]])?.first,
               let taskID = (first["id"] as? String) ?? (first["task_id"] as? String) {
                do {
                    _ = try await api.get("task.listMessages", ["task_id": taskID, "limit": "1", "order": "desc", "verbose": "false"])
                    report["existingConversationMessagesReadable"] = true
                } catch { report["existingConversationMessagesReadable"] = false }
            }
        } catch { report["personalTaskListOK"] = false }
        guard !finished else { return }
        do {
            let detail = try await api.get("task.detail", ["task_id": "agent-default-main_task"])
            report["defaultAgentDetailOK"] = detail["task"] is [String: Any]
            let messages = try await api.get("task.listMessages", ["task_id": "agent-default-main_task", "order": "desc", "limit": "1", "verbose": "false"])
            report["defaultAgentMessagesOK"] = messages["messages"] is [[String: Any]]
        } catch {
            report["defaultAgentReadError"] = String(error.localizedDescription.replacingOccurrences(of: key, with: "[redacted]").prefix(240))
            report["defaultAgentMessagesOK"] = false
            report["hint"] = "默认主会话读取未通过；可在界面中选择其他有权访问的 Agent 或原任务。不会回退新建任务。"
        }
        finish()
    }
    func timeout() {
        guard !finished else { return }
        report["timedOut"] = true
        report["error"] = "只读检查达到35秒截止；没有发送消息或创建任务。"
        finish()
    }
    func finish() {
        guard !finished else { return }
        finished = true
        if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: URL(fileURLWithPath: path), options: .atomic)
        }
        app.terminate(nil)
    }
}
