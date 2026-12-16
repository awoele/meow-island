import AppKit
import SwiftUI

struct CatPage: View {
    @ObservedObject var companion: CompanionStore
    @ObservedObject var pet: PetController
    @ObservedObject var notifications: NotificationWatcher
    @ObservedObject var notificationActions: NotificationActions
    @ObservedObject var brain: CatBrain
    @ObservedObject var settings: SettingsStore
    @ObservedObject var voice: VoiceController
    @ObservedObject var attention: AttentionCenter
    @ObservedObject var manus: ManusStore
    @ObservedObject var conversation: ManusConversationStore
    @ObservedObject var drafts = IslandDrafts.shared
    let scale: CGFloat
    let actions: IslandActions
    @State private var conversationOpen = false
    @State private var shareOpen = false
    @State private var sharedItems: [MirroredNotification] = []

    init(env: MeowEnv, scale: CGFloat, actions: IslandActions) {
        companion = env.companion; pet = env.pet; notifications = env.notifications
        notificationActions = env.notificationActions; brain = env.brain; settings = env.settings
        voice = env.voice; attention = env.attention
        manus = env.manus; conversation = env.manus.conversation
        self.scale = scale; self.actions = actions
    }
    private var s: CGFloat { scale }
    private var theme: Color { pet.state.theme }
    private var interactionActive: Bool { conversationOpen || shareOpen || voice.isListening || voice.isPreparing }
    private var bubble: String {
        if voice.isListening { return voice.transcript.isEmpty ? "我在听，说完再点一下麦克风。" : voice.transcript }
        if voice.isPreparing { return "等你确认系统授权，不会在后台偷偷听。" }
        if let reaction = companion.reaction { return reaction }
                if brain.chatBusy { return conversation.lastSendAcknowledged ? "原会话已收到消息，正在等待它的回复。" : "正在连接\(conversation.compactTitle)…" }
        if let error = conversation.lastError { return error }
        if brain.proposal != nil, let last = brain.visibleChat.last { return last.text }
        if let last = conversation.messages.last(where: { $0.role == "assistant" }) { return last.text }
        if let last = brain.visibleChat.last, last.fromCat, Date().timeIntervalSince(last.date) < 600 { return last.text }
        if manus.loadingCredentials { return "正在等待系统解锁你的 Manus 连接，其他功能照常。" }
        if attention.isQuiet { return "我把声音放轻一点，陪你把眼前的事做好。" }
        return companion.statusLine(for: pet.state)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7 * s) {
            HStack(spacing: 8 * s) {
                ManusTargetPicker(manus: manus, conversation: conversation, scale: s)
                Spacer(minLength: 0)
                Text("续聊，不新建").font(.system(size: 9 * s)).foregroundStyle(meowIvory.opacity(0.45))
            }
            Button { conversationOpen = true } label: {
                HStack(alignment: .top, spacing: 7 * s) {
                    Text(bubble)
                        .font(.system(size: 12.5 * s, weight: .regular))
                        .foregroundStyle(meowIvory.opacity(0.96))
                        .lineLimit(2).lineSpacing(3 * s).minimumScaleFactor(0.9)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if voice.isListening || voice.isSpeaking {
                        VoiceWaveform(level: voice.level, active: true, color: meowMint)
                            .frame(width: 28 * s, height: 21 * s)
                    } else {
                        Image(systemName: brain.chatBusy ? "sparkles" : "arrow.up.right")
                            .font(.system(size: 10 * s, weight: .medium))
                            .foregroundStyle(brain.chatBusy ? meowLilac : meowIvory.opacity(0.3))
                            .padding(.top, 3 * s)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("展开原会话的公开消息；已收到文字不代表任务已完成")
            .popover(isPresented: $conversationOpen, arrowEdge: .trailing) {
                CatConversation(brain: brain, settings: settings, voice: voice, attention: attention)
                    .preferredColorScheme(.dark)
            }

            if let proposal = brain.proposal {
                HStack(spacing: 8 * s) {
                    Button { brain.acceptProposal() } label: {
                        HStack(spacing: 6 * s) {
                            Image(systemName: proposal.symbol).font(.system(size: 11 * s, weight: .semibold))
                            Text(proposal.title).font(.system(size: 11 * s, weight: .semibold)).lineLimit(1)
                            Image(systemName: "arrow.right").font(.system(size: 9 * s, weight: .bold))
                        }
                        .foregroundStyle(meowLilac)
                        .padding(.horizontal, 10 * s).frame(height: 29 * s)
                        .background(LinearGradient(colors: [meowLilac.opacity(0.19), manusBlue.opacity(0.08)], startPoint: .leading, endPoint: .trailing), in: RoundedRectangle(cornerRadius: 9 * s))
                    }
                    .buttonStyle(PressableStyle()).help(proposal.explanation)
                    Button { brain.dismissProposal() } label: {
                        Image(systemName: "xmark").font(.system(size: 9 * s, weight: .medium)).foregroundStyle(meowIvory.opacity(0.4))
                    }.buttonStyle(.plain).help("先不执行")
                    Spacer(minLength: 0)
                }
            } else {
                HStack(spacing: 14 * s) {
                    Button { brain.sceneIdea() } label: { Label("想点办法", systemImage: "sparkles") }
                        .foregroundStyle(meowLilac).disabled(brain.chatBusy)
                        .help("把当前软件、时间和专注状态主动分享给选中的 Manus，只请它给建议")
                    Button { brain.suggestLocal("开始25分钟专注") } label: { Label("一起专注", systemImage: "timer") }
                        .foregroundStyle(meowMint)
                    Spacer(minLength: 0)
                    quietMenu
                }
                .font(.system(size: 10.5 * s, weight: .medium)).buttonStyle(.plain).frame(height: 24 * s)
            }

            notificationStrip.frame(maxHeight: .infinity, alignment: .top)

            if let error = voice.error {
                Text(error).font(.system(size: 9.5 * s)).foregroundStyle(meowAlert).lineLimit(2)
                    .help(error)
            }

            HStack(spacing: 7 * s) {
                Button {
                    if voice.isListening || voice.isPreparing { voice.stopListening() }
                    else { voice.startListening() }
                } label: {
                    Image(systemName: voice.isListening || voice.isPreparing ? "stop.fill" : "mic.fill")
                        .font(.system(size: 13 * s, weight: .semibold))
                        .foregroundStyle(voice.isListening ? Color.black : meowMint)
                        .frame(width: 30 * s, height: 30 * s)
                        .background(voice.isListening ? meowMint : meowMint.opacity(0.1), in: Circle())
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(PressableStyle())
                .help(voice.isListening ? "停止，转为可编辑草稿（不会自动发送）" : "点按说话，最长20秒，只在本机识别")
                IslandField(placeholder: manus.needsConversationChoice ? "和公主说说话…" : "继续\(conversation.compactTitle)…", text: $drafts.chat,
                            symbol: "arrow.up", tint: meowLilac, scale: s, busy: brain.chatBusy || manus.loadingCredentials, canSubmit: true) { sendDraft() }
                    .disabled(voice.isListening || voice.isPreparing)
                if voice.isSpeaking {
                    Button { voice.stopSpeaking() } label: { Image(systemName: "speaker.slash.fill").foregroundStyle(moodPink) }
                        .buttonStyle(.plain).help("停止朗读")
                }
            }
        }
        .onAppear {
            if UIReview.isEnabled && CommandLine.arguments.contains("--open-conversation") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { conversationOpen = true }
            }
        }
        .task(id: conversation.targetKey) {
            await conversation.refreshDirectory()
            await conversation.refreshMessages()
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: 12_000_000_000) } catch { return }
                if !conversation.isSending && !conversationOpen { await conversation.refreshMessages() }
            }
        }
        .onChange(of: conversation.targetKey) { _, _ in brain.dismissProposal() }
        .onChange(of: interactionActive) { _, active in actions.holdOpen(active) }
        .onDisappear { voice.cancelListening(); actions.holdOpen(false) }
        .popover(isPresented: $shareOpen, arrowEdge: .trailing) {
            NotificationShareReview(items: sharedItems, targetTitle: conversation.targetTitle) {
                shareOpen = false
                brain.summarizeNotifications(sharedItems, consent: true)
            } cancel: { shareOpen = false }
            .preferredColorScheme(.dark)
        }
    }

    private func sendDraft() {
        guard !brain.chatBusy, !manus.loadingCredentials, !drafts.chat.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        brain.send(drafts.chat); drafts.chat = ""
    }

    private var quietMenu: some View {
        Menu {
            if attention.manualQuietUntil != nil { Button("结束手动免打扰") { attention.resume() } }
            Button("安静陪伴 30 分钟") { attention.quiet(for: 30) }
            Button("安静陪伴 1 小时") { attention.quiet(for: 60) }
            Divider()
            Toggle("自动场景免打扰", isOn: $settings.sceneQuiet)
            Toggle("自动朗读 AI 回复", isOn: $settings.voiceEnabled)
            if attention.deferredCount > 0 { Text("暂存了 \(attention.deferredCount) 条提醒") }
        } label: {
            Image(systemName: attention.isQuiet ? "moon.stars.fill" : "moon")
                .foregroundStyle(attention.isQuiet ? meowLilac : meowIvory.opacity(0.5))
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .help(attention.reason ?? "安静陪伴与朗读设置")
    }

    @ViewBuilder private var notificationStrip: some View {
        if !notifications.trusted {
            Button(action: Accessibility.requestTrust) {
                Label("通知需要辅助功能权限，点此核对", systemImage: "bell.badge")
                    .font(.system(size: 10.5 * s, weight: .medium)).foregroundStyle(fishOrange)
            }.buttonStyle(.plain).frame(height: 30 * s)
        } else if !notifications.badges.isEmpty {
            HStack(alignment: .center, spacing: 6 * s) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7 * s) {
                        ForEach(notifications.badges.sorted(by: { $0.key < $1.key }), id: \.key) { name, count in
                            UnreadAppBadge(name: name, label: count, scale: s, controls: notificationActions)
                        }
                    }.padding(.vertical, 3 * s)
                }.frame(height: 57 * s)
                if !notifications.recent.isEmpty { shareButton }
            }
        } else if let item = notifications.recent.first {
            HStack(spacing: 6 * s) {
                Button { _ = notificationActions.openApp(named: item.app) } label: {
                    Label("\(item.app) · \(item.title)", systemImage: "bell")
                        .font(.system(size: 10.5 * s)).foregroundStyle(meowIvory.opacity(0.55)).lineLimit(1)
                }.buttonStyle(.plain)
                Spacer(minLength: 0); shareButton
            }.frame(height: 24 * s)
        } else {
            Text(attention.isQuiet ? "提醒收好了，消息不会被标记已读。" : "消息安静，思路可以再往前一点。")
                .font(.system(size: 10 * s)).foregroundStyle(meowIvory.opacity(0.38))
        }
    }

    private var shareButton: some View {
        Button {
            sharedItems = Array(notifications.recent.prefix(8)); shareOpen = true
        } label: {
            VStack(spacing: 4 * s) {
                Image(systemName: "text.bubble").font(.system(size: 15 * s, weight: .regular))
                Text("梳理").font(.system(size: 9 * s))
            }.foregroundStyle(manusBlue).frame(width: 30 * s, height: 44 * s)
        }.buttonStyle(PressableStyle()).help("先审阅要分享的通知，再请 AI 梳理（不会自动上传）")
    }
}

struct UnreadAppBadge: View {
    let name: String
    let label: String
    let scale: CGFloat
    @ObservedObject var controls: NotificationActions
    @State private var hovering = false
    var body: some View {
        Button { _ = controls.openApp(named: name) } label: {
            VStack(spacing: 4 * scale) {
                ZStack(alignment: .topTrailing) {
                    Group {
                        if let icon = Accessibility.icon(forAppNamed: name) {
                            Image(nsImage: icon).resizable().interpolation(.high).scaledToFit()
                        } else {
                            Image(systemName: "app.badge.fill").font(.system(size: 28 * scale)).foregroundStyle(manusBlue)
                        }
                    }
                    .frame(width: 33 * scale, height: 33 * scale)
                    .saturation(controls.isMuted(name) ? 0.35 : 1)
                    Text(label)
                        .font(.system(size: 10 * scale, weight: .bold, design: .rounded)).monospacedDigit()
                        .foregroundStyle(meowIvory).padding(.horizontal, 4 * scale)
                        .frame(minWidth: 17 * scale, minHeight: 17 * scale)
                        .background(controls.isMuted(name) ? Color.gray : meowAlert, in: Capsule())
                        .overlay(Capsule().stroke(meowCanvas, lineWidth: 1.5 * scale))
                        .fixedSize().offset(x: 8 * scale, y: -3 * scale)
                }
                HStack(spacing: 2 * scale) {
                    if controls.isMuted(name) { Image(systemName: "bell.slash.fill").font(.system(size: 7 * scale)) }
                    Text(name).font(.system(size: 9 * scale, weight: .medium)).lineLimit(1)
                }.foregroundStyle(meowIvory.opacity(hovering ? 0.85 : 0.5))
            }
            .frame(width: 52 * scale, height: 51 * scale)
            .scaleEffect(hovering ? 1.06 : 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.16), value: hovering)
        .contextMenu {
            Button("打开 \(name)") { _ = controls.openApp(named: name) }
            Divider()
            if controls.isMuted(name) { Button("恢复小岛提醒") { controls.unmute(name) } }
            Button("小岛静音 30 分钟") { controls.muteApp(name, minutes: 30) }
            Button("今天不在小岛提醒") { controls.muteForToday(name) }
            Text("不会修改系统通知或真实未读数")
        }
        .help("\(name) · \(label) 条未读；点击打开，右键静音")
        .accessibilityLabel("\(name)，\(label) 条未读；点击打开，右键可静音")
    }
}

struct CatConversation: View {
    @ObservedObject var brain: CatBrain
    @ObservedObject var settings: SettingsStore
    @ObservedObject var voice: VoiceController
    @ObservedObject var attention: AttentionCenter
    var body: some View {
        ManusThreadPanel(manus: brain.manusStore, brain: brain, settings: settings, voice: voice, attention: attention)
    }
}

struct NotificationShareReview: View {
    let items: [MirroredNotification]
    var targetTitle: String = "我的 Manus"
    let share: () -> Void
    let cancel: () -> Void
    @State private var page = 0
    private let perPage = 4
    private var pages: Int { max(1, Int(ceil(Double(items.count) / Double(perPage)))) }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "hand.raised").font(.system(size: 14, weight: .regular)).foregroundStyle(Noir.warn)
                Text("仅这一次，分享给\(targetTitle)").font(Noir.headline(1)).foregroundStyle(Noir.text).noirLines()
            }
            Text("下面 \(items.count) 条通知的应用名、标题和正文节选将用于 AI 梳理。不会自动回复、标记已读或持续分享。")
                .font(Noir.caption(1)).foregroundStyle(Noir.secondary).lineSpacing(2).noirLines(2)
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(items.dropFirst(page * perPage).prefix(perPage))) { item in
                    HStack(alignment: .top, spacing: 10) {
                        Group {
                            if let icon = Accessibility.icon(forAppNamed: item.app) { Image(nsImage: icon).resizable().interpolation(.high).scaledToFit() }
                            else { Image(systemName: "app.badge").foregroundStyle(Noir.secondary) }
                        }.frame(width: 24, height: 24)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(item.app) · \(String(item.title.prefix(100)))").font(Noir.callout(1).weight(.semibold)).foregroundStyle(Noir.text).noirLines()
                            Text(String(item.body.prefix(200))).font(Noir.caption(1)).foregroundStyle(Noir.secondary).noirLines()
                        }
                    }
                    .help("\(item.title)\n\(String(item.body.prefix(200)))")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            if pages > 1 {
                HStack(spacing: 6) {
                    NoirIconButton(symbol: "chevron.left", size: 22, glyph: 10, tint: Noir.secondary, help: "上一页") { page = max(0, page - 1) }.disabled(page == 0)
                    Text("\(page + 1) / \(pages)").font(Noir.micro(1)).monospacedDigit().foregroundStyle(Noir.tertiary)
                    NoirIconButton(symbol: "chevron.right", size: 22, glyph: 10, tint: Noir.secondary, help: "下一页") { page = min(pages - 1, page + 1) }.disabled(page >= pages - 1)
                    Spacer(minLength: 0)
                    Text("全部 \(items.count) 条都会一起分享").font(Noir.micro(1)).foregroundStyle(Noir.faint)
                }
            }
            HStack {
                Button("取消", action: cancel).buttonStyle(.plain).foregroundStyle(Noir.tertiary)
                Spacer()
                Button(action: share) {
                    Text("分享并请 AI 梳理").font(Noir.caption(1)).foregroundStyle(Noir.text)
                        .padding(.horizontal, 14).frame(height: 28).background(Capsule().fill(Noir.fillHover))
                        .overlay(Capsule().stroke(Noir.rim.opacity(0.45), lineWidth: 0.8))
                }.buttonStyle(NoirPressStyle())
            }.font(Noir.caption(1))
        }.padding(18).frame(width: 380, height: 330).background(Color.black)
    }
}

struct VoiceWaveform: View {
    let level: Double
    let active: Bool
    let color: Color
    var body: some View {
        TimelineView(.animation(minimumInterval: 0.05, paused: !active)) { context in
            HStack(spacing: 2) {
                ForEach(0..<7, id: \.self) { index in
                    let phase = context.date.timeIntervalSinceReferenceDate * 5 + Double(index) * 0.9
                    let amplitude = max(level, active ? 0.12 : 0)
                    Capsule().fill(color.opacity(0.5 + 0.5 * sin(Double(index) + 1)))
                        .frame(width: 2, height: 3 + 15 * amplitude * (0.4 + 0.6 * abs(sin(phase))))
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }.accessibilityLabel(active ? "语音处理中" : "语音未开启").allowsHitTesting(false)
    }
}
