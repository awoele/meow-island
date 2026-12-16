import AppKit
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let env: MeowEnv
    var onVisibilityChanged: ((Bool) -> Void)?
    init(env: MeowEnv) { self.env = env; super.init() }
    func show() {
        onVisibilityChanged?(true)
        if window == nil {
            let host = NSHostingController(rootView: SettingsView(env: env))
            host.sizingOptions = []
            let window = NSWindow(contentViewController: host)
            window.title = "喵岛设置"
            window.delegate = self
            window.styleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.backgroundColor = .black
            window.appearance = NSAppearance(named: .darkAqua)
            window.isReleasedWhenClosed = false
            window.setFrame(NSRect(x: 0, y: 0, width: 860, height: 640), display: false)
            window.maxSize = NSSize(width: 860, height: 640)
            window.center()
            self.window = window
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
    func windowWillClose(_ notification: Notification) { onVisibilityChanged?(false) }
    func windowDidMiniaturize(_ notification: Notification) { onVisibilityChanged?(false) }
    func windowDidDeminiaturize(_ notification: Notification) { onVisibilityChanged?(true) }
}

@MainActor
final class FormDraft: ObservableObject {
    static let shared = FormDraft()
    @Published var idea = ""
    @Published var target: PetState = .chill
    @Published var key = ""
    @Published var keyMessage: String?
    @Published var verifying = false
}

@MainActor
final class SettingsUIState: ObservableObject {
    @Published var message: String?
    @Published var busy = false
    @Published var launchAtLogin = SMAppService.mainApp.status == .enabled
    @Published var launchMessage: String?
}

struct SettingsView: View {
    let env: MeowEnv
    @StateObject private var ui = SettingsUIState()
    @State private var selectedTab = Int(CommandLine.arguments.first(where: { $0.hasPrefix("--settings-tab=") }).map { String($0.dropFirst(15)) } ?? "0") ?? 0
    private let titles = ["我的小猫", "软件规则", "提醒", "工具与音乐", "Manus 与 AI", "语音与陪伴", "外观", "通用"]
    private let symbols = ["pawprint", "square.grid.2x2", "bell.badge", "tray.full", "sparkles", "mic", "paintpalette", "gearshape"]
    private let subtitles = ["你的伙伴，你的模样。", "每个软件，都有它的陪伴方式。", "重要的事，轻轻提醒。", "顺手的小工具，刚好的背景音乐。", "连接你的 Agent，也照顾你的小猫。", "听你说，也懂得安静。", "让小岛，恰好适合你的屏幕。", "启动、切换与隐私。"]
    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 24) {
                HStack(spacing: 9) {
                    NoirKnob(diameter: 30, lit: true) {
                        Image(systemName: "pawprint.fill").font(.system(size: 13)).foregroundStyle(Noir.rim)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("喵岛").font(Noir.headline(1)).foregroundStyle(Noir.text)
                        Text("MEOW ISLAND").font(Noir.micro(1)).foregroundStyle(Noir.tertiary)
                    }
                }.padding(.horizontal, 9)
                VStack(spacing: 5) {
                    ForEach(0..<8) { index in
                        NoirSettingsSidebarItem(title: titles[index], symbol: symbols[index], selected: selectedTab == index) { selectedTab = index }.tag(index)
                    }
                }
                Spacer(minLength: 0)
                Text("安静地，陪着你。").font(Noir.caption(1)).foregroundStyle(Noir.faint).padding(.leading, 12)
            }
            .padding(.horizontal, 12).padding(.top, 40).padding(.bottom, 24)
            .frame(width: 180, height: 640).background(Noir.canvas)
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(titles[min(7, max(0, selectedTab))]).font(Noir.display(1)).foregroundStyle(Noir.text)
                    Text(subtitles[min(7, max(0, selectedTab))]).font(Noir.callout(1)).foregroundStyle(Noir.tertiary)
                }
                tabContent.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .padding(.horizontal, 24).padding(.top, 36).padding(.bottom, 20)
            .frame(width: 680, height: 640, alignment: .topLeading)
        }
        .frame(width: 860, height: 640).background(Noir.canvas).preferredColorScheme(.dark)
        .ignoresSafeArea()
        .font(Noir.body(1)).foregroundStyle(Noir.text).tint(Noir.rim).accentColor(Noir.rim)
        .toggleStyle(.switch).controlSize(.small)
        .buttonStyle(NoirSettingsButtonStyle()).textFieldStyle(NoirSettingsFieldStyle())
    }
    @ViewBuilder private var tabContent: some View {
        switch selectedTab {
        case 0: MyCatTab(settings: env.settings, assets: env.assets, brain: env.brain, ui: ui).tag(0)
        case 1: RulesTab(settings: env.settings, pet: env.pet, brain: env.brain).tag(1)
        case 2: RemindersTab(settings: env.settings, notifications: env.notifications, calendar: env.calendar).tag(2)
        case 3: ToolsSettingsTab(settings: env.settings).tag(3)
        case 4: ManusTab(settings: env.settings, manus: env.manus, companion: env.companion, brain: env.brain).tag(4)
        case 5: VoiceSettingsTab(settings: env.settings, voice: env.voice, attention: env.attention).tag(5)
        case 6: AppearanceTab(settings: env.settings).tag(6)
        case 7: GeneralTab(settings: env.settings, assets: env.assets, ui: ui).tag(7)
        default: EmptyView()
        }
    }
}

// MARK: My cat
struct MyCatTab: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var assets: AssetStore
    @ObservedObject var brain: CatBrain
    @ObservedObject var ui: SettingsUIState
    @ObservedObject var form = FormDraft.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            NoirSettingsSection(title: "角色 · 导入我的小猫") {
                HStack(spacing: 14) {
                    Picker("显示的小猫", selection: $settings.useCustomCat) {
                        Text("公主（内置六种动画）").tag(false)
                        Text("我的小猫（导入照片）").tag(true)
                    }.frame(maxWidth: .infinity)
                    TextField("名字", text: $settings.petName).frame(width: 155)
                }
                HStack(spacing: 10) {
                    Button(ui.busy ? "正在处理…" : "选择小猫照片…") { chooseBasePhoto() }.disabled(ui.busy)
                    Toggle("自动去背景", isOn: $settings.autoCutout).fixedSize()
                    Spacer(minLength: 0)
                    if assets.hasBase {
                        Button("删除导入素材", role: .destructive) {
                            assets.removeAll(); settings.useCustomCat = false
                            ui.message = "已删除导入的小猫素材，已切回公主。"
                        }.foregroundStyle(Noir.alert)
                    }
                }
                if let message = ui.message { NoirSettingsMessage(text: message) }
                NoirSettingsNote(text: "JPG、PNG、HEIC · 本机去背景，照片不离开这台 Mac。", full: "支持 JPG、PNG、HEIC。自动去背景使用 Mac 本机的 Apple 视觉能力，照片只保存在这台 Mac 上。效果不理想时，可以关闭自动去背景，改用已经抠好的透明 PNG。")
            }
            NoirSettingsSection(title: "六种形态") {
                HStack(alignment: .top, spacing: 8) {
                    ForEach(PetState.allCases) { state in
                        StateCard(state: state, settings: settings, assets: assets, ui: ui).frame(maxWidth: .infinity)
                    }
                }
                NoirSettingsNote(text: "每种形态可替换静态图、GIF 或 APNG；未设置时使用导入照片。", full: "每种形态都能单独换成静态图、GIF 或 APNG 动画。没有单独设置的形态会使用你导入的照片，并在角落显示形态标记。插电打盹、低电量犯困、伸懒腰和吃猫粮是公主专属动画。")
            }
            NoirSettingsSection(title: "一句话生成新形态") {
                TextField("描述新形态，例如：戴着圣诞帽抱着礼物", text: $form.idea)
                HStack(spacing: 12) {
                    Picker("替换到", selection: $form.target) {
                        ForEach(PetState.allCases) { Label($0.shortTitle, systemImage: $0.symbol).tag($0) }
                    }.frame(width: 230)
                    Spacer(minLength: 0)
                    Button(brain.formBusy ? "正在生成…" : "用 Manus 生成") { brain.generateForm(form.idea, for: form.target) }
                        .disabled(brain.formBusy || form.idea.isEmpty || !settings.manusConnected)
                }
                if let message = brain.formMessage { NoirSettingsMessage(text: message) }
                NoirSettingsNote(text: settings.manusConnected ? "参考公主生成静态形态，自动去背景；消耗 Manus 积分并计作猫粮。" : "需要先在「Manus 与 AI」里连接 Manus。", full: settings.manusConnected ? "Manus 会参考公主的样子画一张静态新形态，自动去背景后替换到所选形态。会消耗 Manus 积分（这些积分也会变成猫粮）。" : "需要先在「Manus 与 AI」里连接 Manus。")
            }
        }
    }
    private func chooseBasePhoto() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]; panel.allowsMultipleSelection = false
        panel.message = "选择一张小猫照片"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        ui.busy = true; ui.message = nil
        Task {
            do {
                try await assets.importBase(from: url, cutout: settings.autoCutout)
                settings.useCustomCat = true
                ui.message = "导入成功，顶部小岛已经换成你的小猫。"
            } catch { ui.message = error.localizedDescription }
            ui.busy = false
        }
    }
}

struct StateCard: View {
    let state: PetState
    @ObservedObject var settings: SettingsStore
    @ObservedObject var assets: AssetStore
    @ObservedObject var ui: SettingsUIState
    var body: some View {
        VStack(spacing: 5) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Noir.canvas)
                if let image = assets.thumbnail(for: state, custom: settings.useCustomCat) {
                    Image(decorative: image, scale: 2).resizable().aspectRatio(contentMode: .fit).padding(4)
                }
            }.frame(height: 54)
            Label(state.shortTitle, systemImage: state.symbol).font(Noir.caption(1)).lineLimit(1).truncationMode(.tail)
            HStack(spacing: 3) {
                Button("替换…") { replace() }.buttonStyle(NoirPressStyle())
                if assets.overrideURL(for: state) != nil {
                    Button("恢复") { assets.removeOverride(for: state) }.buttonStyle(NoirPressStyle())
                }
            }.font(Noir.micro(1)).foregroundStyle(Noir.rim).frame(height: 20)
        }
    }
    private func replace() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]; panel.allowsMultipleSelection = false
        panel.message = "为「\(state.shortTitle)」选择图片或动画（PNG、GIF、APNG、JPG、HEIC）"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try assets.importOverride(for: state, from: url); settings.useCustomCat = true
            ui.message = "已更新「\(state.shortTitle)」形态。"
        } catch { ui.message = "替换失败：\(error.localizedDescription)" }
    }
}

// MARK: Rules
struct RulesTab: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var pet: PetController
    @ObservedObject var brain: CatBrain
    @State private var customPage = 0
    @State private var aiPage = 0
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            NoirSettingsNote(text: "切换软件时自动换形态。我的规则优先；未命中时使用日常陪伴。", full: "切到指定软件时，小猫会换成对应形态。你的规则优先于内置规则；没有命中的软件使用日常陪伴。")
            NoirSettingsSection(title: "我的规则") {
                if settings.customRules.isEmpty {
                    NoirSettingsMessage(text: "还没有自定义规则。点击下方「添加软件…」选择一个 App。")
                        .frame(height: 40, alignment: .leading)
                } else {
                    VStack(spacing: 4) {
                        ForEach(noirSettingsPage(settings.customRules.keys.sorted(), page: customPage, size: 4), id: \.self) { bundleID in
                            RuleRow(bundleID: bundleID, settings: settings).frame(height: 40)
                        }
                    }
                    NoirSettingsPager(page: $customPage, count: settings.customRules.count, size: 4)
                }
                HStack(spacing: 8) {
                    Button("添加软件…") { addApps() }
                    if let bundleID = pet.bundleID {
                        Button("添加当前软件：\(pet.appName)") {
                            let state = RuleEngine.builtIn(bundleID: bundleID, appName: pet.appName) ?? .chill
                            settings.setRule(bundleID: bundleID, name: pet.appName, state: state)
                        }.help("添加当前软件：\(pet.appName)")
                    }
                    Spacer(minLength: 0)
                }
            }
            if !settings.aiRules.isEmpty {
                NoirSettingsSection(title: "Manus 认识的软件") {
                    VStack(spacing: 4) {
                        ForEach(noirSettingsPage(settings.aiRules.keys.sorted(), page: aiPage, size: 2), id: \.self) { bundleID in
                            HStack(spacing: 8) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(settings.aiRuleNames[bundleID] ?? bundleID).font(Noir.callout(1))
                                        .lineLimit(1).truncationMode(.tail).help(settings.aiRuleNames[bundleID] ?? bundleID)
                                    Text("→ \(PetState(rawValue: settings.aiRules[bundleID] ?? "")?.shortTitle ?? "摸鱼喵")")
                                        .font(Noir.caption(1)).foregroundStyle(Noir.secondary).lineLimit(1).truncationMode(.tail)
                                }
                                Spacer(minLength: 4)
                                Button("改为我的规则") {
                                    let state = PetState(rawValue: settings.aiRules[bundleID] ?? "") ?? .chill
                                    settings.setRule(bundleID: bundleID, name: settings.aiRuleNames[bundleID] ?? bundleID, state: state)
                                    settings.removeAIRule(bundleID: bundleID)
                                }
                                Button("忘记") { settings.removeAIRule(bundleID: bundleID); brain.forgetAsked(bundleID) }.foregroundStyle(Noir.alert)
                            }.frame(height: 34)
                        }
                    }
                    NoirSettingsPager(page: $aiPage, count: settings.aiRules.count, size: 2)
                }
            }
            Menu {
                ForEach(RuleEngine.summary, id: \.0) { state, text in Label("\(state.shortTitle)：\(text)", systemImage: state.symbol) }
            } label: {
                Label("内置规则 · 查看全部", systemImage: "info.circle").font(Noir.caption(1)).foregroundStyle(Noir.secondary)
            }.menuStyle(.borderlessButton).fixedSize()
        }
    }
    private func addApps() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]; panel.allowsMultipleSelection = true
        panel.directoryURL = URL(fileURLWithPath: "/Applications"); panel.message = "选择要设置形态的软件"
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            guard let bundleID = Bundle(url: url)?.bundleIdentifier else { continue }
            let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
            let state = RuleEngine.builtIn(bundleID: bundleID, appName: name) ?? .chill
            settings.setRule(bundleID: bundleID, name: name, state: state)
        }
    }
}

struct RuleRow: View {
    let bundleID: String
    @ObservedObject var settings: SettingsStore
    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: icon).resizable().frame(width: 26, height: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(settings.customRuleNames[bundleID] ?? bundleID).font(Noir.callout(1))
                    .lineLimit(1).truncationMode(.tail).help(settings.customRuleNames[bundleID] ?? bundleID)
                Text(bundleID).font(Noir.micro(1)).foregroundStyle(Noir.tertiary).lineLimit(1).truncationMode(.tail).help(bundleID)
            }.frame(maxWidth: .infinity, alignment: .leading)
            Picker("形态", selection: Binding(
                get: { PetState(rawValue: settings.customRules[bundleID] ?? "") ?? .chill },
                set: { settings.customRules[bundleID] = $0.rawValue }
            )) {
                ForEach(PetState.allCases) { state in Label(state.shortTitle, systemImage: state.symbol).tag(state) }
            }.labelsHidden().frame(width: 130)
            NoirIconButton(symbol: "trash", size: 26, glyph: 12, tint: Noir.alert, help: "删除这条规则") { settings.removeRule(bundleID: bundleID) }
        }
    }
    private var icon: NSImage {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) { return NSWorkspace.shared.icon(forFile: url.path) }
        return NSImage(systemSymbolName: "app", accessibilityDescription: nil) ?? NSImage()
    }
}

// MARK: Appearance
struct AppearanceTab: View {
    @ObservedObject var settings: SettingsStore
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            NoirSettingsSection(title: "小岛") {
                HStack {
                    Text("小猫尺寸").frame(width: 76, alignment: .leading)
                    Picker("小猫尺寸", selection: $settings.sizeRaw) {
                        ForEach(PetSize.allCases) { Text($0.title).tag($0.rawValue) }
                    }.pickerStyle(.segmented).labelsHidden()
                }
                Picker("动态效果", selection: $settings.motionRaw) { ForEach(MotionMode.allCases) { Text($0.title).tag($0.rawValue) } }
                NoirThemePicker(selection: $settings.themeRaw)
                Toggle("显示顶部小岛", isOn: Binding(get: { !settings.islandHidden }, set: { settings.islandHidden = !$0 }))
            }
            NoirSettingsSection(title: "屏幕") {
                Picker("显示器", selection: $settings.screenID) {
                    Text("主显示器（带菜单栏）").tag(0)
                    ForEach(NSScreen.screens, id: \.displayID) { screen in Text(screen.localizedName).tag(screen.displayID) }
                }
                Toggle("在全屏应用上方显示", isOn: $settings.showInFullScreen)
                NoirSettingsNote(text: "有刘海时挂在刘海下方；其他屏幕显示为顶部居中的小胶囊。", lines: 2, full: "有刘海的屏幕上，小猫挂在刘海下方；没有刘海的屏幕和外接显示器上，显示为顶部居中的小胶囊。部分第三方全屏场景可能不显示浮层。")
            }
        }
    }
}

// MARK: General
struct GeneralTab: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var assets: AssetStore
    @ObservedObject var ui: SettingsUIState
    private let privacy = "喵岛在本机读取当前前台软件、电池、音量、正在播放的歌曲；开启辅助功能后还会读取屏幕上的通知横幅和 Dock 未读角标。这些都只在本机使用。只有连接 Manus 后，AI 功能才会把必要的场景描述（软件名、形态、专注状态与今日统计，开启后包括窗口标题）发给你自己的 Manus 账户；剪贴板和文件只在你主动交给 AI 时发送；通知摘要会先展示本次要分享的内容，确认后才发送。麦克风只在点按后启用，音频仅作设备端识别，不上传。"
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            NoirSettingsSection(title: "启动") {
                Toggle("登录时自动打开喵岛", isOn: $ui.launchAtLogin).onChange(of: ui.launchAtLogin) { _, wanted in updateLaunchAtLogin(wanted) }
                if let launchMessage = ui.launchMessage { NoirSettingsMessage(text: launchMessage) }
                Picker("唤出小岛", selection: $settings.hotkeyRaw) {
                    ForEach(MeowHotKeyChoice.allCases) { Text($0.title).tag($0.rawValue) }
                }
                if let problem = settings.hotkeyProblem { NoirSettingsMessage(text: problem) }
            }
            NoirSettingsSection(title: "系统权限") {
                PermissionChecklist(manusConnected: settings.manusConnected)
            }
            NoirSettingsSection(title: "自动切换") {
                Toggle("暂停自动切换", isOn: $settings.paused)
                Picker("固定形态", selection: $settings.pinnedRaw) {
                    Text("不固定，跟随软件").tag("")
                    ForEach(PetState.allCases) { Text($0.title).tag($0.rawValue) }
                }
            }
            NoirSettingsSection(title: "数据与隐私") {
                NoirSettingsNote(text: "软件、系统反馈与通知只在本机使用。连接 Manus 后仅发送必要场景；剪贴板、文件和通知摘要由你主动分享。麦克风只在点按后启用，音频设备端识别、不上传。", lines: 3, full: privacy)
                Button("打开小猫素材文件夹") { NSWorkspace.shared.open(assets.directory) }
            }
            HStack { Text("版本").foregroundStyle(Noir.tertiary); Spacer(); Text(version).foregroundStyle(Noir.secondary) }
                .font(Noir.caption(1)).padding(.horizontal, 12)
        }
    }
    private var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0" }
    private func updateLaunchAtLogin(_ wanted: Bool) {
        let service = SMAppService.mainApp
        let enabled = service.status == .enabled
        guard wanted != enabled else { return }
        do {
            if wanted { try service.register() } else { try service.unregister() }
            if service.status == .requiresApproval { ui.launchMessage = "请在「系统设置 > 通用 > 登录项」中允许喵岛。" }
            else { ui.launchMessage = nil }
        } catch {
            ui.launchMessage = "无法更改登录项：\(error.localizedDescription)。建议先把喵岛移到「应用程序」文件夹。"
            ui.launchAtLogin = service.status == .enabled
        }
    }
}
