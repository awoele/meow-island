import Foundation

/// These are proposals, never arbitrary model-generated code or automatic tool calls.
enum CatActionKind: String, Codable, CaseIterable {
    case focus, quiet, resumeQuiet, todo, note, openApp, music, nextTrack, task, remember, none
}

enum CatExpression: String, Codable, CaseIterable {
    case warm, curious, proud, sleepy, calm
    var symbol: String {
        switch self {
        case .warm: return "heart.fill"
        case .curious: return "sparkles"
        case .proud: return "star.fill"
        case .sleepy: return "moon.stars.fill"
        case .calm: return "leaf.fill"
        }
    }
    var caption: String {
        switch self {
        case .warm: return "蹭蹭你"
        case .curious: return "竖起耳朵"
        case .proud: return "替你骄傲"
        case .sleepy: return "安静打个盹"
        case .calm: return "陪你慢慢来"
        }
    }
}

struct CatProposal: Identifiable, Equatable {
    let id = UUID()
    let kind: CatActionKind
    let argument: String
    let minutes: Int

    init?(kind: CatActionKind, argument: String = "", minutes: Int = 25) {
        guard kind != .none else { return nil }
        let clean = argument.trimmingCharacters(in: .whitespacesAndNewlines)
        if [.todo, .note, .openApp, .task, .remember].contains(kind), clean.isEmpty { return nil }
        if kind == .openApp {
            guard clean.count <= 80, !clean.contains("/"), !clean.contains("\\"), !clean.contains(":") else { return nil }
        }
        if kind == .remember, ["密码", "密钥", "验证码", "银行卡", "口令", "api key"].contains(where: { clean.lowercased().contains($0) }) { return nil }
        self.kind = kind
        self.argument = String(clean.prefix(kind == .remember ? 100 : 1000))
        self.minutes = min(120, max(1, minutes))
    }

    static func parse(_ json: [String: Any]) -> CatProposal? {
        guard let name = json["action"] as? String, let kind = CatActionKind(rawValue: name) else { return nil }
        return CatProposal(kind: kind, argument: json["argument"] as? String ?? "", minutes: (json["minutes"] as? NSNumber)?.intValue ?? 25)
    }

    var symbol: String {
        switch kind {
        case .focus: return "timer"
        case .quiet: return "moon.fill"
        case .resumeQuiet: return "sun.max.fill"
        case .todo: return "checkmark.circle"
        case .note: return "note.text"
        case .openApp: return "arrow.up.forward.app"
        case .music: return argument == "pause" ? "pause.fill" : "play.fill"
        case .nextTrack: return "forward.end.fill"
        case .task: return "sparkles"
        case .remember: return "bookmark.fill"
        case .none: return "checkmark"
        }
    }

    var title: String {
        switch kind {
        case .focus: return "开始 \(minutes) 分钟专注"
        case .quiet: return "安静陪伴 \(minutes) 分钟"
        case .resumeQuiet: return "恢复普通提醒"
        case .todo: return "加入待办：\(String(argument.prefix(20)))"
        case .note: return "保存到速记"
        case .openApp: return "打开 \(argument)"
        case .music: return argument == "pause" ? "暂停音乐" : argument == "play" ? "继续播放" : "播放 / 暂停"
        case .nextTrack: return "下一首"
        case .task: return "整理到 Manus 草稿"
        case .remember: return "记住这个偏好"
        case .none: return ""
        }
    }

    var explanation: String {
        switch kind {
        case .todo, .note, .remember, .task: return argument
        case .openApp: return "只打开本机已安装的软件，不运行脚本。"
        case .focus: return "不会覆盖正在进行的专注；普通通知会安静一些。"
        case .quiet: return "保留真实未读角标，稍后给你一条提醒汇总。"
        case .resumeQuiet: return "若仍在会议或全屏场景，自动安静规则继续生效。"
        default: return "点击才执行，你随时可以忽略。"
        }
    }
}

/// A few explicit local commands remain usable without a cloud account.
/// This is intentionally not presented as an LLM when no cloud is connected.
enum CatIntentParser {
    static func parse(_ original: String) -> CatProposal? {
        let text = original.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if text.hasSuffix("?") || text.hasSuffix("？") || ["怎么", "为什么", "怎样", "是什么"].contains(where: text.hasPrefix) { return nil }
        let minutes = duration(in: text)
        if ["取消免打扰", "退出免打扰", "恢复提醒", "取消安静", "不必安静"].contains(where: text.contains) {
            return CatProposal(kind: .resumeQuiet)
        }
        if ["免打扰", "安静陪我", "安静陪伴", "别打扰", "不要打扰", "安静一下"].contains(where: text.contains) {
            return CatProposal(kind: .quiet, minutes: minutes ?? 30)
        }
        if ["不要", "不想", "别开始"].contains(where: text.hasPrefix) { return nil }
        if text.contains("专注"), ["开始", "帮我", "我要", "启动"].contains(where: text.contains) {
            return CatProposal(kind: .focus, minutes: minutes ?? 25)
        }
        for prefix in ["添加待办：", "添加待办:", "添加待办", "记个待办", "待办：", "待办:"] where text.hasPrefix(prefix) {
            return CatProposal(kind: .todo, argument: String(text.dropFirst(prefix.count)))
        }
        for prefix in ["帮我记下", "记一下", "记下：", "记下:", "速记：", "速记:"] where text.hasPrefix(prefix) {
            return CatProposal(kind: .note, argument: String(text.dropFirst(prefix.count)))
        }
        for prefix in ["记住我的偏好：", "记住我", "以后记得我"] where text.hasPrefix(prefix) {
            return CatProposal(kind: .remember, argument: String(text.dropFirst(prefix.count)))
        }
        for prefix in ["打开", "启动软件"] where text.hasPrefix(prefix) {
            return CatProposal(kind: .openApp, argument: String(text.dropFirst(prefix.count)))
        }
        if text.contains("暂停音乐") { return CatProposal(kind: .music, argument: "pause") }
        if text.contains("播放音乐") || text.contains("继续播放") { return CatProposal(kind: .music, argument: "play") }
        if text == "下一首" || text == "切下一首" { return CatProposal(kind: .nextTrack) }
        for prefix in ["交给 Manus：", "交给Manus：", "交给Manus", "交给 Manus"] where text.hasPrefix(prefix) {
            return CatProposal(kind: .task, argument: String(text.dropFirst(prefix.count)))
        }
        return nil
    }

    private static func duration(in text: String) -> Int? {
        guard let regex = try? NSRegularExpression(pattern: "([0-9]{1,3})\\s*(?:分钟|分|minutes?|min|m\\b)", options: [.caseInsensitive]),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text), let value = Int(text[range]) else { return nil }
        return min(120, max(1, value))
    }
}
