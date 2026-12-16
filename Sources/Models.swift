import Foundation

enum PetState: CaseIterable, Codable, Identifiable, Hashable, RawRepresentable {
    case agent, surf, chat, study, create, chill

    /// Earlier builds used daily/coding/reading/chat/music/creative. Old stats, rules and
    /// pinned forms decode into the new six forms automatically.
    init?(rawValue: String) {
        switch rawValue {
        case "agent": self = .agent
        case "surf": self = .surf
        case "chat": self = .chat
        case "study", "coding", "reading": self = .study
        case "create", "creative": self = .create
        case "chill", "daily", "music": self = .chill
        default: return nil
        }
    }
    var rawValue: String {
        switch self {
        case .agent: return "agent"
        case .surf: return "surf"
        case .chat: return "chat"
        case .study: return "study"
        case .create: return "create"
        case .chill: return "chill"
        }
    }

    var id: String { rawValue }

    var title: String { shortTitle }

    var shortTitle: String {
        switch self {
        case .agent: return "监工喵"
        case .surf: return "冲浪喵"
        case .chat: return "话痨喵"
        case .study: return "学霸喵"
        case .create: return "画师喵"
        case .chill: return "摸鱼喵"
        }
    }

    /// What she is doing, for captions such as “监工喵 · Manus 工作中”.
    var activity: String {
        switch self {
        case .agent: return "盯着 AI 干活"
        case .surf: return "网上冲浪"
        case .chat: return "陪你聊天"
        case .study: return "认真学习"
        case .create: return "埋头创作"
        case .chill: return "快乐摸鱼"
        }
    }

    var symbol: String {
        switch self {
        case .agent: return "checklist"
        case .surf: return "safari.fill"
        case .chat: return "bubble.left.and.bubble.right.fill"
        case .study: return "graduationcap.fill"
        case .create: return "paintbrush.pointed.fill"
        case .chill: return "headphones"
        }
    }

    var line: String {
        switch self {
        case .agent: return "AI 在干活，我替你盯着进度。"
        case .surf: return "刷到什么好玩的了？给我也看看。"
        case .chat: return "有新消息吗？我帮你听着。"
        case .study: return "这一题我会！再坚持一下。"
        case .create: return "灵感来了，快画下来！"
        case .chill: return "摸会儿鱼也没关系喵～"
        }
    }
}
enum RuleSource: Equatable {
    case custom, builtIn, ai, fallback, pinned, paused
}

/// What the cat is actually doing on screen. Special poses temporarily replace the form.
enum CatPose: Hashable {
    case form(PetState)
    /// Gongzhu's plain sitting art: the desktop pet's base and the imported-cat fallback.
    case base
    case sleep, sleepy, stretch, eat

    var resource: String {
        switch self {
        case let .form(state): return state.rawValue
        case .base: return "base"
        case .sleep: return "pose-sleep"
        case .sleepy: return "pose-sleepy"
        case .stretch: return "pose-stretch"
        case .eat: return "pose-eat"
        }
    }

    /// Shown on top of imported photos, which have no special-pose animation.
    var badgeSymbol: String? {
        switch self {
        case .form, .base: return nil
        case .sleep: return "zzz"
        case .sleepy: return "battery.25percent"
        case .stretch: return "sparkles"
        case .eat: return "fork.knife"
        }
    }

    var title: String {
        switch self {
        case let .form(state): return state.shortTitle
        case .base: return "陪着你"
        case .sleep: return "打盹"
        case .sleepy: return "犯困"
        case .stretch: return "伸懒腰"
        case .eat: return "吃猫粮"
        }
    }
}

enum RuleEngine {
    static let exact: [String: PetState] = [
        // 监工喵：AI 助手
        "im.manus.desktop": .agent,
        "com.openai.chat": .agent,
        "com.anthropic.claudefordesktop": .agent,
        "com.google.GeminiMacOS": .agent,
        "com.bytedance.doubao": .agent,
        "com.bytedance.doubao.mac": .agent,
        "com.moonshot.kimi": .agent,
        "com.deepseek.chat": .agent,
        "ai.perplexity.mac": .agent,
        "com.raycast.macos": .agent,
        // 冲浪喵：浏览器与内容社区
        "com.apple.Safari": .surf,
        "com.google.Chrome": .surf,
        "company.thebrowser.Browser": .surf,
        "org.mozilla.firefox": .surf,
        "com.microsoft.edgemac": .surf,
        "com.operasoftware.Opera": .surf,
        "com.brave.Browser": .surf,
        "com.xingin.discover": .surf,
        "com.zhihu.mac": .surf,
        "com.sina.weibo": .surf,
        // 话痨喵：聊天、会议、邮件
        "com.tencent.xinWeChat": .chat,
        "com.tencent.qq": .chat,
        "com.tencent.WeWorkMac": .chat,
        "com.electron.lark": .chat,
        "com.bytedance.lark.Feishu": .chat,
        "com.tinyspeck.slackmacgap": .chat,
        "com.apple.MobileSMS": .chat,
        "com.apple.mail": .chat,
        "com.apple.FaceTime": .chat,
        "com.hnc.Discord": .chat,
        "ru.keepcoder.Telegram": .chat,
        "com.microsoft.teams2": .chat,
        "com.microsoft.Outlook": .chat,
        "us.zoom.xos": .chat,
        "com.tencent.meeting": .chat,
        "com.alibaba.DingTalkMac": .chat,
        "net.whatsapp.WhatsApp": .chat,
        // 学霸喵：文档、笔记、阅读、表格、写代码
        "com.microsoft.VSCode": .study,
        "com.microsoft.VSCodeInsiders": .study,
        "com.todesktop.230313mzl4w4u92": .study,
        "com.apple.dt.Xcode": .study,
        "com.apple.Terminal": .study,
        "com.googlecode.iterm2": .study,
        "dev.warp.Warp-Stable": .study,
        "dev.zed.Zed": .study,
        "com.sublimetext.4": .study,
        "com.github.GitHubClient": .study,
        "com.google.android.studio": .study,
        "com.apple.Preview": .study,
        "com.apple.iBooksX": .study,
        "com.apple.Notes": .study,
        "com.apple.iWork.Pages": .study,
        "com.apple.iWork.Numbers": .study,
        "com.microsoft.Word": .study,
        "com.microsoft.Excel": .study,
        "com.microsoft.Powerpoint": .study,
        "com.readdle.PDFExpert-Mac": .study,
        "com.adobe.Reader": .study,
        "com.amazon.Lassen": .study,
        "md.obsidian": .study,
        "notion.id": .study,
        "com.kingsoft.wpsoffice.mac": .study,
        // 画师喵：设计、绘画、剪辑、照片、演示
        "com.figma.Desktop": .create,
        "com.adobe.Photoshop": .create,
        "com.adobe.illustrator": .create,
        "com.adobe.PremierePro": .create,
        "com.adobe.AfterEffects": .create,
        "com.bohemiancoding.sketch3": .create,
        "com.pixelmatorteam.pixelmator.x": .create,
        "com.seriflabs.affinitydesigner2": .create,
        "com.seriflabs.affinityphoto2": .create,
        "org.blenderfoundation.blender": .create,
        "com.apple.FinalCut": .create,
        "com.apple.Photos": .create,
        "com.apple.iMovieApp": .create,
        "com.blackmagic-design.DaVinciResolve": .create,
        "com.lemon.lvpro": .create,
        "com.apple.iWork.Keynote": .create,
        "com.canva.CanvaDesktop": .create,
        // 摸鱼喵：音乐、视频、游戏
        "com.apple.Music": .chill,
        "com.spotify.client": .chill,
        "com.netease.163music": .chill,
        "com.tencent.QQMusicMac": .chill,
        "com.apple.podcasts": .chill,
        "com.apple.TV": .chill,
        "com.colliderli.iina": .chill,
        "org.videolan.vlc": .chill,
        "tv.danmaku.bilibili": .chill,
        "com.tencent.tenvideo": .chill,
        "com.youku.mac": .chill,
        "com.valvesoftware.steam": .chill,
        "com.apple.Arcade": .chill,
    ]
    /// Keyword fallback for apps whose bundle IDs vary by edition or region.
    static let keywords: [(String, PetState)] = [
        ("manus", .agent), ("chatgpt", .agent), ("openai", .agent), ("claude", .agent), ("gemini", .agent),
        ("doubao", .agent), ("豆包", .agent), ("kimi", .agent), ("deepseek", .agent), ("perplexity", .agent),
        ("chrome", .surf), ("safari", .surf), ("firefox", .surf), ("browser", .surf), ("edgemac", .surf),
        ("小红书", .surf), ("xingin", .surf), ("知乎", .surf), ("微博", .surf),
        ("wechat", .chat), ("wework", .chat), ("lark", .chat), ("feishu", .chat), ("飞书", .chat),
        ("微信", .chat), ("slack", .chat), ("discord", .chat), ("telegram", .chat), ("mail", .chat),
        ("whatsapp", .chat), ("dingtalk", .chat), ("钉钉", .chat), ("teams", .chat), ("zoom", .chat), ("meeting", .chat),
        ("jetbrains", .study), ("vscode", .study), ("cursor", .study), ("xcode", .study),
        ("terminal", .study), ("iterm", .study), ("warp", .study), ("windsurf", .study),
        ("android.studio", .study), ("sublime", .study), ("office", .study), ("microsoft.word", .study), ("excel", .study),
        ("pdf", .study), ("books", .study), ("kindle", .study), ("reader", .study),
        ("obsidian", .study), ("notion", .study), ("zotero", .study), ("marginnote", .study), ("阅读", .study), ("笔记", .study),
        ("figma", .create), ("photoshop", .create), ("illustrator", .create), ("premiere", .create),
        ("sketch", .create), ("affinity", .create), ("pixelmator", .create), ("剪映", .create), ("capcut", .create),
        ("procreate", .create), ("blender", .create), ("davinci", .create),
        ("finalcut", .create), ("canva", .create), ("lightroom", .create),
        ("spotify", .chill), ("163music", .chill), ("qqmusic", .chill), ("kugou", .chill),
        ("kuwo", .chill), ("音乐", .chill), ("music", .chill), ("bilibili", .chill), ("视频", .chill),
        ("steam", .chill), ("game", .chill), ("游戏", .chill), ("iina", .chill), ("vlc", .chill),
    ]
    static let summary: [(PetState, String)] = [
        (.agent, "Manus、ChatGPT、Claude、Gemini、豆包、Kimi"),
        (.surf, "Safari、Chrome、Arc、Firefox、Edge、小红书"),
        (.chat, "微信、QQ、企业微信、飞书、钉钉、Slack、邮件、Zoom、腾讯会议"),
        (.study, "文档、笔记、PDF、表格、VS Code、Cursor、Xcode、终端"),
        (.create, "Figma、Photoshop、剪映、Final Cut、照片、Keynote、Blender"),
        (.chill, "音乐、视频、游戏，以及访达、系统设置等其他软件"),
    ]
    static func builtIn(bundleID: String?, appName: String?) -> PetState? {
        if let bundleID, let state = exact[bundleID] { return state }
        let haystack = "\(bundleID ?? "") \(appName ?? "")".lowercased()
        for (keyword, state) in keywords where haystack.contains(keyword) {
            return state
        }
        return nil
    }

    static func resolve(bundleID: String?, appName: String?, customRules: [String: String], aiRules: [String: String] = [:]) -> (PetState, RuleSource) {
        if let bundleID, let raw = customRules[bundleID], let state = PetState(rawValue: raw) {
            return (state, .custom)
        }
        if let state = builtIn(bundleID: bundleID, appName: appName) {
            return (state, .builtIn)
        }
        if let bundleID, let raw = aiRules[bundleID], let state = PetState(rawValue: raw) {
            return (state, .ai)
        }
        return (.chill, .fallback)
    }

    /// System apps that should stay "daily" without asking Manus.
    static let neverAsk: Set<String> = [
        "com.apple.finder", "com.apple.systempreferences", "com.apple.ActivityMonitor",
        "com.apple.dock", "com.apple.loginwindow", "com.apple.Spotlight",
        "com.shane.meowisland",
    ]
}
