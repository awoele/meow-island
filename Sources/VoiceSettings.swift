import AppKit
import AVFoundation
import Speech
import SwiftUI

struct VoiceSettingsTab: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var voice: VoiceController
    @ObservedObject var attention: AttentionCenter
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            NoirSettingsSection(title: "语音输入") {
                NoirSettingsNote(text: "点麦克风开始、再点结束；识别先成为可编辑草稿，发送后才进入 AI 对话。", full: "点一下麦克风，说完再点一下。识别内容先变成可编辑草稿，只有发送后才进入 AI 对话。")
                HStack(spacing: 18) {
                    LabeledContent("麦克风", value: microphoneStatus).frame(maxWidth: .infinity)
                    LabeledContent("语音识别", value: speechStatus).frame(maxWidth: .infinity)
                }.font(Noir.caption(1)).foregroundStyle(Noir.secondary).lineLimit(1).truncationMode(.tail)
                HStack(spacing: 8) {
                    Button(voice.isListening || voice.isPreparing ? "停止并保留草稿" : "试录一小句（最多20秒）") {
                        if voice.isListening || voice.isPreparing { voice.stopListening() } else { voice.startListening() }
                    }
                    if voice.isListening || voice.isPreparing { Button("取消") { voice.cancelListening() } }
                    Button("系统隐私设置") { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!) }
                    Spacer(minLength: 0)
                }
                if !voice.transcript.isEmpty { NoirSettingsMessage(text: voice.transcript).textSelection(.enabled) }
                if let error = voice.error { NoirSettingsMessage(text: error, color: Noir.alert) }
                NoirSettingsNote(text: "仅中文设备端识别，无常驻唤醒或后台录音；缺少离线资源会提示，音频与草稿不落盘。", full: "只使用中文设备端识别，不做常驻唤醒，不在后台录音；设备缺少可用离线资源时会明确提示，不自动切换到服务器。音频和临时草稿不写入磁盘。")
            }
            NoirSettingsSection(title: "公主的声音") {
                Toggle("自动朗读 AI 聊天短回复", isOn: $settings.voiceEnabled)
                Picker("已安装中文音色", selection: $voice.voiceIdentifier) {
                    Text("自动选择本机中文音色").tag("")
                    ForEach(voice.installedChineseVoices, id: \.identifier) { item in Text("\(item.name) · \(item.language)").tag(item.identifier) }
                }
                HStack(spacing: 20) {
                    HStack(spacing: 8) {
                        Text("语速")
                        Slider(value: $voice.rate, in: 0.30...0.60)
                        Text(String(format: "%.2f", voice.rate)).monospacedDigit().foregroundStyle(Noir.secondary).frame(width: 32)
                    }
                    HStack(spacing: 8) {
                        Text("音高")
                        Slider(value: $voice.pitch, in: 0.80...1.50)
                        Text(String(format: "%.2f", voice.pitch)).monospacedDigit().foregroundStyle(Noir.secondary).frame(width: 32)
                    }
                }.font(Noir.callout(1))
                HStack(spacing: 8) {
                    Button("试听公主的声音") { if attention.allowsSpeech { voice.previewVoice() } }.disabled(attention.isQuiet)
                    Button("停止朗读") { voice.stopSpeaking() }.disabled(!voice.isSpeaking)
                    if attention.isQuiet { NoirSettingsMessage(text: "安静陪伴期间不播放语音") }
                    Spacer(minLength: 0)
                }
                Toggle("摸摸头时播放轻柔呼噜声", isOn: $voice.soundEffectsEnabled)
                NoirSettingsNote(text: "仅用已安装的系统中文声音，不克隆、不下载、不额外付费；录音期间不朗读。", full: "使用已安装的系统中文声音，不克隆真人音色、不下载声音、不额外调用付费配音。自动朗读只读短摘要，长回复可展开查看全文；录音期间不朗读。")
            }
            NoirSettingsSection(title: "更懂分寸的陪伴") {
                Toggle("专注、会议和前台全屏时自动安静", isOn: $settings.sceneQuiet)
                LabeledContent("当前", value: attention.reason ?? "普通陪伴")
                    .font(Noir.callout(1)).foregroundStyle(Noir.secondary).lineLimit(1).truncationMode(.tail).help(attention.reason ?? "普通陪伴")
                HStack {
                    Button("安静30分钟") { attention.quiet(for: 30) }
                    Button("结束手动免打扰") { attention.resume() }.disabled(attention.manualQuietUntil == nil)
                    Spacer(minLength: 0)
                }
                NoirSettingsNote(text: "不改系统免打扰；提醒暂缓、角标保留，退出后本机汇总。会议前台不等于检测到通话。", full: "小岛不会更改系统免打扰模式。普通提醒暂缓，真实未读角标不变；退出安静场景后给一条本机汇总。会议软件前台仅作为保守安静规则，不意味着检测到了通话。")
            }
        }
        .onDisappear { voice.cancelListening() }
    }
    private var microphoneStatus: String {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return "已允许"
        case .denied: return "未允许，可到系统设置修改"
        case .restricted: return "被系统限制"
        case .notDetermined: return "首次点按时申请"
        @unknown default: return "未知"
        }
    }
    private var speechStatus: String {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: return "已允许"
        case .denied: return "未允许，可到系统设置修改"
        case .restricted: return "被系统限制"
        case .notDetermined: return "首次点按时申请"
        @unknown default: return "未知"
        }
    }
}
