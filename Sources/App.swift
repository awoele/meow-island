import AppKit
import Combine
import SwiftUI

@main
@MainActor
enum MeowIslandMain {
    static func main() {
        let app = NSApplication.shared
        if AppDiagnostics.launchIfRequested(app) { return }
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
        _ = delegate
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var env: MeowEnv!
    private var island: IslandWindowController!
    private var hotkeyWatch: AnyCancellable?
    private func installHotKey() {
        guard !UIReview.isEnabled, let island = island else { return }
        let settings = island.settingsStore
        settings.hotkeyProblem = GlobalHotKey.install(settings.hotkeyRaw) { [weak island] in
            MainActor.assumeIsolated { island?.summon() }
        }
    }
    private var statusMenu: StatusMenuController!
    private var settingsWindow: SettingsWindowController!
    private var sceneTimer: Timer?
    private var lastQuietState = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        installMainMenu()
        let settings = SettingsStore()
        let assets = AssetStore()
        let pet = PetController(settings: settings)
        let companion = CompanionStore(settings: settings)
        let system = SystemMonitor()
        let media = MediaMonitor()
        let calendar = CalendarStore(settings: settings)
        let notifications = NotificationWatcher(settings: settings)
        let tools = ToolsStore(settings: settings)
        let manus = ManusStore(settings: settings)
        let brain = CatBrain(manus: manus, settings: settings, assets: assets)
        let voice = VoiceController()
        let attention = AttentionCenter()
        let notificationActions = NotificationActions()
        let deliveries = DeliveryStore()
        let activity = ActivityCenter(settings: settings, pet: pet, companion: companion, system: system, media: media, calendar: calendar, manus: manus)
        env = MeowEnv(settings: settings, assets: assets, pet: pet, companion: companion, system: system, media: media, calendar: calendar,
                      notifications: notifications, tools: tools, manus: manus, brain: brain, activity: activity,
                      voice: voice, attention: attention, notificationActions: notificationActions, deliveries: deliveries)

        settingsWindow = SettingsWindowController(env: env)
        island = IslandWindowController(env: env) { [weak self] in self?.settingsWindow.show() }
        settingsWindow.onVisibilityChanged = { [weak self] visible in self?.island.setSettingsVisible(visible) }
        statusMenu = StatusMenuController(settings: settings, pet: pet) { [weak self] in self?.settingsWindow.show() }
        wire()
        installHotKey()
        hotkeyWatch = settings.$hotkeyRaw.dropFirst().removeDuplicates().sink { [weak self] _ in
            DispatchQueue.main.async { self?.installHotKey() }
        }

        let arguments = CommandLine.arguments
        if arguments.contains("--open-settings") { settingsWindow.show() }
        island.applyDebugArguments(arguments)
        if arguments.contains("--expanded") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                MainActor.assumeIsolated { self?.island.setExpanded(true, sticky: true) }
            }
        }
    }

    private func wire() {
        let env = self.env!
        let toast: (IslandToast) -> Void = { [weak self] item in self?.island.showToast(item) }

        env.companion.onToast = toast
        env.manus.onToast = toast
        env.brain.onToast = toast
        env.activity.onPoseToast = toast

        // Manus credits are Gongzhu's food: she eats as soon as they come in.
        env.manus.onCredits = { credits in env.companion.addCredits(credits) }
        env.companion.onEat = { env.activity.play(.eat, for: 5) }
        env.companion.aiLine = { env.brain.nextLine() }

        env.system.onEvent = { event in env.activity.handle(event) }

        env.media.onTrackChange = { [weak self] now in
            guard now.playing else { return }
            self?.island.showToast(IslandToast(symbol: "music.note", text: now.title, state: .chill, duration: 3.2, priority: 0, kind: "music",
                                               icon: env.media.artwork, body: now.artist.isEmpty ? nil : now.artist))
        }

        env.notifications.onNotification = { [weak self] item in
            guard env.settings.notificationsMirror, !env.notificationActions.isMuted(item.app) else { return }
            self?.island.showToast(IslandToast(symbol: "bell.fill", text: item.title.isEmpty ? item.app : "\(item.app) · \(item.title)", state: .chat,
                                               duration: 5, priority: 2, kind: "notification-\(item.id)", icon: item.icon, body: item.body.isEmpty ? nil : item.body, sourceApp: item.app))
        }
        env.notifications.onBadge = { [weak self] app, label in
            guard env.settings.dockBadges, !env.notificationActions.isMuted(app) else { return }
            self?.island.showToast(IslandToast(symbol: "app.badge.fill", text: "\(app) 有 \(label) 条未读", state: .chat, duration: 3, priority: 1,
                                               kind: "badge-\(app)-\(label)", icon: Accessibility.icon(forAppNamed: app), sourceApp: app))
        }

        env.calendar.onSoon = { [weak self] meeting in
            let minutes = max(0, Int((meeting.start.timeIntervalSinceNow / 60).rounded(.up)))
            self?.island.showToast(IslandToast(symbol: "calendar", text: minutes == 0 ? "「\(meeting.title)」开始啦" : "\(minutes) 分钟后：\(meeting.title)",
                                               state: nil, duration: 8, priority: 3, url: meeting.url, kind: "meeting", tint: meowAlert,
                                               body: meeting.url != nil ? "点一下直接加入会议" : meeting.location))
        }

        env.tools.onShelfAdd = { [weak self] count in
            self?.island.showToast(IslandToast(symbol: "tray.and.arrow.down.fill", text: "\(env.settings.displayName)接住了 \(count) 个文件，放进暂存托盘啦", state: nil,
                                               duration: 2.8, kind: "shelf", tint: fishOrange))
        }

        // Unknown apps get classified once by Manus, then remembered as a rule.
        env.pet.onUnknownApp = { bundleID, name in env.brain.classify(bundleID: bundleID, name: name) }
        env.brain.onRuleLearned = { bundleID, name, state in
            env.settings.aiRuleNames[bundleID] = name
            env.settings.aiRules[bundleID] = state.rawValue
        }

        env.brain.contextProvider = {
            var title: String?
            if env.settings.windowTitles, let app = NSWorkspace.shared.frontmostApplication {
                title = Accessibility.focusedWindowTitle(pid: app.processIdentifier)
            }
            let music = env.media.isPlaying ? env.media.now.map { "\($0.title) - \($0.artist)" } : nil
            let battery = env.system.battery.present ? "电量 \(env.system.battery.level)%\(env.system.battery.pluggedIn ? "，在充电" : "")" : nil
            return CatContext(state: env.pet.state, app: env.pet.appName, windowTitle: title, creditsToday: env.companion.creditsToday, kibbleToday: env.companion.kibbleToday,
                              focusing: env.companion.isFocusing, music: music, battery: battery, manusBusy: !env.manus.running.isEmpty)
        }

        env.brain.diaryFacts = {
            let c = env.companion
            var lines = ["一起度过 \(CompanionStore.duration(c.todayTotal))"]
            for state in PetState.allCases where c.seconds(for: state) >= 60 {
                lines.append("\(state.shortTitle)形态 \(CompanionStore.duration(c.seconds(for: state)))")
            }
            lines.append("完成番茄 \(c.focusDoneToday) 个，专注 \(CompanionStore.duration(c.focusSecondsToday))")
            lines.append("Manus 用了 \(c.creditsToday) 积分，公主吃了 \(c.kibbleToday) 份猫粮")
            lines.append("收到通知 \(env.notifications.recent.count) 条，暂存文件 \(env.tools.shelf.count) 个，待办未完成 \(env.tools.openTodos) 个")
            if !env.calendar.today.isEmpty { lines.append("今天还有 \(env.calendar.today.count) 个日程") }
            return lines.joined(separator: "\n")
        }

        env.activity.quietProvider = { env.attention.isQuiet }
        env.activity.voiceProvider = { (env.voice.isListening, env.voice.isSpeaking) }
        env.activity.thinkingProvider = { env.brain.chatBusy }
        env.brain.onSpeech = { text in
            guard env.attention.allowsSpeech else { return }
            env.voice.speak(String(text.prefix(260)))
        }
        env.brain.onExpression = { [weak self] expression in
            self?.island.model.burstSymbol = expression.symbol
            self?.island.model.pokeTick += 1
            env.activity.play(expression == .sleepy ? .sleepy : .stretch, for: 2.4)
        }
        env.brain.onAction = { [weak self] proposal in self?.perform(proposal) ?? "动作没有完成，请再试一次。" }
        env.voice.onTranscript = { [weak self] text in
            IslandDrafts.shared.chat = text
            self?.island.model.page = .cat
            self?.island.setExpanded(true)
        }
        env.manus.onTaskFinished = { task in
            env.deliveries.receive(task, api: env.manus.api)
            DesktopPetController.shared.cheer("Manus 完成啦！")
        }
        env.deliveries.onReady = { [weak self] delivery in
            env.manus.markDelivered(delivery.taskID)
            env.activity.play(.stretch, for: 4)
            self?.island.model.burstSymbol = "envelope.open.fill"
            self?.island.model.pokeTick += 1
            self?.island.showToast(IslandToast(symbol: "envelope.open.fill", text: "\(env.settings.displayName)递来成果：\(delivery.title)", state: .agent,
                                               duration: 7, priority: 2, url: delivery.taskURL, kind: "delivery-\(delivery.taskID)", tint: meowLilac,
                                               body: delivery.summary, sourceApp: "Manus"))
        }
        refreshAttention()
        if !UIReview.isEnabled {
            sceneTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshAttention() }
            }
            sceneTimer?.tolerance = 0.2
        }

        if env.settings.manusConnected {
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
                MainActor.assumeIsolated { env.brain.refillLines(force: false) }
            }
        }
    }

    private func refreshAttention() {
        guard !UIReview.isEnabled else { return }
        let wasQuiet = lastQuietState
        env.notificationActions.refresh()
        let meeting = env.calendar.next.map { $0.start <= Date() && $0.end > Date() } ?? false
        env.attention.update(focusing: env.settings.sceneQuiet && env.companion.isFocusing,
                             inMeeting: env.settings.sceneQuiet && meeting,
                             frontmost: env.settings.sceneQuiet ? NSWorkspace.shared.frontmostApplication : nil)
        lastQuietState = env.attention.isQuiet
        if !wasQuiet && env.attention.isQuiet {
            env.voice.stopSpeaking()
            island.quietBegan()
        } else if wasQuiet && !env.attention.isQuiet, let digest = env.attention.takeDigest() {
            island.showToast(IslandToast(symbol: "tray.full.fill", text: digest, state: .chat, duration: 5, kind: "quiet-digest", tint: meowMint))
        }
    }

    private func perform(_ proposal: CatProposal) -> String {
        switch proposal.kind {
        case .focus:
            guard env.companion.focus == .idle else { return "你已有一个专注计时，我没有覆盖它。可以去专注页暂停或结束。" }
            env.companion.focusMinutes = proposal.minutes
            env.companion.toggleFocus()
            refreshAttention()
            return "开始 \(proposal.minutes) 分钟专注。我会安静陪你，结束再叫你。"
        case .quiet:
            env.attention.quiet(for: proposal.minutes)
            island.quietBegan()
            return "好，接下来 \(proposal.minutes) 分钟我轻一点。消息还在，稍后再一起看。"
        case .resumeQuiet:
            env.attention.resume()
            refreshAttention()
            if env.attention.isQuiet { return "手动免打扰已结束；当前仍在\(env.attention.reason ?? "安静场景")，自动规则继续生效。" }
            return "普通提醒恢复了，我还在这里。"
        case .todo:
            env.tools.addTodo(proposal.argument)
            return "已加入本机待办：\(String(proposal.argument.prefix(80)))。"
        case .note:
            env.tools.note = String((env.tools.note.isEmpty ? proposal.argument : env.tools.note + "\n" + proposal.argument).prefix(20000))
            return "已经保存到本机速记，可以在工具页继续编辑。"
        case .openApp:
            return env.notificationActions.openApp(named: proposal.argument) ? "正在打开 \(proposal.argument)。" : "没找到这个已安装的软件，我没有运行其他命令。"
        case .music:
            guard env.media.now != nil else { return "先在音乐或 Spotify 中播放一首歌，我才能接着控制它喵。" }
            if proposal.argument == "pause" && !env.media.isPlaying { return "音乐已经暂停了。" }
            if proposal.argument == "play" && env.media.isPlaying { return "音乐正在播放呢。" }
            env.media.togglePlay()
            return "已向当前播放器发送播放控制。"
        case .nextTrack:
            guard env.media.now != nil else { return "还没有检测到支持的播放器。" }
            env.media.next()
            return "已向当前播放器发送下一首指令。"
        case .task:
            IslandDrafts.shared.ask = proposal.argument
            island.model.page = .manus
            return "我把完整请求放进 Manus 草稿了。核对后再点发送，这一步还没有创建任务。"
        case .remember:
            let existing = env.settings.aiMemory.split(separator: "\n").map(String.init)
            if !existing.contains(proposal.argument) { env.settings.aiMemory = (existing + [proposal.argument]).suffix(12).joined(separator: "\n") }
            return "这个偏好记在本机了，可以在设置的 AI 记忆里修改或删除。"
        case .none: return "我在这里，等你决定。"
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        island?.stop()
        DesktopPetController.shared.stop()
        sceneTimer?.invalidate()
        env.voice.cancelListening()
        env.voice.stopSpeaking()
        env.companion.save()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        settingsWindow.show()
        return true
    }

    private func installMainMenu() {
        let mainMenu = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu(title: "喵岛")
        appMenu.addItem(withTitle: "关于喵岛", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "退出喵岛", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)

        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "重做", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu
        mainMenu.addItem(editItem)

        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: "窗口")
        windowMenu.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowItem.submenu = windowMenu
        mainMenu.addItem(windowItem)

        NSApp.mainMenu = mainMenu
    }
}
