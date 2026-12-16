import AppKit
import AVFoundation
import Carbon
import EventKit
import Speech
import SwiftUI

// MARK: - Global shortcut (Carbon hot key: no Accessibility permission needed)

enum MeowHotKeyChoice: String, CaseIterable, Identifiable {
    case optionSpace = "option-space"
    case controlOptionSpace = "control-option-space"
    case off = "off"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .optionSpace: return "⌥ 空格"
        case .controlOptionSpace: return "⌃⌥ 空格"
        case .off: return "关闭"
        }
    }
    var modifiers: UInt32? {
        switch self {
        case .optionSpace: return UInt32(optionKey)
        case .controlOptionSpace: return UInt32(optionKey | controlKey)
        case .off: return nil
        }
    }
}

final class GlobalHotKey {
    static var shared: GlobalHotKey?
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?
    fileprivate let action: () -> Void

    /// Returns nil when the combination is already taken (e.g. by Raycast/Alfred).
    init?(choice: MeowHotKeyChoice, action: @escaping () -> Void) {
        guard let modifiers = choice.modifiers else { return nil }
        self.action = action
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let installed = InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            DispatchQueue.main.async { GlobalHotKey.shared?.action() }
            return noErr
        }, 1, &spec, nil, &handler)
        guard installed == noErr else { return nil }
        let id = EventHotKeyID(signature: OSType(0x4D454F57), id: 1)
        let status = RegisterEventHotKey(UInt32(kVK_Space), modifiers, id, GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, ref != nil else {
            if let handler { RemoveEventHandler(handler) }
            handler = nil
            return nil
        }
    }
    deinit {
        if let ref { UnregisterEventHotKey(ref) }
        if let handler { RemoveEventHandler(handler) }
    }

    /// (Re)registers the shortcut; returns a user-facing problem, or nil when OK/off.
    @discardableResult
    static func install(_ raw: String, action: @escaping () -> Void) -> String? {
        shared = nil
        let choice = MeowHotKeyChoice(rawValue: raw) ?? .optionSpace
        guard choice != .off else { return nil }
        guard let key = GlobalHotKey(choice: choice, action: action) else {
            return "\(choice.title) 已被其他软件占用，请换一个组合。"
        }
        shared = key
        return nil
    }
}

extension Notification.Name {
    /// Posted after the hot key expands the island, so the home input can take focus.
    static let meowFocusHomeInput = Notification.Name("meowFocusHomeInput")
}

// MARK: - Permission checklist

struct MeowPermission: Identifiable {
    let id: String
    let title: String
    let symbol: String
    let granted: Bool
    let detail: String
    let open: () -> Void
}

enum MeowPermissions {
    private static func pane(_ anchor: String) -> () -> Void {
        {
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
                NSWorkspace.shared.open(url)
            }
        }
    }

    static func current(manusConnected: Bool) -> [MeowPermission] {
        let calendar = EKEventStore.authorizationStatus(for: .event)
        let reminders = EKEventStore.authorizationStatus(for: .reminder)
        let mic = AVCaptureDevice.authorizationStatus(for: .audio)
        let speech = SFSpeechRecognizer.authorizationStatus()
        func ek(_ s: EKAuthorizationStatus) -> Bool {
            if #available(macOS 14.0, *) { return s == .fullAccess }
            return s == .authorized
        }
        return [
            MeowPermission(id: "ax", title: "辅助功能", symbol: "bell.badge", granted: AXIsProcessTrusted(),
                           detail: "读取通知横幅和未读角标", open: pane("Privacy_Accessibility")),
            MeowPermission(id: "cal", title: "日历", symbol: "calendar", granted: ek(calendar),
                           detail: "专注页显示日程", open: pane("Privacy_Calendars")),
            MeowPermission(id: "rem", title: "提醒事项", symbol: "checklist", granted: ek(reminders),
                           detail: "待办与提醒双向同步", open: pane("Privacy_Reminders")),
            MeowPermission(id: "mic", title: "麦克风", symbol: "mic", granted: mic == .authorized,
                           detail: "点按麦克风说话", open: pane("Privacy_Microphone")),
            MeowPermission(id: "speech", title: "语音识别", symbol: "waveform", granted: speech == .authorized,
                           detail: "把语音转成文字草稿", open: pane("Privacy_SpeechRecognition")),
            MeowPermission(id: "keychain", title: "钥匙串", symbol: "key", granted: manusConnected,
                           detail: "保存 Manus 连接", open: {
                               if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.keychainaccess") {
                                   NSWorkspace.shared.openApplication(at: url, configuration: .init())
                               }
                           }),
        ]
    }
}

/// Two-column compact list; refreshes while visible so returning from System Settings updates it.
struct PermissionChecklist: View {
    let manusConnected: Bool
    @State private var items: [MeowPermission] = []
    private let tick = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    var body: some View {
        let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
        LazyVGrid(columns: columns, alignment: .leading, spacing: 6) {
            ForEach(items) { item in
                HStack(spacing: 7) {
                    Image(systemName: item.symbol).font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Noir.secondary).frame(width: 16)
                    Text(item.title).font(Noir.caption(1)).foregroundStyle(Noir.text).lineLimit(1)
                    Spacer(minLength: 4)
                    if item.granted {
                        Image(systemName: "checkmark.circle.fill").font(.system(size: 12))
                            .foregroundStyle(Noir.ok)
                            .help("已授权 · \(item.detail)")
                    } else {
                        Button("去授权") { item.open() }
                            .buttonStyle(.plain)
                            .font(Noir.micro(1)).foregroundStyle(Noir.rimSoft)
                            .help("未授权 · \(item.detail)")
                    }
                }
                .frame(height: 20)
            }
        }
        .onAppear { refresh() }
        .onReceive(tick) { _ in refresh() }
    }

    private func refresh() {
        if UIReview.isEnabled {
            items = MeowPermissions.current(manusConnected: true).map {
                MeowPermission(id: $0.id, title: $0.title, symbol: $0.symbol,
                               granted: $0.id != "mic" && $0.id != "speech", detail: $0.detail, open: {})
            }
        } else {
            items = MeowPermissions.current(manusConnected: manusConnected)
        }
    }
}

// MARK: - Local small talk (answered on this Mac; never sent to Manus, uses no credits)

enum CatSmallTalk {
    private static let table: [(keys: [String], replies: [String])] = [
        (["你好", "嗨", "hi", "hello", "在吗", "在不在"], ["在呢，喵。", "我一直在这儿陪你。", "喵～叫我做什么？"]),
        (["喵", "喵喵", "喵喵喵"], ["喵？", "喵喵！", "喵～（蹭蹭）"]),
        (["摸摸", "摸摸头", "乖", "乖乖", "好乖"], ["呼噜呼噜…", "再摸一下嘛。", "（眯起眼睛）"]),
        (["早", "早安", "早上好"], ["早安！今天也一起加油。", "早～先喝口水吧。"]),
        (["晚安", "睡了", "去睡了"], ["晚安，做个好梦。", "我也趴下啦，晚安。"]),
        (["谢谢", "谢啦", "辛苦了"], ["不客气，喵。", "能帮上忙就好。"]),
        (["想你", "爱你", "喜欢你"], ["我也是！", "（用头蹭你的手）"]),
        (["累", "好累", "累了", "困"], ["休息一下吧，我陪你。", "伸个懒腰，喝口水。"]),
    ]

    static func reply(to message: String) -> String? {
        let text = message.lowercased()
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "!！。.~～?？,，"))
        guard !text.isEmpty, text.count <= 6 else { return nil }
        for row in table where row.keys.contains(text) {
            return row.replies.randomElement()
        }
        return nil
    }
}
