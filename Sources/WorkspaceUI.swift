import AppKit
import SwiftUI

@MainActor extension ManusConversationStore {
    var compactTitle: String { targetID == "agent-default-main_task" ? "我的 Manus" : targetTitle }
}

struct ManusTargetPicker: View {
    @ObservedObject var manus: ManusStore
    @ObservedObject var conversation: ManusConversationStore
    let scale: CGFloat
    var body: some View {
        Menu {
            Button { conversation.chooseDefault() } label: {
                Label(manus.defaultMainAvailable == false ? "默认个人主会话 · 当前不可读" : "我的 Manus · 默认个人会话", systemImage: conversation.targetID == "agent-default-main_task" ? "checkmark" : "person.crop.circle")
            }
            .disabled(manus.defaultMainAvailable == false)
            if !conversation.agents.isEmpty {
                Divider()
                ForEach(conversation.agents) { item in
                    Button { conversation.chooseAgent(item) } label: {
                        Label(item.name, systemImage: conversation.targetID == item.taskID ? "checkmark" : "person.crop.circle")
                    }
                }
            }
            if !manus.visibleTasks.isEmpty {
                Divider()
                Text("继续最近的原任务")
                ForEach(manus.visibleTasks.prefix(12)) { task in
                    Button { conversation.chooseTask(task) } label: {
                        Label(String(task.title.prefix(32)), systemImage: conversation.targetID == task.id ? "checkmark" : "bubble.left.and.bubble.right")
                    }
                }
            }
            Divider()
            Button("刷新个人 Agent 与会话") { Task { await manus.refreshConversationTargets() } }
        } label: {
            HStack(spacing: 6 * scale) {
                Image(systemName: "person.crop.circle").font(.system(size: 12 * scale, weight: .medium))
                Text(manus.needsConversationChoice ? "喵岛会话" : conversation.compactTitle).font(.system(size: 10.5 * scale, weight: .medium)).lineLimit(1)
            }
            .foregroundStyle(meowIvory.opacity(0.85))
            .padding(.horizontal, 8 * scale).frame(height: 25 * scale)
            .background(meowRaised, in: RoundedRectangle(cornerRadius: 7 * scale))
            .overlay { RoundedRectangle(cornerRadius: 7 * scale).stroke(meowLine, lineWidth: 0.5) }
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 7 * scale).padding(.vertical, 2 * scale)
        .background(meowRaised.opacity(0.7), in: RoundedRectangle(cornerRadius: 7 * scale))
        .accessibilityLabel("目标会话：\(conversation.targetTitle)")
        .disabled(conversation.isSending || manus.loadingCredentials)
        .help("选择消息发给谁。默认续接你的个人 Agent；也可继续已有任务。不会覆盖原会话的连接器、性格或思考档位。")
    }
}

struct VoiceDraftButton: View {
    @ObservedObject var voice: VoiceController
    var scale: CGFloat = 1
    var body: some View {
        Button {
            if voice.isListening || voice.isPreparing { voice.stopListening() }
            else { voice.startListening() }
        } label: {
            Image(systemName: voice.isListening || voice.isPreparing ? "stop.fill" : "mic.fill")
                .font(.system(size: 13 * scale, weight: .medium))
                .foregroundStyle(voice.isListening ? meowCanvas : meowMint)
                .frame(width: 31 * scale, height: 33 * scale)
                .background(voice.isListening ? meowMint : meowRaised, in: RoundedRectangle(cornerRadius: 9 * scale))
                .overlay { RoundedRectangle(cornerRadius: 9 * scale).stroke(voice.isListening ? meowMint : meowLine, lineWidth: 0.5) }
                .contentTransition(.symbolEffect(.replace))
        }.buttonStyle(PressableStyle())
        .help(voice.isListening ? "停止并保留草稿，不会自动发送" : "本机中文语音输入，最长20秒；先审阅草稿，再发给所选会话")
        .accessibilityLabel(voice.isListening ? "停止语音输入" : "语音输入")
    }
}

struct ManusThreadPanel: View {
    @ObservedObject var manus: ManusStore
    @ObservedObject var conversation: ManusConversationStore
    @ObservedObject var brain: CatBrain
    @ObservedObject var settings: SettingsStore
    @ObservedObject var voice: VoiceController
    @ObservedObject var attention: AttentionCenter
    @ObservedObject private var drafts = IslandDrafts.shared
    /// Pages counted back from the newest messages; nothing scrolls.
    @State private var pageBack = 0
    @FocusState private var inputFocused: Bool
    private let perPage = 3
    init(manus: ManusStore, brain: CatBrain, settings: SettingsStore, voice: VoiceController, attention: AttentionCenter) {
        self.manus = manus; conversation = manus.conversation; self.brain = brain
        self.settings = settings; self.voice = voice; self.attention = attention
    }
    private var pageCount: Int { max(1, Int(ceil(Double(conversation.messages.count) / Double(perPage)))) }
    private var visible: ArraySlice<ManusConversationEntry> {
        let all = conversation.messages
        let end = max(0, all.count - min(pageBack, pageCount - 1) * perPage)
        return all[max(0, end - perPage)..<end]
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "sparkles").font(.system(size: 14, weight: .regular)).foregroundStyle(Noir.text)
                ManusTargetPicker(manus: manus, conversation: conversation, scale: 1)
                Spacer(minLength: 0)
                if let url = conversation.taskURL {
                    NoirIconButton(symbol: "safari", size: 26, glyph: 12, tint: Noir.secondary, help: "打开同一个 Manus 原会话") { NSWorkspace.shared.open(url) }
                }
                NoirIconButton(symbol: "arrow.clockwise", size: 26, glyph: 12, tint: Noir.secondary, help: "同步原会话公开消息") { Task { await conversation.refreshMessages() } }
                    .disabled(conversation.isSending)
            }
            HStack(spacing: 6) {
                Circle().fill(manus.connected ? Noir.ok : Noir.warn).frame(width: 5, height: 5)
                Text(manus.loadingCredentials ? "等待系统钥匙串授权 · 界面仍可使用" : conversation.status ?? (manus.needsConversationChoice ? "首次发送会建立一个喵岛会话，之后一直续接" : "续接当前会话，不会为每句话创建任务"))
                    .noirLines()
            }.font(Noir.micro(1)).foregroundStyle(Noir.tertiary)

            VStack(alignment: .leading, spacing: 14) {
                if conversation.messages.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(conversation.isRefreshing ? "正在同步原会话…" : "你的 Manus，还是你熟悉的那个。").font(Noir.headline(1)).foregroundStyle(Noir.text).noirLines()
                        Text("在这里继续原来的话题，或切换到一个已有任务。消息使用原会话的 Agent 配置，不附加猫咪角色提示词。")
                            .font(Noir.callout(1)).foregroundStyle(Noir.secondary).lineSpacing(3).noirLines(3)
                    }
                }
                ForEach(visible) { entry in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(entry.role == "user" ? "你" : entry.role == "error" ? "会话提示" : conversation.targetTitle)
                                .font(Noir.micro(1))
                                .foregroundStyle(entry.role == "user" ? Noir.tertiary : entry.role == "error" ? Noir.alert : Noir.rimSoft)
                                .noirLines()
                            Spacer(minLength: 0)
                            Text(entry.date, style: .time).font(Noir.micro(1)).foregroundStyle(Noir.faint)
                        }
                        Text(entry.text).font(Noir.callout(1)).lineSpacing(3)
                            .foregroundStyle(entry.role == "user" ? Noir.secondary : Noir.text)
                            .noirLines(entry.role == "user" ? 2 : 4)
                            .help(entry.text)
                            .contextMenu { Button("复制全文") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(entry.text, forType: .string) } }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                if brain.chatBusy || conversation.isSending {
                    HStack(spacing: 7) {
                        ProgressView().controlSize(.mini)
                        Text(conversation.lastSendAcknowledged ? "原会话已收到，等待答复…" : "正在连接所选原会话…").font(Noir.caption(1)).foregroundStyle(Noir.rimSoft).noirLines()
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .clipped()

            if pageCount > 1 {
                HStack(spacing: 6) {
                    NoirIconButton(symbol: "chevron.up", size: 22, glyph: 10, tint: Noir.secondary, help: "较早的消息") { pageBack = min(pageCount - 1, pageBack + 1) }
                        .disabled(pageBack >= pageCount - 1)
                    Text("\(pageCount - pageBack) / \(pageCount)").font(Noir.micro(1)).monospacedDigit().foregroundStyle(Noir.tertiary)
                    NoirIconButton(symbol: "chevron.down", size: 22, glyph: 10, tint: Noir.secondary, help: "较新的消息") { pageBack = max(0, pageBack - 1) }
                        .disabled(pageBack == 0)
                    Spacer(minLength: 0)
                    Text("悬停查看全文 · 右键复制").font(Noir.micro(1)).foregroundStyle(Noir.faint)
                }
            }
            if let error = conversation.lastError {
                Text(error).font(Noir.caption(1)).foregroundStyle(Noir.warn).noirLines(2).help(error)
            }
            if let proposal = brain.proposal {
                HStack(spacing: 10) {
                    Image(systemName: "pawprint.fill").font(.system(size: 10)).foregroundStyle(Noir.tertiary)
                    Button(proposal.title) { brain.acceptProposal() }.foregroundStyle(Noir.rimSoft)
                    Button("先不做") { brain.dismissProposal() }.foregroundStyle(Noir.tertiary)
                    Spacer(minLength: 0)
                }.font(Noir.caption(1)).buttonStyle(.plain)
            }
            HStack(spacing: 8) {
                NoirIconButton(symbol: voice.isListening || voice.isPreparing ? "stop.fill" : "mic", size: 30, glyph: 14,
                               tint: voice.isListening ? Noir.rimSoft : Noir.text, active: voice.isListening,
                               help: voice.isListening ? "停止，转为可编辑草稿" : "点按说话，只在本机识别") {
                    if voice.isListening || voice.isPreparing { voice.stopListening() } else { voice.startListening() }
                }
                TextField(manus.needsConversationChoice ? "和公主说说话…" : "继续\(conversation.compactTitle)…", text: $drafts.chat)
                    .textFieldStyle(.plain).font(Noir.body(1)).foregroundStyle(Noir.text)
                    .focused($inputFocused).onSubmit { submit() }
                    .disabled(voice.isListening || voice.isPreparing)
                if brain.chatBusy || manus.loadingCredentials {
                    ProgressView().controlSize(.small).frame(width: 30, height: 30)
                } else {
                    NoirIconButton(symbol: "paperplane.fill", size: 30, glyph: 13, tint: drafts.chat.isEmpty ? Noir.faint : Noir.text, help: "发送，续聊不新建任务") { submit() }
                        .disabled(drafts.chat.isEmpty)
                }
            }
            .padding(.leading, 6).padding(.trailing, 6).frame(height: 42)
            .noirGlass(Capsule())
            .overlay(Capsule().stroke(inputFocused ? Noir.rim.opacity(0.5) : .clear, lineWidth: 1))
            HStack(spacing: 12) {
                if conversation.isSending {
                    Button("停止本地等待") { conversation.stopLocalWait() }.help("不撤回已发消息，不停止原会话的远程执行")
                } else if let last = conversation.messages.last(where: { $0.role == "assistant" }) {
                    Button(voice.isSpeaking ? "停止朗读" : "朗读最新回复") {
                        if voice.isSpeaking { voice.stopSpeaking() }
                        else if attention.allowsSpeech { voice.speak(String(last.text.prefix(260))) }
                    }.disabled(attention.isQuiet)
                }
                Spacer(minLength: 0)
                Text("语音先成草稿 · 不自动上传场景").foregroundStyle(Noir.faint)
            }.font(Noir.micro(1)).buttonStyle(.plain).foregroundStyle(Noir.secondary)
        }
        .padding(18).frame(width: 420, height: 440).background(Color.black).preferredColorScheme(.dark)
        .onChange(of: conversation.messages.last?.id) { _, _ in pageBack = 0 }
        .task(id: conversation.targetKey) {
            pageBack = 0
            await conversation.refreshDirectory()
            await conversation.refreshMessages()
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: 12_000_000_000) } catch { return }
                if !conversation.isSending { await conversation.refreshMessages() }
            }
        }
        .onDisappear { voice.cancelListening() }
    }
    private func submit() {
        guard !brain.chatBusy, !manus.loadingCredentials, !drafts.chat.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        brain.send(drafts.chat); drafts.chat = ""
    }
}
