import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Text drafts live here instead of @State so they survive page switches.
@MainActor
final class IslandDrafts: ObservableObject {
    static let shared = IslandDrafts()
    @Published var chat = ""
    @Published var ask = ""
    @Published var todo = ""
    @Published var reply = ""
}

struct IslandField: View {
    let placeholder: String
    @Binding var text: String
    let symbol: String
    let tint: Color
    let scale: CGFloat
    var busy = false
    var canSubmit = true
    let submit: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        let s = scale
        HStack(spacing: 6 * s) {
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 12 * s, weight: .regular))
                .foregroundStyle(meowIvory.opacity(0.9))
                .focused($focused)
                .onSubmit { if canSubmit && !busy && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { submit() } }
            if busy {
                ProgressView().controlSize(.small).scaleEffect(0.7).frame(width: 18 * s, height: 18 * s)
            } else {
                Button(action: submit) {
                    Image(systemName: symbol)
                        .font(.system(size: 15 * s, weight: .medium))
                        .frame(width: 30 * s, height: 30 * s)
                        .foregroundStyle(text.isEmpty ? meowIvory.opacity(0.25) : tint)
                }
                .buttonStyle(PressableStyle())
                .disabled(text.isEmpty || !canSubmit)
            }
        }
        .padding(.leading, 10 * s).padding(.trailing, 2 * s)
        .frame(height: 34 * s)
        .background(meowRaised, in: RoundedRectangle(cornerRadius: 9 * s))
        .overlay { RoundedRectangle(cornerRadius: 9 * s).stroke(focused ? tint.opacity(0.55) : meowLine, lineWidth: 0.6) }
        .animation(.easeOut(duration: 0.18), value: focused)
    }
}

struct EmptyHint: View {
    let symbol: String
    let text: String
    let scale: CGFloat
    var body: some View {
        VStack(alignment: .leading, spacing: 12 * scale) {
            Image(systemName: symbol).font(.system(size: 24 * scale, weight: .light)).foregroundStyle(meowIvory.opacity(0.45))
            Text(text).font(.system(size: 12 * scale, weight: .regular)).foregroundStyle(meowIvory.opacity(0.5)).lineSpacing(4 * scale).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

// MARK: Music

struct MusicPage: View {
    @ObservedObject var media: MediaMonitor
    let scale: CGFloat
    let actions: IslandActions
    private var s: CGFloat { scale }
    private let tint = PetState.chill.theme

    var body: some View {
        if let now = media.now {
            HStack(alignment: .top, spacing: 14 * s) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12 * s, style: .continuous).fill(meowIvory.opacity(0.08))
                    if let art = media.artwork {
                        Image(nsImage: art).resizable().aspectRatio(contentMode: .fill)
                    } else {
                        Image(systemName: "music.note").font(.system(size: 28 * s)).foregroundStyle(tint)
                    }
                }
                .frame(width: 80 * s, height: 80 * s)
                .clipShape(RoundedRectangle(cornerRadius: 10 * s, style: .continuous))
                .scaleEffect(now.playing ? 1 : 0.92)
                .animation(.spring(response: 0.4, dampingFraction: 0.7), value: now.playing)

                VStack(alignment: .leading, spacing: 5 * s) {
                    Text(now.title)
                        .font(.system(size: 16 * s, weight: .semibold, design: .rounded))
                        .foregroundStyle(meowIvory)
                        .lineLimit(1)
                    Text([now.artist, now.album].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.system(size: 11 * s, weight: .medium))
                        .foregroundStyle(meowIvory.opacity(0.55))
                        .lineLimit(1)
                    Text(media.currentLyric ?? media.lyricsState)
                        .font(.system(size: 12 * s, weight: .semibold, design: .rounded))
                        .foregroundStyle(media.currentLyric == nil ? meowIvory.opacity(0.35) : tint)
                        .lineLimit(1)
                        .id(media.currentLyric ?? "")
                        .transition(.opacity.combined(with: .offset(y: 4)))
                        .animation(.easeInOut(duration: 0.3), value: media.currentLyric)
                        .frame(maxWidth: .infinity, minHeight: 20 * s, alignment: .topLeading)
                    VStack(spacing: 3 * s) {
                        GeometryReader { geometry in
                            ZStack(alignment: .leading) {
                                Capsule().fill(meowIvory.opacity(0.12))
                                Capsule().fill(tint).frame(width: max(3, geometry.size.width * media.progress))
                            }
                        }
                        .frame(height: 2.5 * s)
                        HStack {
                            Text(Self.time(now.currentPosition))
                            Spacer()
                            Text(Self.time(now.duration))
                        }
                        .font(.system(size: 9 * s, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(meowIvory.opacity(0.4))
                    }
                    HStack(spacing: 14 * s) {
                        control("backward.fill", media.previous)
                        control(now.playing ? "pause.fill" : "play.fill", media.togglePlay, big: true)
                        control("forward.fill", media.next)
                        Spacer()
                        Button(action: media.openPlayer) {
                            Text("打开\(now.playerName)")
                                .font(.system(size: 10 * s, weight: .semibold, design: .rounded))
                                .foregroundStyle(meowIvory.opacity(0.55))
                        }
                        .buttonStyle(PressableStyle())
                    }
                }
            }
        } else {
            EmptyHint(symbol: "music.note.list", text: "现在没有在放歌。打开 Spotify 或 Apple 音乐，这里会显示封面、歌词和播放控制。", scale: s)
        }
    }

    private func control(_ symbol: String, _ action: @escaping () -> Void, big: Bool = false) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: (big ? 16 : 13) * s, weight: .semibold))
                .frame(width: (big ? 34 : 26) * s, height: (big ? 34 : 26) * s)
                .background(big ? meowIvory.opacity(0.94) : Color.clear, in: Circle())
                .foregroundStyle(big ? Color.black : meowIvory.opacity(0.8))
                .contentShape(Circle())
        }
        .buttonStyle(PressableStyle())
    }

    static func time(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0:00" }
        let total = Int(seconds)
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

// MARK: Tools

struct ToolsPage: View {
    @ObservedObject var model: IslandModel
    @ObservedObject var tools: ToolsStore
    @ObservedObject var settings: SettingsStore
    @ObservedObject var drafts = IslandDrafts.shared
    let actions: IslandActions
    private var s: CGFloat { model.scale }
    private let tint = IslandPage.tools.accent
    @Namespace private var toolNamespace
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 12 * s) {
            HStack(spacing: 4 * s) {
                ForEach(ToolTab.allCases) { tab in
                    Button { actions.setToolTab(tab) } label: {
                        HStack(spacing: 3 * s) {
                            Image(systemName: tab.symbol)
                            Text(tab.title)
                            if tab == .shelf, !tools.shelf.isEmpty { Text("\(tools.shelf.count)").foregroundStyle(tint) }
                            if tab == .todo, tools.openTodos > 0 { Text("\(tools.openTodos)").foregroundStyle(tint) }
                        }
                        .font(.system(size: 11 * s, weight: model.toolTab == tab ? .semibold : .regular))
                        .padding(.horizontal, 7 * s).frame(height: 28 * s)
                        .foregroundStyle(model.toolTab == tab ? meowIvory.opacity(0.95) : meowIvory.opacity(0.58))
                        .background {
                            if model.toolTab == tab {
                                RoundedRectangle(cornerRadius: 7 * s).fill(tint.opacity(0.12))
                                    .matchedGeometryEffect(id: "tool-selection", in: toolNamespace)
                            }
                        }
                        .fixedSize()
                    }
                    .buttonStyle(PressableStyle())
                }
            }
            Group {
                switch model.toolTab {
                case .shelf: shelf
                case .clips: clips
                case .note: note
                case .todo: todo
                case .launch: launch
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    @ViewBuilder
    private var shelf: some View {
        if tools.shelf.isEmpty {
            VStack(spacing: 6 * s) {
                Image(systemName: "tray.and.arrow.down.fill").font(.system(size: 24 * s)).foregroundStyle(tint.opacity(0.7))
                Text("把文件拖到小岛上，\(settings.displayName)会帮你接住，放进这里")
                    .font(.system(size: 11 * s, weight: .medium)).foregroundStyle(meowIvory.opacity(0.5))
                Text("之后可以从这里拖出去，或者一键隔空投送")
                    .font(.system(size: 10 * s)).foregroundStyle(meowIvory.opacity(0.3))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

        } else {
            VStack(alignment: .leading, spacing: 6 * s) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8 * s) {
                        ForEach(tools.shelf) { item in
                            VStack(spacing: 3 * s) {
                                Image(nsImage: item.icon).resizable().frame(width: 42 * s, height: 42 * s)
                                Text(item.name)
                                    .font(.system(size: 9.5 * s, weight: .medium))
                                    .foregroundStyle(meowIvory.opacity(0.8))
                                    .lineLimit(2)
                                    .multilineTextAlignment(.center)
                                    .frame(width: 66 * s)
                            }
                            .padding(5 * s)
                            .onDrag { NSItemProvider(contentsOf: item.url) ?? NSItemProvider() }
                            .onTapGesture(count: 2) { tools.open(item) }
                            .contextMenu {
                                Button("打开") { tools.open(item) }
                                Button("在访达中显示") { tools.reveal(item) }
                                Button("隔空投送") { tools.airDrop([item]) }
                                Divider()
                                Button("从托盘移除") { tools.removeFromShelf(item) }
                            }
                            .help("拖出去使用，双击打开，右键更多")
                        }
                    }
                }
                HStack(spacing: 6 * s) {
                    IslandButton(title: "全部隔空投送", symbol: "airplayaudio", tint: manusBlue, scale: s) { tools.airDrop(tools.shelf) }
                    IslandButton(title: "清空", symbol: "trash", tint: meowIvory.opacity(0.7), scale: s) { tools.clearShelf() }
                    Spacer()
                    Text("拖出文件即可使用").font(.system(size: 9.5 * s)).foregroundStyle(meowIvory.opacity(0.35))
                }
            }
        }
    }

    @ViewBuilder
    private var clips: some View {
        if !settings.clipboardHistory {
            EmptyHint(symbol: "doc.on.clipboard", text: "剪贴板历史已关闭，可以在设置的「工具」里打开。", scale: s)
        } else if tools.clips.isEmpty {
            EmptyHint(symbol: "doc.on.clipboard", text: "复制过的文字会出现在这里，点一下就能再次复制。密码管理器复制的内容不会被记录。", scale: s)
        } else {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 4 * s) {
                    ForEach(tools.clips.prefix(12)) { clip in
                        Button { tools.copy(clip.text) } label: {
                            HStack(spacing: 6 * s) {
                                Text(clip.text.replacingOccurrences(of: "\n", with: " "))
                                    .font(.system(size: 11 * s, weight: .medium))
                                    .foregroundStyle(meowIvory.opacity(0.85))
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                Text(clip.date, style: .relative)
                                    .font(.system(size: 9 * s))
                                    .foregroundStyle(meowIvory.opacity(0.3))
                                    .fixedSize()
                            }
                            .padding(.horizontal, 1 * s)
                            .frame(height: 32 * s)
                            .overlay(alignment: .bottom) { Rectangle().fill(meowIvory.opacity(0.07)).frame(height: 0.5) }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PressableStyle())
                        .contextMenu {
                            Button("复制") { tools.copy(clip.text) }
                            Button("删除") { tools.removeClip(clip) }
                            Button("清空全部") { tools.clearClips() }
                        }
                    }
                }
            }
        }
    }

    private var note: some View {
        TextEditor(text: $tools.note)
            .font(.system(size: 12 * s, weight: .regular, design: .rounded))
            .scrollContentBackground(.hidden)
            .foregroundStyle(meowIvory.opacity(0.9))
            .padding(.vertical, 4 * s)
            .overlay(alignment: .topLeading) {
                if tools.note.isEmpty {
                    Text("随手记点什么…自动保存")
                        .font(.system(size: 12 * s))
                        .foregroundStyle(meowIvory.opacity(0.3))
                        .padding(.leading, 11 * s)
                        .padding(.top, 6 * s)
                        .allowsHitTesting(false)
                }
            }
    }

    private var todo: some View {
        VStack(alignment: .leading, spacing: 6 * s) {
            IslandField(placeholder: "添加待办，回车确认", text: $drafts.todo, symbol: "plus", tint: tint, scale: s) {
                tools.addTodo(drafts.todo)
                drafts.todo = ""
            }
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 3 * s) {
                    ForEach(tools.todos) { item in
                        HStack(spacing: 7 * s) {
                            Button { tools.toggleTodo(item) } label: {
                                Image(systemName: item.done ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 13 * s, weight: .semibold))
                                    .foregroundStyle(item.done ? tint : meowIvory.opacity(0.5))
                            }
                            .buttonStyle(PressableStyle())
                            Text(item.text)
                                .font(.system(size: 11.5 * s, weight: .medium))
                                .strikethrough(item.done)
                                .foregroundStyle(meowIvory.opacity(item.done ? 0.35 : 0.88))
                                .lineLimit(1)
                            Spacer()
                            Button { tools.removeTodo(item) } label: {
                                Image(systemName: "xmark").font(.system(size: 9 * s, weight: .bold)).foregroundStyle(meowIvory.opacity(0.3))
                            }
                            .buttonStyle(PressableStyle())
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var launch: some View {
        if tools.launcher.isEmpty {
            EmptyHint(symbol: "square.grid.2x2", text: "在设置的「工具」里添加常用软件。", scale: s)
        } else {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6 * s), count: 5), spacing: 8 * s) {
                ForEach(tools.launcher, id: \.self) { url in
                    Button {
                        tools.launch(url)
                        actions.collapse()
                    } label: {
                        VStack(spacing: 3 * s) {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().interpolation(.high).scaledToFit().frame(width: 34 * s, height: 34 * s)
                            Text(FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: ""))
                                .font(.system(size: 9 * s, weight: .medium))
                                .foregroundStyle(meowIvory.opacity(0.7))
                                .lineLimit(1)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressableStyle())
                }
            }
        }
    }
}

// MARK: Manus

struct ManusPage: View {
    @ObservedObject var manus: ManusStore
    @ObservedObject var brain: CatBrain
    @ObservedObject var deliveries: DeliveryStore
    @ObservedObject var companion: CompanionStore
    @ObservedObject var settings: SettingsStore
    @ObservedObject var drafts = IslandDrafts.shared
    @State private var allTasksOpen = false
    @State private var threadOpen = false
    @State private var newTaskMode = false
    @ObservedObject var conversation: ManusConversationStore
    @ObservedObject var voice: VoiceController
    @ObservedObject var attention: AttentionCenter
    let scale: CGFloat
    let actions: IslandActions

    init(env: MeowEnv, scale: CGFloat, actions: IslandActions) {
        manus = env.manus
        conversation = env.manus.conversation
        voice = env.voice
        attention = env.attention
        brain = env.brain
        deliveries = env.deliveries
        companion = env.companion
        settings = env.settings
        self.scale = scale
        self.actions = actions
    }

    private var s: CGFloat { scale }

    var body: some View {
        if !settings.manusConnected {
            VStack(alignment: .leading, spacing: 10 * s) {
                Text("把琐事交给 Manus。")
                    .font(.system(size: 17 * s, weight: .medium, design: .rounded))
                    .foregroundStyle(meowIvory.opacity(0.95))
                Text("\(settings.displayName)帮你看着进度，\n需要你的时候，轻轻提醒。")
                    .font(.system(size: 12.5 * s, weight: .regular))
                    .lineSpacing(5 * s)
                    .foregroundStyle(meowIvory.opacity(0.53))
                HStack(spacing: 18 * s) {
                    Label("任务进度", systemImage: "sparkles")
                    Label("积分猫粮", systemImage: "takeoutbag.and.cup.and.straw")
                    Label("AI 陪伴", systemImage: "bubble.left")
                }
                .font(.system(size: 10.5 * s, weight: .medium))
                .foregroundStyle(manusBlue.opacity(0.85))
                Spacer(minLength: 0)
                IslandButton(title: "连接 Manus", symbol: "arrow.up.right", tint: manusBlue, highlighted: true, scale: s, action: actions.openSettings)
            }
        } else if brain.droppedText != nil || brain.toolBusy != nil || brain.toolResult != nil {
            textTools
        } else if let card = manus.pending.first {
            pendingCard(card)
        } else {
            overview
        }
    }

    private var overview: some View {
        VStack(alignment: .leading, spacing: 7 * s) {
            HStack {
                ManusTargetPicker(manus: manus, conversation: conversation, scale: s)
                Spacer(minLength: 2)
                Button { newTaskMode.toggle() } label: { Label(newTaskMode ? "返回续聊" : "独立任务", systemImage: newTaskMode ? "bubble.left" : "plus") }
                    .font(.system(size: 9.5 * s)).buttonStyle(.plain).foregroundStyle(newTaskMode ? fishOrange : meowIvory.opacity(0.55))
            }
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 10 * s) {
                    if let delivery = deliveries.items.first {
                        DeliveryCard(delivery: delivery, store: deliveries, manus: manus, scale: s, actions: actions)
                    }
                    if manus.tasks.isEmpty && deliveries.items.isEmpty {
                        Text(manus.lastError ?? "暂时没有任务。下一份灵感，交给 Manus。")
                            .font(.system(size: 12 * s)).foregroundStyle(meowIvory.opacity(0.5))
                            .padding(.vertical, 14 * s)
                    }
                    let candidates = manus.visibleTasks.filter { $0.id != deliveries.items.first?.taskID }
                    ForEach(candidates.prefix(deliveries.items.isEmpty ? 3 : 0)) { task in taskRow(task) }
                    if let error = deliveries.lastError {
                        Text(error).font(.system(size: 9.5 * s)).foregroundStyle(fishOrange).lineLimit(2)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(maxHeight: .infinity, alignment: .top)
            HStack(spacing: 5 * s) {
                Image(systemName: "takeoutbag.and.cup.and.straw.fill").foregroundStyle(fishOrange)
                Text("\(companion.creditsToday) 积分 · \(companion.kibbleToday) 份猫粮").foregroundStyle(meowIvory.opacity(0.45)).lineLimit(1)
                Spacer(minLength: 2)
                Button("最近任务 · \(manus.tasks.count)") { allTasksOpen = true }
                    .buttonStyle(.plain).foregroundStyle(manusBlue).fixedSize()
                if let balance = manus.balance { Text("余额 \(balance)").foregroundStyle(meowIvory.opacity(0.45)).fixedSize() }
            }.font(.system(size: 9.5 * s, weight: .medium, design: .rounded))
            IslandField(placeholder: newTaskMode ? "创建独立任务（会使用积分）…" : manus.needsConversationChoice ? "先在上方选择一个原会话…" : "继续\(conversation.compactTitle)…", text: $drafts.ask, symbol: newTaskMode ? "plus" : "arrow.up", tint: newTaskMode ? fishOrange : meowLilac, scale: s, busy: manus.askBusy || brain.chatBusy || manus.loadingCredentials, canSubmit: newTaskMode || !manus.needsConversationChoice) {
                if newTaskMode { manus.quickAsk(drafts.ask) } else { brain.send(drafts.ask); threadOpen = true }
                drafts.ask = ""
            }
        }
        .popover(isPresented: $allTasksOpen, arrowEdge: .trailing) {
            VStack(alignment: .leading, spacing: 12) {
                Text("最近同步的 Manus 任务").font(.system(size: 15, weight: .semibold)).foregroundStyle(meowLilac)
                ScrollView {
                    VStack(spacing: 8) { ForEach(manus.visibleTasks) { task in taskRow(task) } }
                }
            }.padding(18).frame(width: 360, height: 260).background(meowCanvas).preferredColorScheme(.dark)
        }
        .popover(isPresented: $threadOpen, arrowEdge: .trailing) { ManusThreadPanel(manus: manus, brain: brain, settings: settings, voice: voice, attention: attention) }
        .onChange(of: threadOpen) { _, value in actions.holdOpen(value) }
        .onChange(of: allTasksOpen) { _, value in actions.holdOpen(value) }
    }

    private func taskRow(_ task: ManusTask) -> some View {
        Button {
            allTasksOpen = false
            conversation.chooseTask(task)
            threadOpen = true
        } label: {
            HStack(spacing: 7 * s) {
                Circle().fill(color(task.status)).frame(width: 6 * s, height: 6 * s)
                    .overlay { if task.status == "running" { SpinRing(color: manusBlue).frame(width: 12 * s, height: 12 * s) } }
                Text(task.title).font(.system(size: 11.5 * s, weight: .medium)).foregroundStyle(meowIvory.opacity(0.85)).lineLimit(1)
                Spacer(minLength: 4)
                Text(task.statusTitle).font(.system(size: 9 * s, weight: .medium)).foregroundStyle(color(task.status)).lineLimit(1).fixedSize()
                Image(systemName: task.status == "stopped" ? "envelope" : "arrow.up.right").font(.system(size: 9 * s)).foregroundStyle(meowIvory.opacity(0.3))
            }.frame(height: 29 * s).contentShape(Rectangle())
        }.buttonStyle(PressableStyle())
        .contextMenu {
            Button("在小岛继续原会话") { conversation.chooseTask(task); threadOpen = true }
            if task.status == "stopped" { Button("查看成果") { deliveries.receive(task, api: manus.api) } }
            if let url = task.url { Button("在 Manus 打开") { actions.open(url) } }
        }
    }

    private func pendingCard(_ card: ManusPending) -> some View {
        VStack(alignment: .leading, spacing: 8 * s) {
            HStack(spacing: 6 * s) {
                Image(systemName: "hand.raised.fill").foregroundStyle(fishOrange).modifier(PulseModifier(active: true, color: fishOrange))
                Text("Manus 在等你").foregroundStyle(fishOrange)
                Text("·  \(card.taskTitle)").foregroundStyle(meowIvory.opacity(0.5)).lineLimit(1)
                if manus.pending.count > 1 {
                    Spacer()
                    Text("还有 \(manus.pending.count - 1) 个").foregroundStyle(meowIvory.opacity(0.4))
                }
            }
            .font(.system(size: 11 * s, weight: .bold, design: .rounded))
            Text(card.text)
                .font(.system(size: 12.5 * s, weight: .semibold, design: .rounded))
                .foregroundStyle(meowIvory.opacity(0.95))
                .lineLimit(4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 10 * s)
            Spacer(minLength: 0)
            switch card.kind {
            case .confirm where card.acceptsBoolean:
                VStack(alignment: .leading, spacing: 6 * s) {
                    Text("请在原任务核对完整操作参数后确认，公主不会替你自动批准。")
                        .font(.system(size: 10 * s)).foregroundStyle(meowIvory.opacity(0.5))
                    if let url = card.url {
                        IslandButton(title: "查看操作并确认", symbol: "arrow.up.right", tint: manusBlue, highlighted: true, scale: s) { actions.open(url) }
                    }
                }
            case .question:
                VStack(alignment: .leading, spacing: 6 * s) {
                    if !card.options.isEmpty {
                        HStack(spacing: 6 * s) {
                            ForEach(card.options, id: \.self) { option in
                                SmallChip(title: option, highlighted: false, scale: s) { manus.answer(card, text: option) }
                            }
                        }
                    }
                    IslandField(placeholder: "直接回复 Manus…", text: $drafts.reply, symbol: "paperplane.fill", tint: fishOrange, scale: s) {
                        manus.answer(card, text: drafts.reply)
                        drafts.reply = ""
                    }
                }
            default:
                HStack {
                    Text("这个操作需要在 Manus 里处理").font(.system(size: 10.5 * s)).foregroundStyle(meowIvory.opacity(0.5))
                    Spacer()
                    if let url = card.url { IslandButton(title: "打开 Manus", symbol: "arrow.up.right", tint: manusBlue, highlighted: true, scale: s) { actions.open(url) } }
                }
            }
        }
    }

    private var textTools: some View {
        VStack(alignment: .leading, spacing: 7 * s) {
            HStack(spacing: 6 * s) {
                Image(systemName: "text.quote").foregroundStyle(manusBlue)
                Text((brain.droppedText ?? "").replacingOccurrences(of: "\n", with: " "))
                    .foregroundStyle(meowIvory.opacity(0.6))
                    .lineLimit(1)
                Spacer(minLength: 4)
                Button { brain.clearTool() } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(meowIvory.opacity(0.4))
                }
                .buttonStyle(PressableStyle())
            }
            .font(.system(size: 11 * s, weight: .medium))
            HStack(spacing: 6 * s) {
                ForEach(TextTool.allCases) { tool in
                    IslandButton(title: tool.title, symbol: brain.toolBusy == tool ? "hourglass" : tool.symbol, tint: manusBlue,
                                 highlighted: brain.toolResult?.tool == tool, scale: s) {
                        if let text = brain.droppedText { brain.run(tool, on: text) }
                    }
                    .disabled(brain.toolBusy != nil || brain.droppedText == nil)
                }
            }
            ScrollView(showsIndicators: false) {
                Text(brain.toolBusy != nil ? "\(settings.displayName)正在请 Manus 帮忙…" : (brain.toolResult?.text ?? "选一个功能，交给 Manus 处理这段文字"))
                    .font(.system(size: 11.5 * s, weight: .medium, design: .rounded))
                    .foregroundStyle(meowIvory.opacity(brain.toolResult == nil ? 0.4 : 0.9))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 8 * s)
            if let result = brain.toolResult?.text {
                HStack {
                    Spacer()
                    IslandButton(title: "复制结果", symbol: "doc.on.doc", tint: manusBlue, scale: s) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(result, forType: .string)
                    }
                }
            }
        }
    }

    private func color(_ status: String) -> Color {
        switch status {
        case "running": return manusBlue
        case "waiting": return fishOrange
        case "error": return meowAlert
        default: return meowSage
        }
    }
}

struct TintedLabel: LabelStyle {
    let tint: Color
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.icon.foregroundStyle(tint)
            configuration.title
        }
    }
}

// MARK: Focus and calendar

struct FocusPage: View {
    @ObservedObject var companion: CompanionStore
    @ObservedObject var calendar: CalendarStore
    @ObservedObject var settings: SettingsStore
    let theme: Color
    let scale: CGFloat
    let actions: IslandActions
    private var s: CGFloat { scale }

    var body: some View {
        HStack(alignment: .top, spacing: 12 * s) {
            VStack(alignment: .leading, spacing: 8 * s) {
                HStack(spacing: 10 * s) {
                    ZStack {
                        Circle().stroke(meowIvory.opacity(0.1), lineWidth: 6 * s)
                        Circle()
                            .trim(from: 0, to: companion.focus == .idle ? 0.0001 : companion.focusProgress)
                            .stroke(theme, style: StrokeStyle(lineWidth: 4 * s, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .animation(.linear(duration: 1), value: companion.focusProgress)
                        Text(CompanionStore.clock(companion.focusRemaining))
                            .font(.system(size: 15 * s, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(meowIvory)
                    }
                    .frame(width: 74 * s, height: 74 * s)
                    VStack(alignment: .leading, spacing: 6 * s) {
                        HStack(spacing: 4 * s) {
                            ForEach(CompanionStore.presets, id: \.self) { minutes in
                                Button { companion.focusMinutes = minutes } label: {
                                    Text("\(minutes)")
                                        .font(.system(size: 10 * s, weight: .bold, design: .rounded))
                                        .frame(width: 26 * s, height: 21 * s)
                                        .overlay(alignment: .bottom) { if companion.focusMinutes == minutes { Capsule().fill(theme).frame(height: 2 * s) } }
                                        .foregroundStyle(companion.focusMinutes == minutes ? theme : meowIvory.opacity(0.65))
                                }
                                .buttonStyle(PressableStyle())
                                .disabled(companion.focus != .idle)
                                .opacity(companion.focus == .idle || companion.focusMinutes == minutes ? 1 : 0.4)
                            }
                        }
                        HStack(spacing: 5 * s) {
                            IslandButton(title: focusButtonTitle, symbol: companion.isFocusing ? "pause.fill" : "play.fill", tint: theme, highlighted: true, scale: s) { companion.toggleFocus() }
                            if companion.focus != .idle {
                                IslandButton(title: nil, symbol: "stop.fill", tint: theme, scale: s) { companion.stopFocus() }
                            }
                        }
                    }
                }
                Text("今日 \(companion.focusDoneToday) 个番茄 · 专注 \(CompanionStore.duration(companion.focusSecondsToday))")
                    .font(.system(size: 10 * s, weight: .medium, design: .rounded))
                    .foregroundStyle(meowIvory.opacity(0.45))
                    .lineLimit(1)
            }
            .fixedSize(horizontal: true, vertical: false)

            Rectangle().fill(meowIvory.opacity(0.08)).frame(width: 1)

            VStack(alignment: .leading, spacing: 5 * s) {
                Label("今天的日程", systemImage: "calendar")
                    .font(.system(size: 11 * s, weight: .bold, design: .rounded))
                    .foregroundStyle(meowIvory.opacity(0.75))
                if !settings.calendarEnabled {
                    Text("日程提醒已关闭").font(.system(size: 10.5 * s)).foregroundStyle(meowIvory.opacity(0.4))
                } else if !calendar.authorized {
                    Button { calendar.requestAccess() } label: {
                        Text("允许读取日历 →").font(.system(size: 10.5 * s, weight: .semibold)).foregroundStyle(theme)
                    }
                    .buttonStyle(PressableStyle())
                } else if calendar.today.isEmpty {
                    Text("今天剩下的时间都是你的").font(.system(size: 10.5 * s)).foregroundStyle(meowIvory.opacity(0.4))
                } else {
                    ForEach(Array(calendar.today.prefix(4).enumerated()), id: \.offset) { _, meeting in
                        HStack(spacing: 6 * s) {
                            Text(meeting.start, format: .dateTime.hour().minute())
                                .font(.system(size: 10 * s, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(meeting.start <= Date() ? meowAlert.opacity(0.9) : theme)
                            Text(meeting.title)
                                .font(.system(size: 10.5 * s, weight: .medium))
                                .foregroundStyle(meowIvory.opacity(0.85))
                                .lineLimit(1)
                            Spacer(minLength: 2)
                            if let url = meeting.url {
                                Button { actions.open(url) } label: {
                                    Text("加入").font(.system(size: 9.5 * s, weight: .bold)).padding(.horizontal, 6 * s).frame(height: 17 * s)
                                        .background(meowAlert.opacity(0.25), in: Capsule()).foregroundStyle(meowAlert)
                                }
                                .buttonStyle(PressableStyle())
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var focusButtonTitle: String {
        switch companion.focus {
        case .idle: return "开始专注"
        case .running: return "暂停"
        case .paused: return "继续"
        }
    }
}

// MARK: Today and diary

struct TodayPage: View {
    @ObservedObject var companion: CompanionStore
    @ObservedObject var brain: CatBrain
    @ObservedObject var settings: SettingsStore
    let theme: Color
    let scale: CGFloat
    private var s: CGFloat { scale }

    var body: some View {
        VStack(alignment: .leading, spacing: 7 * s) {
            HStack(alignment: .firstTextBaseline, spacing: 6 * s) {
                Text("今天一起度过").font(.system(size: 11 * s, weight: .medium)).foregroundStyle(meowIvory.opacity(0.55))
                Text(CompanionStore.duration(companion.todayTotal)).font(.system(size: 15 * s, weight: .bold, design: .rounded)).foregroundStyle(theme)
                Spacer()
                ForEach(PetState.allCases.filter { companion.seconds(for: $0) >= 60 }) { state in
                    HStack(spacing: 2 * s) {
                        Circle().fill(state.theme).frame(width: 5 * s, height: 5 * s)
                        Text(state.shortTitle)
                    }
                    .font(.system(size: 9 * s, weight: .medium))
                    .foregroundStyle(meowIvory.opacity(0.5))
                }
            }
            StackedBar(companion: companion, scale: s).frame(height: 8 * s)

            VStack(alignment: .leading, spacing: 5 * s) {
                HStack(spacing: 5 * s) {
                    Image(systemName: "book.closed.fill").foregroundStyle(PetState.study.theme)
                    Text(brain.todayDiary?.title ?? brain.diaries.first?.title ?? "\(settings.displayName)的日记")
                        .foregroundStyle(meowIvory.opacity(0.9))
                        .lineLimit(1)
                    Spacer()
                    if !brain.diaries.isEmpty {
                        Button { brain.openDiaryFolder() } label: {
                            Text("全部 \(brain.diaries.count) 篇").foregroundStyle(meowIvory.opacity(0.4))
                        }
                        .buttonStyle(PressableStyle())
                    }
                }
                .font(.system(size: 11.5 * s, weight: .bold, design: .rounded))
                ScrollView(showsIndicators: false) {
                    Text(diaryText)
                        .font(.system(size: 11 * s, weight: .medium, design: .rounded))
                        .foregroundStyle(meowIvory.opacity(brain.todayDiary == nil && brain.diaries.isEmpty ? 0.4 : 0.78))
                        .lineSpacing(2)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if brain.todayDiary == nil {
                    HStack {
                        Spacer()
                        IslandButton(title: brain.diaryBusy ? "正在写…" : "现在就写今天的日记", symbol: "pencil.line", tint: PetState.study.theme, highlighted: true, scale: s) { brain.writeDiary() }
                            .disabled(brain.diaryBusy || !brain.available)
                            .opacity(brain.available ? 1 : 0.4)
                    }
                }
            }
            .padding(.top, 12 * s)
            .frame(maxHeight: .infinity)
        }
    }

    private var diaryText: String {
        if let today = brain.todayDiary { return today.content }
        if !brain.available { return "连接 Manus 后，\(settings.displayName)每天晚上 9 点会根据今天的统计写一篇小日记。" }
        if let last = brain.diaries.first { return "（\(last.day)）\(last.content)" }
        return "今天的日记还没写，晚上 9 点后\(settings.displayName)会自动写；也可以现在让她写。"
    }
}
