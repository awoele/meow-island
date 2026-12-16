import AppKit
import SwiftUI

@MainActor
struct NoirManusPage: View {
    let ctx: NoirPageContext
    @ObservedObject private var manus: ManusStore
    @ObservedObject private var conversation: ManusConversationStore
    @ObservedObject private var brain: CatBrain
    @ObservedObject private var deliveries: DeliveryStore
    @ObservedObject private var companion: CompanionStore
    @ObservedObject private var settings: SettingsStore
    @ObservedObject private var voice: VoiceController
    @ObservedObject private var attention: AttentionCenter
    @ObservedObject private var drafts = IslandDrafts.shared
    @State private var mode: NoirManusPageMode = .overview
    @State private var messageOffset = 0
    @FocusState private var inputFocused: Bool

    init(ctx: NoirPageContext) {
        self.ctx = ctx
        manus = ctx.env.manus
        conversation = ctx.env.manus.conversation
        brain = ctx.env.brain
        deliveries = ctx.env.deliveries
        companion = ctx.env.companion
        settings = ctx.env.settings
        voice = ctx.env.voice
        attention = ctx.env.attention
    }

    private var s: CGFloat { ctx.scale }
    private var hasTool: Bool { brain.droppedText != nil || brain.toolBusy != nil || brain.toolResult != nil }
    private var pendingSelection: ManusPending? {
        if case let .pending(id) = mode { return manus.pending.first { $0.id == id } }
        return nil
    }
    private var deliverySelection: TaskDelivery? {
        if case let .delivery(id) = mode { return deliveries.items.first { $0.id == id } }
        return nil
    }
    private var isThread: Bool { mode == .thread }
    private var isReply: Bool { pendingSelection?.kind == .question }
    private var rows: [NoirManusPageRow] {
        let pendingIDs = Set(manus.pending.map(\.taskID))
        let running = manus.running.filter { !pendingIDs.contains($0.id) }
        let used = pendingIDs.union(running.map(\.id)).union(deliveries.items.map(\.taskID))
        return manus.pending.map { .pending($0) }
            + running.map { .task($0) }
            + deliveries.items.map { .delivery($0) }
            + manus.visibleTasks.filter { !used.contains($0.id) }.map { .task($0) }
    }
    private var selectedMessage: ManusConversationEntry? {
        let messages = conversation.messages
        guard !messages.isEmpty else { return nil }
        return messages[max(0, messages.count - 1 - min(messageOffset, messages.count - 1))]
    }
    private var draft: Binding<String> {
        if isReply { return $drafts.reply }
        if isThread { return $drafts.chat }
        return $drafts.ask
    }
    private var inputBusy: Bool {
        manus.loadingCredentials || (isThread ? brain.chatBusy || conversation.isSending : !isReply && manus.askBusy)
    }
    private var canSubmit: Bool {
        settings.manusConnected && manus.api != nil && !inputBusy
            && !draft.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (!isThread || (!voice.isListening && !voice.isPreparing))
    }
    private var inputPlaceholder: String {
        if isReply { return "回复这个问题…" }
        if isThread { return manus.needsConversationChoice ? "第一句会建立“喵岛会话”，之后一直续接…" : "继续\(conversation.compactTitle)…" }
        return "创建新的独立任务 · 会使用积分…"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header.frame(height: 28 * s)
            Color.clear.frame(height: 5 * s)
            middle.frame(height: 114 * s, alignment: .topLeading)
            Color.clear.frame(height: 2 * s)
            statusLine.frame(height: 14 * s)
            Color.clear.frame(height: 7 * s)
            input.frame(height: 36 * s)
        }
        .padding(.horizontal, 8 * s)
        .padding(.vertical, 4 * s)
        .frame(width: ctx.size.width, height: ctx.size.height, alignment: .topLeading)
        .foregroundStyle(Noir.text)
        .onChange(of: brain.droppedText) { _, value in
            if value != nil { mode = .textTools }
        }
        .onAppear { if hasTool { mode = .textTools } }
        .onChange(of: conversation.targetKey) { _, _ in messageOffset = 0 }
        .onChange(of: conversation.messages.count) { _, count in
            messageOffset = min(messageOffset, max(0, count - 1))
        }
        .onChange(of: mode) { old, new in
            if old == .thread && new != .thread { voice.cancelListening() }
        }
        .onChange(of: inputFocused) { _, value in ctx.actions.holdOpen(value) }
        .onDisappear {
            ctx.actions.holdOpen(false)
            if isThread { voice.cancelListening() }
        }
    }

    private var header: some View {
        HStack(spacing: 8 * s) {
            HStack(spacing: 5 * s) {
                ManusLogoMark(color: Noir.text).frame(width: 19 * s, height: 19 * s)
                Text("Manus").font(Noir.headline(s)).noirLines()
            }
            .fixedSize(horizontal: true, vertical: false)
            targetPicker.frame(maxWidth: 156 * s)
            Spacer(minLength: 0)
            Text("今日 \(companion.creditsToday) 积分 · \(companion.kibbleToday) 份猫粮")
                .font(Noir.micro(s)).monospacedDigit().foregroundStyle(Noir.tertiary).noirLines()
                .frame(maxWidth: 150 * s, alignment: .trailing)
                .help("Manus 每用掉一些积分，公主就吃一份猫粮")
            moreMenu.frame(width: 24 * s, height: 24 * s)
        }
    }

    private var targetPicker: some View {
        Menu {
            Button(manus.defaultMainAvailable == false ? "个人主会话 · 当前不可读" : "我的 Manus · 个人主会话") {
                conversation.chooseDefault(); showThread()
            }.disabled(manus.defaultMainAvailable == false)
            if !conversation.agents.isEmpty {
                Divider()
                ForEach(conversation.agents) { agent in
                    Button(agent.name) { conversation.chooseAgent(agent); showThread() }
                }
            }
            if !manus.visibleTasks.isEmpty {
                Divider()
                Menu("继续最近的原任务") {
                    ForEach(manus.visibleTasks) { task in
                        Button(task.title) { conversation.chooseTask(task); showThread() }
                    }
                }
            }
            Divider()
            Button("刷新 Agent 与会话") { Task { await manus.refreshConversationTargets() } }
                .disabled(!settings.manusConnected)
        } label: {
            HStack(spacing: 5 * s) {
                Image(systemName: "person.crop.circle").font(Noir.caption(s))
                Text(manus.needsConversationChoice ? "喵岛会话" : conversation.compactTitle)
                    .font(Noir.caption(s)).noirLines()
            }
            .foregroundStyle(Noir.secondary)
            .padding(.horizontal, 8 * s).frame(height: 24 * s)
            .noirSurface(RoundedRectangle(cornerRadius: 8 * s, style: .continuous))
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden)
        .disabled(conversation.isSending || manus.loadingCredentials)
        .help("选择要续聊的会话：个人主会话、Agent 或已有任务")
    }

    private var moreMenu: some View {
        Menu {
            Button("新建独立任务 · 使用积分") { mode = .overview; inputFocused = true }
            Button("继续所选原会话") { showThread() }
            Button("任务概览") { mode = .overview }
            if hasTool { Button("拖入文字与处理结果") { mode = .textTools } }
            if !manus.pending.isEmpty {
                Menu("待你处理 · \(manus.pending.count)") {
                    ForEach(manus.pending) { card in
                        Menu(card.taskTitle) { pendingActions(card) }
                    }
                }
            }
            if !manus.visibleTasks.isEmpty {
                Menu("最近任务 · \(manus.tasks.count)") {
                    ForEach(manus.visibleTasks) { task in
                        Menu(task.title) { taskActions(task) }
                    }
                }
            }
            if !deliveries.items.isEmpty {
                Menu("成果收件箱 · \(deliveries.items.count)") {
                    ForEach(deliveries.items) { delivery in
                        Menu(delivery.title) { deliveryActions(delivery) }
                    }
                }
            }
            Divider()
            Text("今日 \(companion.creditsToday) 积分 · \(companion.kibbleToday) 份猫粮")
            if let balance = manus.balance { Text("余额 \(balance) 积分") }
            Button("同步任务进度") { manus.refreshNow() }.disabled(!settings.manusConnected)
            Button("Manus 连接设置", action: ctx.actions.openSettings)
        } label: {
            Image(systemName: "ellipsis").font(Noir.headline(s))
                .foregroundStyle(Noir.secondary).frame(width: 24 * s, height: 24 * s)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden)
        .help("全部任务、成果与连接设置")
    }

    @ViewBuilder private var middle: some View {
        if !settings.manusConnected || manus.loadingCredentials {
            connectionState
        } else {
            switch mode {
            case .overview: overview
            case .thread: thread
            case .textTools: textTools
            case .pending:
                if let card = pendingSelection { pendingDetail(card) } else { overview }
            case .delivery:
                if let delivery = deliverySelection { deliveryDetail(delivery) } else { overview }
            }
        }
    }

    private var connectionState: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8 * s) {
                Circle().fill(Noir.warn).frame(width: 5 * s, height: 5 * s)
                Text(manus.loadingCredentials ? "正在等待连接授权" : "把琐事交给 Manus")
                    .font(Noir.headline(s)).noirLines()
                Spacer(minLength: 0)
                Button("打开设置", action: ctx.actions.openSettings)
                    .font(Noir.caption(s)).foregroundStyle(Noir.rim).buttonStyle(.plain)
            }.frame(height: 34 * s)
            Text(manus.loadingCredentials ? "可继续编辑草稿，或在设置中查看连接。" : "连接后可查看进度、处理确认，并接收成果。")
                .font(Noir.callout(s)).foregroundStyle(Noir.secondary).noirLines(2)
                .frame(height: 34 * s, alignment: .leading)
            Text("只有你主动发送，才会创建独立任务。")
                .font(Noir.caption(s)).foregroundStyle(Noir.tertiary).noirLines()
                .frame(height: 34 * s, alignment: .leading)
        }
    }

    private var overview: some View {
        VStack(spacing: 0) {
            if rows.isEmpty {
                VStack(alignment: .leading, spacing: 8 * s) {
                    Text("下一份灵感，交给 Manus。")
                        .font(Noir.body(s)).foregroundStyle(Noir.secondary).noirLines()
                    Text(manus.lastError ?? deliveries.lastError ?? "下方创建新任务，或在上方选择原会话。")
                        .font(Noir.caption(s)).foregroundStyle(Noir.tertiary).noirLines(2)
                }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            } else {
                ForEach(Array(rows.prefix(3))) { row in
                    switch row {
                    case let .pending(card): pendingRow(card)
                    case let .task(task): taskRow(task)
                    case let .delivery(delivery): deliveryRow(delivery)
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }

    // MARK: Rows — one format for all three kinds:
    // [Manus mark + status] · title / one grey detail line · trailing time or actions.
    private enum RowBadge { case running, waiting, delivered, idle(Color) }

    private func rowMark(_ badge: RowBadge) -> some View {
        let tint: Color = {
            switch badge {
            case .running: return manusBlue
            case .waiting: return manusWaitTint
            case .delivered: return meowSage
            case let .idle(c): return c
            }
        }()
        return ZStack {
            Circle().fill(tint.opacity(0.13))
            ManusLogoMark(color: tint).frame(width: 15 * s, height: 15 * s)
            switch badge {
            case .running:
                SpinRing(color: tint, lineWidth: 1.4 * s, track: true)
            case .waiting:
                Circle().stroke(tint.opacity(0.55), lineWidth: 1.2 * s)
            default:
                EmptyView()
            }
        }
        .frame(width: 28 * s, height: 28 * s)
    }

    private func rowText(_ title: String, _ detail: String, detailColor: Color = Noir.tertiary) -> some View {
        VStack(alignment: .leading, spacing: 2 * s) {
            Text(title).font(.system(size: 13 * s, weight: .medium)).foregroundStyle(Noir.text).noirLines()
                .frame(height: 16 * s, alignment: .leading)
            Text(detail).font(.system(size: 11 * s)).foregroundStyle(detailColor).noirLines()
                .frame(height: 14 * s, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private func rowTime(_ text: String) -> some View {
        Text(text).font(Noir.micro(s)).monospacedDigit().foregroundStyle(Noir.faint).noirLines().fixedSize()
    }

    private func rowFrame<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 10 * s) { content() }
            .frame(height: Self.rowHeight * s)
    }
    static let rowHeight: CGFloat = 38

    private func pendingRow(_ card: ManusPending) -> some View {
        rowFrame {
            rowMark(.waiting)
            Button { mode = .pending(card.id) } label: {
                rowText(card.text, (card.kind == .question ? "等你回复 · " : "等你确认 · ") + card.taskTitle, detailColor: manusWaitTint.opacity(0.75))
            }.buttonStyle(.plain)
            if card.kind == .confirm && card.acceptsBoolean {
                NoirIconButton(symbol: "checkmark", size: 24 * s, glyph: 11 * s, tint: Noir.secondary,
                               help: "批准前，打开原任务核对完整参数") {
                    if let url = card.url { ctx.actions.open(url) } else { mode = .pending(card.id) }
                }
                NoirIconButton(symbol: "xmark", size: 24 * s, glyph: 10 * s, tint: Noir.secondary,
                               help: "明确拒绝本次操作") { manus.confirm(card, accept: false) }
                    .disabled(card.eventID == nil || manus.api == nil)
            } else {
                NoirIconButton(symbol: card.kind == .question ? "bubble.left" : "eye",
                               size: 24 * s, glyph: 11 * s, help: "查看并处理") { mode = .pending(card.id) }
            }
        }
        .contextMenu { pendingActions(card) }
    }

    private func taskRow(_ task: ManusTask) -> some View {
        let running = task.status == "running" || task.backgroundJobs == true
        var detail = task.statusTitle
        if task.credits > 0 { detail += " · \(task.credits) 积分" }
        return rowFrame {
            rowMark(running ? .running : .idle(statusColor(task.status)))
            Button { conversation.chooseTask(task); showThread() } label: {
                rowText(task.title, detail, detailColor: running ? manusBlue.opacity(0.8) : Noir.tertiary)
            }.buttonStyle(.plain)
            rowTime(NoirHomePage.shortAge(task.updatedAt))
        }
        .contextMenu { taskActions(task) }
    }

    private func deliveryRow(_ delivery: TaskDelivery) -> some View {
        rowFrame {
            rowMark(delivery.isVerifiedComplete ? .delivered : .idle(Noir.warn))
            Button { mode = .delivery(delivery.id) } label: {
                rowText(delivery.title,
                        delivery.isVerifiedComplete ? "成果 · " + delivery.summary : delivery.statusText,
                        detailColor: delivery.isVerifiedComplete ? Noir.tertiary : Noir.warn)
            }.buttonStyle(.plain)
            Image(systemName: "chevron.right").font(.system(size: 10 * s, weight: .semibold)).foregroundStyle(Noir.faint)
        }
        .contextMenu { deliveryActions(delivery) }
    }

    private func pendingDetail(_ card: ManusPending) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(card.taskTitle).font(Noir.caption(s)).foregroundStyle(Noir.warn).noirLines()
                .frame(height: 20 * s, alignment: .leading)
            Text(card.text).font(Noir.callout(s)).noirLines(3).textSelection(.enabled)
                .frame(maxWidth: .infinity, minHeight: 50 * s, maxHeight: 50 * s, alignment: .topLeading)
            HStack(spacing: 12 * s) {
                if card.kind == .question {
                    if !card.options.isEmpty {
                        Menu("选择回复") {
                            ForEach(card.options, id: \.self) { option in
                                Button(option) { manus.answer(card, text: option); mode = .overview }
                            }
                        }.menuStyle(.borderlessButton).fixedSize()
                    }
                    Text("或在下方直接回复").foregroundStyle(Noir.tertiary).noirLines()
                } else if card.kind == .confirm && card.acceptsBoolean {
                    Button("核对参数并确认") { if let url = card.url { ctx.actions.open(url) } }
                        .disabled(card.url == nil)
                    Button("拒绝操作") { manus.confirm(card, accept: false); mode = .overview }
                        .disabled(card.eventID == nil || manus.api == nil)
                    Text("不自动批准").foregroundStyle(Noir.tertiary).noirLines()
                } else {
                    Button("在 Manus 处理") { if let url = card.url { ctx.actions.open(url) } }
                        .disabled(card.url == nil)
                }
                Spacer(minLength: 0)
            }.font(Noir.caption(s)).foregroundStyle(Noir.secondary).buttonStyle(.plain).frame(height: 32 * s)
        }
    }

    private func deliveryDetail(_ delivery: TaskDelivery) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8 * s) {
                Text(delivery.title).font(Noir.callout(s)).noirLines()
                Spacer(minLength: 0)
                Text(delivery.isVerifiedComplete ? "已核实完成" : "待核实")
                    .font(Noir.micro(s)).foregroundStyle(delivery.isVerifiedComplete ? Noir.ok : Noir.warn).noirLines()
            }.frame(height: 22 * s)
            Text(delivery.summary).font(Noir.callout(s)).foregroundStyle(Noir.secondary)
                .noirLines(3).textSelection(.enabled)
                .frame(maxWidth: .infinity, minHeight: 52 * s, maxHeight: 52 * s, alignment: .topLeading)
            HStack(spacing: 12 * s) {
                Button("打开成果") { openDelivery(delivery) }
                    .disabled(delivery.links.isEmpty && delivery.taskURL == nil)
                Menu("全部链接与操作") { deliveryActions(delivery) }
                    .menuStyle(.borderlessButton).fixedSize()
                Spacer(minLength: 0)
            }.font(Noir.caption(s)).foregroundStyle(Noir.secondary).buttonStyle(.plain).frame(height: 28 * s)
        }
    }

    private var textTools: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8 * s) {
                Image(systemName: "text.quote").font(Noir.caption(s)).foregroundStyle(Noir.secondary)
                Text((brain.droppedText ?? "文字处理结果").replacingOccurrences(of: "\n", with: " "))
                    .font(Noir.caption(s)).foregroundStyle(Noir.secondary).noirLines()
                Spacer(minLength: 0)
                Menu("处理文字") {
                    ForEach(TextTool.allCases) { tool in
                        Button(tool.title) { if let text = brain.droppedText { brain.run(tool, on: text) } }
                            .disabled(brain.toolBusy != nil || brain.droppedText == nil)
                    }
                }.font(Noir.caption(s)).menuStyle(.borderlessButton).fixedSize()
                NoirIconButton(symbol: "xmark", size: 24 * s, glyph: 10 * s, help: "收起并清除文字结果") {
                    brain.clearTool(); mode = .overview
                }
            }.frame(height: 28 * s)
            Text(brain.toolBusy.map { "正在\($0.title)…" } ?? brain.toolResult?.text ?? "选择翻译、解释报错、摘要或润色。")
                .font(Noir.callout(s)).foregroundStyle(brain.toolResult == nil ? Noir.tertiary : Noir.text)
                .noirLines(3).textSelection(.enabled)
                .frame(maxWidth: .infinity, minHeight: 56 * s, maxHeight: 56 * s, alignment: .topLeading)
            HStack(spacing: 12 * s) {
                if let result = brain.toolResult?.text {
                    Button("复制完整结果") { copy(result) }
                }
                if let text = brain.droppedText {
                    Button("复制原文") { copy(text) }
                }
                Spacer(minLength: 0)
            }.font(Noir.micro(s)).foregroundStyle(Noir.secondary).buttonStyle(.plain).frame(height: 18 * s)
        }
    }

    private var thread: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6 * s) {
                Circle().fill(Noir.ok).frame(width: 4 * s, height: 4 * s)
                Text(conversation.lastError ?? conversation.status ?? (manus.needsConversationChoice ? "首次发送会建立一个喵岛会话，之后不再新建" : "续接当前会话，不会新建任务"))
                    .font(Noir.micro(s)).foregroundStyle(Noir.tertiary).noirLines()
                Spacer(minLength: 0)
                NoirIconButton(symbol: "arrow.clockwise", size: 20 * s, glyph: 10 * s,
                               help: "同步原会话公开消息") { Task { await conversation.refreshMessages() } }
                    .disabled(conversation.isSending)
            }.frame(height: 20 * s)
            Text(selectedMessage.map { ($0.role == "user" ? "你：" : $0.role == "error" ? "提示：" : "Manus：") + $0.text }
                 ?? "你的 Manus，还是熟悉的那个。下方续聊将使用原会话的 Agent 配置。")
                .font(Noir.callout(s)).foregroundStyle(Noir.secondary).noirLines(3).textSelection(.enabled)
                .frame(maxWidth: .infinity, minHeight: 58 * s, maxHeight: 58 * s, alignment: .topLeading)
            HStack(spacing: 8 * s) {
                NoirIconButton(symbol: "chevron.left", size: 22 * s, glyph: 10 * s, help: "上一条消息") { messageOffset += 1 }
                    .disabled(messageOffset >= conversation.messages.count - 1)
                NoirIconButton(symbol: "chevron.right", size: 22 * s, glyph: 10 * s, help: "下一条消息") { messageOffset = max(0, messageOffset - 1) }
                    .disabled(messageOffset == 0)
                Text(conversation.messages.isEmpty ? "暂无消息" : "\(max(1, conversation.messages.count - messageOffset)) / \(conversation.messages.count)")
                    .font(Noir.micro(s)).foregroundStyle(Noir.tertiary).noirLines()
                Spacer(minLength: 0)
                Menu("会话操作") { threadActions }.font(Noir.caption(s)).menuStyle(.borderlessButton).fixedSize()
            }.frame(height: 24 * s)
        }
    }

    @ViewBuilder private var statusLine: some View {
        HStack(spacing: 8 * s) {
            if mode != .overview {
                Button("返回概览") { mode = .overview }.buttonStyle(.plain).foregroundStyle(Noir.secondary)
                if isThread {
                    NoirOverflow(hidden: max(0, conversation.messages.count - 1), scale: s)
                } else if mode == .textTools {
                    Text("长结果可复制全文").foregroundStyle(Noir.tertiary).noirLines()
                } else if pendingSelection?.kind == .confirm {
                    Text("请先在原任务核对完整操作参数").foregroundStyle(Noir.tertiary).noirLines()
                }
            } else {
                NoirOverflow(hidden: max(0, rows.count - 3), scale: s)
                if let error = manus.lastError ?? deliveries.lastError {
                    Text(error).foregroundStyle(Noir.warn).noirLines()
                }
            }
            Spacer(minLength: 0)
            if hasTool && mode != .textTools {
                Button("文字工具") { mode = .textTools }.buttonStyle(.plain).foregroundStyle(Noir.secondary)
            }
        }.font(Noir.micro(s))
    }

    private var input: some View {
        HStack(spacing: 6 * s) {
            Text(isReply ? "回复" : isThread ? "续聊" : "新任务")
                .font(Noir.micro(s)).foregroundStyle(Noir.tertiary)
                .frame(width: (isThread || isReply ? 24 : 34) * s)
            TextField(inputPlaceholder, text: draft)
                .textFieldStyle(.plain).font(Noir.callout(s)).foregroundStyle(Noir.text)
                .lineLimit(1).truncationMode(.tail).focused($inputFocused).onSubmit(submit)
                .disabled(isThread && (voice.isListening || voice.isPreparing))
                .accessibilityLabel(isReply ? "回复 Manus 问题" : isThread ? "继续所选原会话" : "新建独立 Manus 任务")
            if isThread {
                NoirIconButton(symbol: voice.isListening || voice.isPreparing ? "stop.fill" : "mic",
                               size: 26 * s, glyph: 12 * s, tint: Noir.secondary, help: "语音先生成草稿，不自动发送") {
                    if voice.isListening || voice.isPreparing { voice.stopListening() } else { voice.startListening() }
                }
            }
            if inputBusy { NoirManusPageArc(scale: s, reducedMotion: ctx.reducedMotion) }
            NoirIconButton(symbol: "arrow.up", size: 28 * s, glyph: 13 * s,
                           tint: canSubmit ? Noir.rim : Noir.tertiary, active: canSubmit,
                           help: isReply ? "发送回复" : isThread ? "发送到原会话" : "创建新的独立任务 · 会使用积分", action: submit)
                .disabled(!canSubmit)
        }
        .padding(.leading, 12 * s).padding(.trailing, 4 * s)
        .frame(height: 36 * s)
        .noirGlass(Capsule())
    }

    @ViewBuilder private func pendingActions(_ card: ManusPending) -> some View {
        Button("查看待处理提示") { mode = .pending(card.id) }
        Button("复制提示文字") { copy(card.text) }
        if card.kind == .question {
            ForEach(card.options, id: \.self) { option in
                Button(option) { manus.answer(card, text: option) }
            }
            Button("输入自定义回复") { mode = .pending(card.id); inputFocused = true }
        } else if card.kind == .confirm && card.acceptsBoolean {
            Button("核对完整参数并确认…") { if let url = card.url { ctx.actions.open(url) } }
                .disabled(card.url == nil)
            Button("拒绝此操作") { manus.confirm(card, accept: false) }
                .disabled(card.eventID == nil || manus.api == nil)
        }
        if let url = card.url { Button("在 Manus 打开原任务") { ctx.actions.open(url) } }
    }

    @ViewBuilder private func taskActions(_ task: ManusTask) -> some View {
        Text(task.statusTitle)
        Button("在小岛继续原会话") { conversation.chooseTask(task); showThread() }
        if task.status == "stopped" { Button("读取并核实成果") { deliveries.receive(task, api: manus.api) } }
        if let url = task.url { Button("在浏览器打开原任务") { ctx.actions.open(url) } }
    }

    @ViewBuilder private func deliveryActions(_ delivery: TaskDelivery) -> some View {
        Button("查看摘要与状态") { mode = .delivery(delivery.id) }
        Button("复制完整摘要") { copy(delivery.summary) }
        Text(delivery.statusText)
        ForEach(delivery.links) { link in
            Button(link.title) { ctx.actions.open(link.url) }
        }
        if let url = delivery.taskURL { Button("在 Manus 查看原任务") { ctx.actions.open(url) } }
        Button("刷新成果与临时链接") { deliveries.refresh(delivery.taskID, api: manus.api) }
            .disabled(deliveries.isLoading)
        Button("收好这条成果") {
            deliveries.dismiss(delivery.id)
            if deliverySelection == nil { mode = .overview }
        }
    }

    @ViewBuilder private var threadActions: some View {
        if let message = selectedMessage { Button("复制这条完整消息") { copy(message.text) } }
        if let url = conversation.taskURL { Button("打开同一个 Manus 原会话") { ctx.actions.open(url) } }
        if conversation.isSending {
            Button("停止本地等待 · 不停止远程任务") { conversation.stopLocalWait() }
        }
        if let last = conversation.messages.last(where: { $0.role == "assistant" }) {
            Button(voice.isSpeaking ? "停止朗读" : "朗读前 260 字") {
                if voice.isSpeaking { voice.stopSpeaking() }
                else if attention.allowsSpeech { voice.speak(String(last.text.prefix(260))) }
            }.disabled(!voice.isSpeaking && attention.isQuiet)
        }
        if let proposal = brain.proposal {
            Divider()
            Button("本机建议：\(proposal.title)") { brain.acceptProposal() }
            Button("先不做") { brain.dismissProposal() }
        }
        if let error = voice.error { Text(error) }
        Text("语音先成草稿 · 不自动上传场景")
    }

    private func showThread() {
        mode = .thread
        messageOffset = 0
        Task { await conversation.refreshMessages() }
    }

    private func submit() {
        guard canSubmit else { return }
        if let card = pendingSelection, card.kind == .question {
            manus.answer(card, text: drafts.reply.trimmingCharacters(in: .whitespacesAndNewlines))
            drafts.reply = ""
            mode = .overview
        } else if isThread {
            brain.send(drafts.chat)
            drafts.chat = ""
            messageOffset = 0
        } else {
            manus.quickAsk(drafts.ask)
            drafts.ask = ""
        }
    }

    private func openDelivery(_ delivery: TaskDelivery) {
        if let url = delivery.links.first?.url ?? delivery.taskURL { ctx.actions.open(url) }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func statusColor(_ status: String) -> Color {
        switch status {
        case "running": return Noir.rim
        case "waiting": return Noir.warn
        case "error": return Noir.alert
        case "stopped": return Noir.tertiary
        default: return Noir.secondary
        }
    }
}

private enum NoirManusPageMode: Equatable {
    case overview, thread, textTools, pending(String), delivery(String)
}

private enum NoirManusPageRow: Identifiable {
    case pending(ManusPending), task(ManusTask), delivery(TaskDelivery)
    var id: String {
        switch self {
        case let .pending(value): return "pending-" + value.id
        case let .task(value): return "task-" + value.id
        case let .delivery(value): return "delivery-" + value.id
        }
    }
}

private struct NoirManusPageArc: View {
    let scale: CGFloat
    let reducedMotion: Bool
    var body: some View {
        Group {
            if reducedMotion { arc(angle: 0) }
            else {
                TimelineView(.animation(minimumInterval: 1.0 / 20.0)) { timeline in
                    arc(angle: timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.4) / 1.4 * 360)
                }
            }
        }.frame(width: 10 * scale, height: 10 * scale).accessibilityLabel("正在处理")
    }
    private func arc(angle: Double) -> some View {
        Circle().trim(from: 0.08, to: 0.78)
            .stroke(Noir.rim, style: StrokeStyle(lineWidth: 1.2 * scale, lineCap: .round))
            .rotationEffect(.degrees(angle))
    }
}
