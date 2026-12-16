import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
struct NoirToolsPage: View {
    let ctx: NoirPageContext
    @ObservedObject private var model: IslandModel
    @ObservedObject private var tools: ToolsStore
    @ObservedObject private var settings: SettingsStore
    @ObservedObject private var drafts: IslandDrafts
    @Namespace private var selection
    @FocusState private var todoFocused: Bool
    @FocusState private var noteFocused: Bool
    @State private var shelfPage = 0
    @State private var clipsPage = 0
    @State private var todoPage = 0
    @State private var launchPage = 0

    init(ctx: NoirPageContext) {
        self.ctx = ctx
        _model = ObservedObject(wrappedValue: ctx.model)
        _tools = ObservedObject(wrappedValue: ctx.env.tools)
        _settings = ObservedObject(wrappedValue: ctx.env.settings)
        _drafts = ObservedObject(wrappedValue: IslandDrafts.shared)
    }

    private var s: CGFloat { ctx.scale }
    private var contentHeight: CGFloat { max(0, ctx.size.height - 32 * s) }
    private var apps: [URL] { tools.launcher }
    private var launcherCapacity: Int { max(1, Int((ctx.size.width + 8 * s) / (58 * s + 8 * s))) }
    private var clipboardEnabled: Bool { UIReview.isEnabled || settings.clipboardHistory }
    private var canAddTodo: Bool {
        !drafts.todo.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8 * s) {
            tabs
            ZStack(alignment: .topLeading) {
                content
                    .id(model.toolTab)
                    .transition(ctx.reducedMotion ? .identity : .asymmetric(
                        insertion: .opacity.combined(with: .offset(x: 8 * s * model.toolDirection)),
                        removal: .opacity.combined(with: .offset(x: -8 * s * model.toolDirection))))
            }
            .frame(width: ctx.size.width, height: contentHeight, alignment: .topLeading)
            .clipped()
            .animation(ctx.reducedMotion ? nil : .easeOut(duration: 0.18), value: model.toolTab)
        }
        .foregroundStyle(Noir.text)
        .frame(width: ctx.size.width, height: ctx.size.height, alignment: .topLeading)
        .clipped()
        .transaction { transaction in
            if ctx.reducedMotion {
                transaction.animation = nil
                transaction.disablesAnimations = true
            }
        }
    }

    private var tabs: some View {
        HStack(spacing: 4 * s) {
            ForEach(ToolTab.allCases) { tab in
                Button {
                    todoFocused = false
                    noteFocused = false
                    withAnimation(ctx.reducedMotion ? nil : Noir.snappy) {
                        ctx.actions.setToolTab(tab)
                    }
                } label: {
                    HStack(spacing: 4 * s) {
                        Image(systemName: tab.symbol).font(Noir.micro(s))
                        Text(tab.title).font(Noir.caption(s)).noirLines()
                    }
                    .foregroundStyle(model.toolTab == tab ? Noir.text : Noir.secondary)
                    .frame(maxWidth: .infinity).frame(height: 24 * s)
                    .contentShape(Capsule())
                    .background {
                        if model.toolTab == tab {
                            Capsule().fill(Noir.fillHover)
                                .matchedGeometryEffect(id: "tools-selection", in: selection)
                        }
                    }
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity)
                .accessibilityAddTraits(model.toolTab == tab ? .isSelected : [])
            }
        }
        .frame(height: 24 * s)
        .animation(ctx.reducedMotion ? nil : Noir.snappy, value: model.toolTab)
    }

    @ViewBuilder private var content: some View {
        switch model.toolTab {
        case .shelf: shelf
        case .clips: clips
        case .note: note
        case .todo: todo
        case .launch: launch
        }
    }

    private var shelf: some View {
        let visible = pageItems(tools.shelf, page: shelfPage, capacity: 14)
        return VStack(alignment: .leading, spacing: 8 * s) {
            HStack(spacing: 8 * s) {
                Text("\(tools.shelf.count) 个文件").font(Noir.caption(s)).noirLines()
                NoirOverflow(hidden: tools.shelf.count - visible.count, scale: s)
                Spacer(minLength: 0)
                NoirChip(title: "全部投送", symbol: "airplayaudio", selected: false, scale: s) {
                    tools.airDrop(tools.shelf)
                }
                .disabled(tools.shelf.isEmpty)
                pager(total: tools.shelf.count, capacity: 14, page: $shelfPage)
                Menu {
                    Button("全部隔空投送") { tools.airDrop(tools.shelf) }
                        .disabled(tools.shelf.isEmpty)
                    Button("清空暂存", role: .destructive) { tools.clearShelf() }
                        .disabled(tools.shelf.isEmpty)
                } label: { moreGlyph }
                .menuStyle(.borderlessButton).menuIndicator(.hidden)
                .fixedSize().help("暂存操作")
            }
            .frame(height: 24 * s)
            if tools.shelf.isEmpty {
                empty("tray.and.arrow.down", title: "把文件拖到小岛上", detail: "拖出即可使用，也能双击打开或隔空投送。")
                    .frame(height: 130 * s)
            } else {
                NoirToolsPageIconGrid(items: visible, width: ctx.size.width, scale: s) { item in
                    shelfIcon(item)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func shelfIcon(_ item: ShelfItem) -> some View {
        NoirToolsPageFileIcon(image: item.icon, name: item.name, scale: s)
            .opacity(item.exists ? 1 : 0.4)
            .contentShape(Rectangle())
            .onDrag { NSItemProvider(contentsOf: item.url) ?? NSItemProvider() }
            .onTapGesture(count: 2) { tools.open(item) }
            .contextMenu {
                Button("打开") { tools.open(item) }
                Button("在访达中显示") { tools.reveal(item) }
                Button("隔空投送") { tools.airDrop([item]) }
                Divider()
                Button("从暂存移除", role: .destructive) { tools.removeFromShelf(item) }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(item.name)
            .accessibilityAction(named: Text("打开")) { tools.open(item) }
            .accessibilityAction(named: Text("在访达中显示")) { tools.reveal(item) }
            .accessibilityAction(named: Text("隔空投送")) { tools.airDrop([item]) }
            .accessibilityAction(named: Text("移除")) { tools.removeFromShelf(item) }
            .help("\(item.name) · 拖出使用，双击打开，右键更多")
    }

    private var clips: some View {
        let visible = pageItems(tools.clips, page: clipsPage, capacity: 4)
        return VStack(alignment: .leading, spacing: 8 * s) {
            HStack(spacing: 8 * s) {
                Text(clipboardEnabled ? "点一下，再次复制" : "剪贴板历史已关闭")
                    .font(Noir.caption(s)).foregroundStyle(Noir.secondary).noirLines()
                if clipboardEnabled {
                    NoirOverflow(hidden: tools.clips.count - visible.count, scale: s)
                }
                Spacer(minLength: 0)
                if clipboardEnabled {
                    pager(total: tools.clips.count, capacity: 4, page: $clipsPage)
                }
                Menu {
                    Button("清空剪贴板历史", role: .destructive) { tools.clearClips() }
                        .disabled(tools.clips.isEmpty)
                    Button("工具设置…", action: ctx.actions.openSettings)
                } label: { moreGlyph }
                .menuStyle(.borderlessButton).menuIndicator(.hidden)
                .fixedSize().help("剪贴板操作")
            }
            .frame(height: 24 * s)
            if !clipboardEnabled {
                VStack(alignment: .leading, spacing: 10 * s) {
                    empty("doc.on.clipboard", title: "留住常用的文字", detail: "在设置的「工具」中启用剪贴板历史。")
                    NoirChip(title: "打开设置", symbol: "gearshape", selected: true, scale: s,
                             action: ctx.actions.openSettings)
                }
                .frame(height: 120 * s, alignment: .topLeading)
            } else if tools.clips.isEmpty {
                empty("doc.on.clipboard", title: "复制过的文字会在这里等你", detail: "密码管理器标记的私密内容不会记录。")
                    .frame(height: 120 * s)
            } else {
                VStack(spacing: 0) {
                    ForEach(visible) { clip in
                        clipRow(clip)
                    }
                }
                .frame(height: 120 * s, alignment: .top)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func clipRow(_ clip: ClipItem) -> some View {
        HStack(spacing: 6 * s) {
            Button { tools.copy(clip.text) } label: {
                HStack(spacing: 8 * s) {
                    Image(systemName: "doc.on.doc").font(Noir.caption(s))
                        .foregroundStyle(Noir.tertiary)
                    Text(clip.text.replacingOccurrences(of: "\n", with: " "))
                        .font(Noir.callout(s)).foregroundStyle(Noir.text).noirLines()
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(clip.date, style: .relative)
                        .font(Noir.micro(s)).foregroundStyle(Noir.tertiary)
                        .lineLimit(1).truncationMode(.tail).frame(width: 70 * s, alignment: .trailing)
                }
                .frame(height: 30 * s).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(clip.text)
            NoirIconButton(symbol: "xmark", size: 24 * s, glyph: 9 * s,
                           tint: Noir.tertiary, help: "删除这条记录") { tools.removeClip(clip) }
        }
        .frame(height: 30 * s)
        .contextMenu {
            Button("复制") { tools.copy(clip.text) }
            Button("删除", role: .destructive) { tools.removeClip(clip) }
            Button("清空全部", role: .destructive) { tools.clearClips() }
        }
    }

    private var note: some View {
        VStack(alignment: .leading, spacing: 10 * s) {
            HStack(alignment: .firstTextBaseline, spacing: 8 * s) {
                Text("随手一记").font(Noir.caption(s)).foregroundStyle(Noir.secondary).noirLines()
                Text(tools.note.isEmpty ? "自动保存" : "\(tools.note.count) 字 · 自动保存")
                    .font(Noir.micro(s)).foregroundStyle(Noir.tertiary).noirLines()
                Spacer(minLength: 0)
                if noteFocused {
                    Button("完成") { noteFocused = false }
                        .font(Noir.caption(s)).foregroundStyle(Noir.text)
                        .buttonStyle(NoirPressStyle())
                        .transition(.opacity)
                }
            }
            .frame(height: 20 * s)
            HStack(alignment: .top, spacing: 12 * s) {
                Capsule()
                    .fill(noteFocused ? Noir.text.opacity(0.7) : Noir.text.opacity(0.14))
                    .frame(width: 2 * s)
                    .animation(.easeOut(duration: 0.18), value: noteFocused)
                TextField("", text: $tools.note,
                          prompt: Text("随手记点什么…").foregroundStyle(Noir.tertiary),
                          axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(Noir.body(s)).foregroundStyle(Noir.text)
                    .lineSpacing(5 * s)
                    .lineLimit(5...5).truncationMode(.tail)
                    .focused($noteFocused)
                    .onSubmit { noteFocused = false }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .accessibilityLabel("速记，自动保存")
            }
            .frame(height: 128 * s, alignment: .topLeading)
            .contentShape(Rectangle())
            .onTapGesture { noteFocused = true }
            .clipped()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var todo: some View {
        let all = tools.undatedTodos
        let visible = pageItems(all, page: todoPage, capacity: 4)
        return VStack(alignment: .leading, spacing: 6 * s) {
            HStack(spacing: 6 * s) {
                HStack(spacing: 4 * s) {
                    Image(systemName: tools.remindersLinked ? "checklist" : "iphone.slash")
                        .font(Noir.caption(s)).foregroundStyle(tools.remindersLinked ? Noir.rimSoft : Noir.faint)
                        .help(tools.remindersLinked ? "已同步到“提醒事项”" : "仅保存在本机，可在右侧菜单接入“提醒事项”")
                    TextField(tools.remindersLinked ? "添加到提醒事项，回车确认" : "添加待办，回车确认", text: $drafts.todo)
                        .textFieldStyle(.plain)
                        .font(Noir.callout(s)).foregroundStyle(Noir.text)
                        .lineLimit(1).truncationMode(.tail)
                        .focused($todoFocused)
                        .onSubmit { if canAddTodo { addTodo() } }
                    NoirIconButton(symbol: "plus", size: 26 * s, glyph: 12 * s,
                                   tint: canAddTodo ? Noir.rim : Noir.tertiary, help: "添加待办") {
                        addTodo()
                    }
                    .disabled(!canAddTodo)
                }
                .padding(.leading, 10 * s).padding(.trailing, 2 * s)
                .frame(height: 30 * s)
                .noirGlass(RoundedRectangle(cornerRadius: 9 * s, style: .continuous))
                NoirOverflow(hidden: all.count - visible.count, scale: s)
                    .fixedSize(horizontal: true, vertical: false)
                pager(total: all.count, capacity: 4, page: $todoPage)
                Menu {
                    Text("\(all.filter { !$0.done }.count) 项待完成")
                    if tools.remindersLinked {
                        Button("在“提醒事项”中打开") { tools.launch(URL(fileURLWithPath: "/System/Applications/Reminders.app")) }
                        Button("刷新") { tools.reloadReminders() }
                        Button("断开提醒事项（不删除系统提醒）") { tools.disconnectReminders() }
                    } else {
                        Button("接入苹果“提醒事项”") { tools.connectReminders() }
                    }
                    Divider()
                    Button(tools.remindersLinked ? "隐藏今天已完成" : "清除已完成", role: tools.remindersLinked ? nil : .destructive) { tools.clearUndatedDone() }
                        .disabled(!all.contains(where: \.done))
                    Button("工具设置…", action: ctx.actions.openSettings)
                } label: { moreGlyph }
                .menuStyle(.borderlessButton).menuIndicator(.hidden)
                .fixedSize().help("待办操作")
            }
            .frame(height: 30 * s)
            if all.isEmpty {
                VStack(spacing: 8 * s) {
                    empty("checklist", title: tools.todos.isEmpty ? "一件一件，慢慢来" : "没有无日期的待办",
                          detail: "写下要做的事，回车或点加号添加。")
                    if !tools.remindersLinked && !UIReview.isEnabled {
                        Button { tools.connectReminders() } label: {
                            Label("接入苹果“提醒事项”", systemImage: "checklist").font(Noir.caption(s)).foregroundStyle(Noir.text)
                                .padding(.horizontal, 12 * s).frame(height: 26 * s).background(Capsule().fill(Noir.fillHover))
                        }.buttonStyle(NoirPressStyle())
                    }
                }
                .frame(height: 120 * s)
            } else {
                VStack(spacing: 0) {
                    ForEach(visible) { item in
                        HStack(spacing: 7 * s) {
                            NoirIconButton(symbol: item.done ? "checkmark.circle.fill" : "circle",
                                           size: 26 * s, glyph: 14 * s,
                                           tint: item.done ? Noir.rim : Noir.secondary,
                                           help: item.done ? "标记未完成" : "标记完成") { tools.toggleTodo(item) }
                            Text(item.text).font(Noir.callout(s))
                                .strikethrough(item.done)
                                .foregroundStyle(item.done ? Noir.tertiary : Noir.text)
                                .noirLines().frame(maxWidth: .infinity, alignment: .leading)
                                .help(item.listName.map { "\(item.text) · \($0)" } ?? item.text)
                            NoirIconButton(symbol: "xmark", size: 24 * s, glyph: 9 * s,
                                           tint: Noir.tertiary, help: "删除待办") { tools.removeTodo(item) }
                        }
                        .frame(height: 30 * s)
                    }
                }
                .frame(height: 120 * s, alignment: .top)
            }
            HStack(spacing: 4 * s) {
                Text("有日期的提醒在专注页")
                    .font(Noir.micro(s)).foregroundStyle(Noir.tertiary).noirLines()
                Spacer(minLength: 0)
                if let message = tools.remindersMessage {
                    Image(systemName: "info.circle").font(Noir.micro(s))
                        .foregroundStyle(Noir.secondary).help(message)
                        .accessibilityLabel(message)
                }
            }
            .frame(height: 12 * s)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var launch: some View {
        let all = apps
        let capacity = launcherCapacity
        let visible = pageItems(all, page: launchPage, capacity: capacity)
        let running = tools.runningLauncherApps
        return VStack(alignment: .leading, spacing: 6 * s) {
            VStack(alignment: .leading, spacing: 4 * s) {
                HStack(spacing: 8 * s) {
                    Text("常用应用").font(Noir.caption(s)).noirLines()
                    NoirOverflow(hidden: all.count - visible.count, scale: s)
                    Spacer(minLength: 0)
                    pager(total: all.count, capacity: capacity, page: $launchPage)
                    Button(action: ctx.actions.openSettings) {
                        Label("管理", systemImage: "plus").font(Noir.caption(s))
                            .foregroundStyle(Noir.secondary)
                            .padding(.horizontal, 8 * s).frame(height: 20 * s)
                            .background(Capsule().fill(Noir.fillHover))
                    }
                    .buttonStyle(.plain).help("管理常用应用")
                }
                .frame(height: 20 * s)
                if all.isEmpty {
                    launchEmpty("点「管理」，添加常用应用")
                } else {
                    launchRow(visible) { url in
                        Button {
                            tools.launch(url)
                            if !UIReview.isEnabled { ctx.actions.collapse() }
                        } label: {
                            launchIcon(NSWorkspace.shared.icon(forFile: url.path), name: appName(url), size: 46 * s)
                        }
                        .buttonStyle(.plain).help(appName(url))
                    }
                }
            }
            VStack(alignment: .leading, spacing: 4 * s) {
                HStack(spacing: 8 * s) {
                    Text("正在运行").font(Noir.caption(s)).noirLines()
                    NoirOverflow(hidden: running.count - min(running.count, capacity), scale: s)
                    Spacer(minLength: 0)
                    Text("点按切换 · 右键退出").font(Noir.micro(s))
                        .foregroundStyle(Noir.tertiary).noirLines()
                }
                .frame(height: 20 * s)
                if running.isEmpty {
                    launchEmpty("其他正在运行的应用会显示在这里")
                } else {
                    launchRow(Array(running.prefix(capacity))) { app in
                        Button {
                            tools.activate(app)
                            if !UIReview.isEnabled { ctx.actions.collapse() }
                        } label: {
                            launchIcon(app.icon, name: app.name, size: 40 * s)
                        }
                        .buttonStyle(.plain).help(app.name)
                        .contextMenu {
                            Button("切换到应用") { tools.activate(app) }
                            Button("退出") { tools.quit(app) }
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func launchRow<Item, Cell: View>(_ items: [Item], @ViewBuilder cell: @escaping (Item) -> Cell) -> some View {
        let capacity = launcherCapacity
        let width = max(0, (ctx.size.width - CGFloat(capacity - 1) * 8 * s) / CGFloat(capacity))
        return HStack(spacing: 8 * s) {
            ForEach(0..<capacity, id: \.self) { index in
                Group {
                    if index < items.count { cell(items[index]) }
                    else { Color.clear }
                }
                .frame(width: width, height: 60 * s, alignment: .top)
            }
        }
        .frame(width: ctx.size.width, height: 60 * s, alignment: .topLeading)
    }

    private func launchIcon(_ image: NSImage, name: String, size: CGFloat) -> some View {
        VStack(spacing: 2 * s) {
            Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
                .frame(width: size, height: size)
                .frame(height: 46 * s, alignment: .center)
            Text(name).font(Noir.micro(s)).foregroundStyle(Noir.secondary)
                .noirLines().frame(maxWidth: .infinity).frame(height: 12 * s)
        }
        .frame(maxWidth: .infinity).frame(height: 60 * s, alignment: .top)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore).accessibilityLabel(name)
    }

    private func launchEmpty(_ text: String) -> some View {
        Text(text).font(Noir.callout(s)).foregroundStyle(Noir.tertiary).noirLines()
            .frame(maxWidth: .infinity, alignment: .leading).frame(height: 60 * s)
    }

    private var moreGlyph: some View {
        Image(systemName: "ellipsis").font(Noir.body(s))
            .foregroundStyle(Noir.secondary).frame(width: 24 * s, height: 24 * s)
            .contentShape(Rectangle())
    }

    private func empty(_ symbol: String, title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 7 * s) {
            Image(systemName: symbol).font(Noir.numeral(22 * s))
                .foregroundStyle(Noir.tertiary).frame(height: 26 * s)
            Text(title).font(Noir.body(s)).foregroundStyle(Noir.secondary).noirLines()
            Text(detail).font(Noir.caption(s)).foregroundStyle(Noir.tertiary).noirLines(2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private func addTodo() {
        guard canAddTodo else { return }
        tools.addTodo(drafts.todo)
        drafts.todo = ""
        todoPage = 0
    }

    private func appName(_ url: URL) -> String {
        FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }

    private func pageIndex(total: Int, page: Int, capacity: Int) -> Int {
        min(max(0, page), max(0, (total - 1) / capacity))
    }

    private func pageItems<Item>(_ items: [Item], page: Int, capacity: Int) -> [Item] {
        let start = pageIndex(total: items.count, page: page, capacity: capacity) * capacity
        return Array(items.dropFirst(start).prefix(capacity))
    }

    private func pager(total: Int, capacity: Int, page: Binding<Int>) -> some View {
        let current = pageIndex(total: total, page: page.wrappedValue, capacity: capacity)
        return NoirToolsPagePager(page: current, pages: max(1, (total + capacity - 1) / capacity), scale: s,
                                  previous: { page.wrappedValue = max(0, current - 1) },
                                  next: { page.wrappedValue = current + 1 })
    }
}

private struct NoirToolsPagePager: View {
    let page: Int
    let pages: Int
    let scale: CGFloat
    let previous: () -> Void
    let next: () -> Void

    var body: some View {
        if pages > 1 {
            HStack(spacing: 0) {
                NoirIconButton(symbol: "chevron.left", size: 22 * scale, glyph: 9 * scale,
                               tint: Noir.secondary, help: "上一页") { previous() }
                    .disabled(page == 0)
                Text("\(page + 1)/\(pages)").font(Noir.micro(scale))
                    .monospacedDigit().foregroundStyle(Noir.tertiary)
                    .lineLimit(1).truncationMode(.tail).frame(width: 32 * scale)
                    .accessibilityLabel("第 \(page + 1) 页，共 \(pages) 页")
                NoirIconButton(symbol: "chevron.right", size: 22 * scale, glyph: 9 * scale,
                               tint: Noir.secondary, help: "下一页") { next() }
                    .disabled(page >= pages - 1)
            }
            .frame(width: 76 * scale, height: 24 * scale)
        }
    }
}

private struct NoirToolsPageIconGrid<Item, Cell: View>: View {
    let items: [Item]
    let width: CGFloat
    let scale: CGFloat
    let cell: (Item) -> Cell
    private var cellWidth: CGFloat { max(0, (width - 48 * scale) / 7) }

    var body: some View {
        VStack(spacing: 6 * scale) {
            ForEach(0..<2, id: \.self) { row in
                HStack(spacing: 8 * scale) {
                    ForEach(0..<7, id: \.self) { column in
                        let index = row * 7 + column
                        Group {
                            if index < items.count { cell(items[index]) }
                            else { Color.clear }
                        }
                        .frame(width: cellWidth, height: 62 * scale, alignment: .top)
                    }
                }
                .frame(height: 62 * scale, alignment: .top)
            }
        }
        .frame(width: width, height: 130 * scale, alignment: .topLeading)
    }
}

private struct NoirToolsPageFileIcon: View {
    let image: NSImage
    let name: String
    let scale: CGFloat

    var body: some View {
        VStack(spacing: 4 * scale) {
            Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
                .frame(width: 40 * scale, height: 40 * scale)
            Text(name).font(Noir.micro(scale)).foregroundStyle(Noir.secondary)
                .noirLines().frame(maxWidth: .infinity).frame(height: 14 * scale)
        }
        .frame(maxWidth: .infinity).frame(height: 62 * scale, alignment: .top)
    }
}
