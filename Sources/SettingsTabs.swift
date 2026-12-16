import AppKit
import SwiftUI

struct RemindersTab: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var notifications: NotificationWatcher
    @ObservedObject var calendar: CalendarStore
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            NoirSettingsSection(title: "通知") {
                HStack {
                    Label(notifications.trusted ? "已允许辅助功能" : "尚未允许辅助功能", systemImage: notifications.trusted ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(notifications.trusted ? Noir.secondary : Noir.rim)
                    Spacer()
                    if !notifications.trusted { Button("去允许…") { Accessibility.requestTrust() } }
                }
                Toggle("在小岛里显示通知横幅的简短提醒", isOn: $settings.notificationsMirror)
                Toggle("Dock 未读角标增加时提醒", isOn: $settings.dockBadges)
                NoirSettingsNote(text: "仅在本机读取已弹出的横幅与 Dock 角标，不保存原文；重建后可能需重新授权。", full: "macOS 不允许第三方读取通知数据库。喵岛通过辅助功能读取屏幕上已经弹出的通知横幅和 Dock 角标，只在本机显示，不保存原文。每次重新构建应用后，可能需要在系统设置里重新勾选喵岛。")
            }
            HStack(alignment: .top, spacing: 12) {
                NoirSettingsSection(title: "系统反馈") {
                    Toggle("电池与充电提示", isOn: $settings.batteryHUD)
                    Toggle("插电打盹、低电量犯困、充满伸懒腰", isOn: $settings.chargingPoses)
                        .help("插电打盹、低电量犯困、充满伸懒腰")
                    Toggle("音量变化提示", isOn: $settings.volumeHUD)
                    Toggle("耳机连接与声音输出切换提示", isOn: $settings.deviceHUD)
                        .help("耳机连接与声音输出切换提示")
                    NoirSettingsNote(text: "这些都不需要额外权限。")
                }
                NoirSettingsSection(title: "公主") {
                    Toggle("切换形态时弹出小提示", isOn: $settings.stateToasts)
                    Toggle("连续忙碌一小时提醒休息", isOn: $settings.restReminder)
                    Toggle("小猫偶尔主动说话", isOn: $settings.chatter)
                    NoirSettingsNote(text: "重要提醒优先；展开时暂存，收起后依次弹出。", lines: 2, full: "多条提醒同时到来时会按重要程度排队：Manus 等你确认和会议最优先，音量等即时反馈会直接替换。展开面板时提醒会先攒着，收起后再依次弹出。")
                }
            }
            NoirSettingsSection(title: "日程") {
                HStack {
                    Toggle("会议前提醒并显示今天的日程", isOn: $settings.calendarEnabled)
                    if settings.calendarEnabled && !calendar.authorized {
                        Button("允许读取日历…") { calendar.requestAccess() }
                    }
                }
                NoirSettingsNote(text: "提前 15 分钟倒计时、5 分钟提醒；日程中的视频会议链接可一键加入。", full: "会议开始前 15 分钟右翼会出现倒计时，开始前 5 分钟弹出提醒；日程里有视频会议链接时，点一下就能加入。")
            }
        }.lineLimit(1).truncationMode(.tail)
    }
}

struct ToolsSettingsTab: View {
    @ObservedObject var settings: SettingsStore
    @State private var launcherPage = 0
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            NoirSettingsSection(title: "剪贴板") {
                Toggle("记录剪贴板历史（最近 30 条文字）", isOn: $settings.clipboardHistory)
                NoirSettingsNote(text: "仅本机保存文字；跳过密码管理器标记为隐私的内容。", full: "只记录文字，只保存在本机。1Password 等密码管理器标记为隐私的内容会被跳过。")
            }
            NoirSettingsSection(title: "音乐") {
                Toggle("在刘海下方显示滚动歌词", isOn: $settings.lyricsInIsland)
                NoirSettingsNote(text: "支持 Spotify 与 Apple 音乐；通过 LRCLIB 查询歌词，首次读取需系统授权。", full: "支持 Spotify 和 Apple 音乐。第一次读取时 macOS 会询问是否允许喵岛控制这些播放器。歌词来自公开歌词库 LRCLIB，只发送歌名、歌手和时长用于查询。")
            }
            NoirSettingsSection(title: "快捷启动") {
                if settings.launcherApps.isEmpty {
                    NoirSettingsNote(text: "还没有快捷启动软件，点击下方添加。")
                }
                VStack(spacing: 4) {
                    ForEach(noirSettingsPage(settings.launcherApps, page: launcherPage, size: 4), id: \.self) { path in
                        HStack(spacing: 10) {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().frame(width: 22, height: 22)
                            Text(FileManager.default.displayName(atPath: path).replacingOccurrences(of: ".app", with: ""))
                                .font(Noir.callout(1)).lineLimit(1).truncationMode(.tail).help(path)
                            Spacer(minLength: 4)
                            NoirIconButton(symbol: "minus.circle", size: 26, glyph: 13, tint: Noir.alert, help: "移除快捷启动软件") {
                                settings.launcherApps.removeAll { $0 == path }
                            }
                        }.frame(height: 28)
                    }
                }
                HStack(spacing: 16) {
                    Button("添加软件…") { addApps() }
                    NoirSettingsPager(page: $launcherPage, count: settings.launcherApps.count, size: 4)
                }
                NoirSettingsNote(text: "最多显示 12 个，出现在小岛「工具 > 启动」里。")
            }
        }
    }
    private func addApps() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        guard panel.runModal() == .OK else { return }
        for url in panel.urls where !settings.launcherApps.contains(url.path) { settings.launcherApps.append(url.path) }
        if settings.launcherApps.count > 12 { settings.launcherApps = Array(settings.launcherApps.prefix(12)) }
    }
}

struct ManusTab: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var manus: ManusStore
    @ObservedObject var companion: CompanionStore
    @ObservedObject var brain: CatBrain
    @ObservedObject var draft = FormDraft.shared
    @State private var aiPanel = 0
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            connectionSection
            NoirSettingsSection(title: "任务与猫粮") {
                Toggle("在小岛里盯着 Manus 任务（运行中、等你确认、完成）", isOn: $settings.manusWatcher)
                    .lineLimit(1).truncationMode(.tail)
                Stepper(value: $settings.kibbleRate, in: 10...500, step: 10) { Text("每 \(settings.kibbleRate) 积分 = 1 份猫粮") }
                HStack {
                    Text("今天").foregroundStyle(Noir.secondary)
                    Spacer(minLength: 4)
                    Text("Manus 用了 \(companion.creditsToday) 积分，\(settings.displayName)吃了 \(companion.kibbleToday) 份")
                        .lineLimit(1).truncationMode(.tail)
                        .help("Manus 用了 \(companion.creditsToday) 积分，\(settings.displayName)吃了 \(companion.kibbleToday) 份")
                }.font(Noir.callout(1))
                LabeledContent("累计", value: "\(companion.kibble) 份猫粮").font(Noir.callout(1))
                NoirSettingsNote(text: "积分自动折算猫粮并播放吃粮动作；不再有心情、饱腹衰减或催喂提醒。", full: "Manus 每用掉一些积分，\(settings.displayName)就会自动播放吃粮动作并记下份数。不再有心情、饱腹衰减或催喂提醒；喵岛自己的 AI 小任务用掉的积分同样算数。")
            }
            NoirSettingsSection(title: "AI 公主") {
                HStack(spacing: 4) {
                    NoirChip(title: "功能", selected: aiPanel == 0, scale: 1) { aiPanel = 0 }
                    NoirChip(title: "记住的偏好", selected: aiPanel == 1, scale: 1) { aiPanel = 1 }
                        .help("你明确希望公主记住的偏好")
                    NoirChip(title: "公主的性格", selected: aiPanel == 2, scale: 1) { aiPanel = 2 }
                    Spacer(minLength: 0)
                }
                aiPanelContent.frame(height: 104, alignment: .top)
                HStack {
                    Button("现在刷新一批台词") { brain.refillLines(force: true) }.disabled(!settings.manusConnected || brain.linesBusy)
                    Button("打开日记文件夹") { brain.openDiaryFolder() }
                    Spacer(minLength: 0)
                }
                NoirSettingsNote(text: "台词至少间隔半小时并跨重启缓存；文字工具、日记和形态生成使用你的 Manus 账户。", full: "台词自动请求间隔至少半小时，缓存跨重启保留；普通消息续接原会话，保留原 Agent 的配置；“一起专注”等按钮是喵岛本机快捷建议，确认后才执行。文字工具（把文字拖到小岛上：翻译、解释报错、摘要、润色）、日记和新形态都通过你的 Manus 账户完成。窗口标题默认不发送。")
            }
        }
    }

    private var connectionSection: some View {
        NoirSettingsSection(title: "连接") {
            if manus.loadingCredentials {
                Label("正在等待钥匙串连接，其他设置仍可使用", systemImage: "lock.open")
                    .font(Noir.callout(1)).lineLimit(1).truncationMode(.tail)
                NoirSettingsMessage(text: "如果系统弹出喵岛读取密钥的授权框，请自行确认。窗口不会再为此卡住。")
            } else if settings.manusConnected {
                HStack(spacing: 10) {
                    Label("已连接 Manus", systemImage: "checkmark.seal.fill").foregroundStyle(Noir.rim)
                    if let balance = manus.balance { Text("· 可用积分 \(balance)").foregroundStyle(Noir.secondary).lineLimit(1).truncationMode(.tail) }
                    Spacer(minLength: 4)
                    Button("立即同步") { manus.refreshNow() }
                    Button("断开", role: .destructive) {
                        Task {
                            do { try await settings.saveManusKey(nil); manus.stop() }
                            catch { draft.keyMessage = error.localizedDescription }
                        }
                    }.foregroundStyle(Noir.alert)
                }
                if let error = manus.lastError { NoirSettingsMessage(text: error, color: Noir.alert) }
            } else {
                SecureField("Manus API 密钥", text: $draft.key)
                HStack {
                    Button(draft.verifying ? "正在验证…" : "连接") { connect() }.disabled(draft.key.isEmpty || draft.verifying)
                    Button("获取密钥") { NSWorkspace.shared.open(URL(string: "https://manus.im/app?show_settings=integrations&app_name=api")!) }
                    if let message = draft.keyMessage { NoirSettingsMessage(text: message) }
                    Spacer(minLength: 0)
                }
            }
            NoirSettingsNote(text: "密钥存于系统钥匙串；续接你的 Agent 或原会话，仅明确选择「独立任务」才新建。", full: "密钥保存在 macOS 钥匙串里。喵岛用它同步你有权访问的任务、续接个人 Agent 或选中的原会话。只有明确选择“独立任务”才创建普通任务；内部台词/文本工具复用一个隐藏伴随线程。")
        }
    }

    @ViewBuilder private var aiPanelContent: some View {
        switch aiPanel {
        case 1:
            VStack(alignment: .leading, spacing: 5) {
                NoirSettingsPagedEditor(text: $settings.aiMemory).id("memory")
                    .accessibilityLabel("你明确希望公主记住的偏好")
                NoirSettingsNote(text: "只写非敏感偏好，可编辑或清空；仅内部台词使用，不自动附加到个人 Agent。", full: "只写非敏感偏好，随时可编辑或清空；不会自动从通知提取。仅供公主内部台词使用；普通个人 Agent 对话不会自动附加这些偏好。")
            }
        case 2:
            NoirSettingsPagedEditor(text: $settings.personality).id("personality").accessibilityLabel("公主的性格")
        default:
            VStack(alignment: .leading, spacing: 6) {
                Toggle("用 AI 写更贴合场景的台词", isOn: $settings.aiLines)
                Toggle("遇到不认识的软件，让 Manus 判断形态并记住", isOn: $settings.aiClassify)
                Toggle("每天晚上 9 点写一篇公主日记", isOn: $settings.aiDiary)
                Toggle("把当前窗口标题告诉 AI（台词会更具体）", isOn: $settings.windowTitles)
            }.lineLimit(1).truncationMode(.tail)
        }
    }

    private func connect() {
        let key = draft.key.trimmingCharacters(in: .whitespacesAndNewlines)
        draft.verifying = true
        draft.keyMessage = nil
        Task {
            do {
                let name = try await ManusStore.verify(key)
                try await settings.saveManusKey(key)
                manus.reloadCredentials()
                draft.key = ""
                draft.keyMessage = "已连接：\(name)"
            } catch { draft.keyMessage = error.localizedDescription }
            draft.verifying = false
        }
    }
}
