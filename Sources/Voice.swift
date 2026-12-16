import AVFoundation
import Combine
import Foundation
import Speech

/// Explicit, foreground-only voice actions. Transcripts are ephemeral drafts, never commands.
/// Own this object on the main actor and release it on the main actor.
@MainActor
final class VoiceController: NSObject, ObservableObject {
    @Published private(set) var isListening = false
    @Published private(set) var isSpeaking = false
    @Published private(set) var transcript = ""
    @Published private(set) var error: String?
    /// Smoothed RMS input level, normalized to 0...1; zero outside recording.
    @Published private(set) var level: Double = 0

    @Published var voiceIdentifier: String = "" {
        didSet {
            let clean = String(voiceIdentifier.prefix(256))
            if voiceIdentifier != clean {
                voiceIdentifier = clean
                return
            }
            persist(voiceIdentifier, key: "voice.voiceIdentifier")
        }
    }
    @Published var rate: Double = 0.48 {
        didSet {
            let clean = Self.bounded(rate, in: 0.30...0.60, fallback: 0.48)
            if rate != clean {
                rate = clean
                return
            }
            persist(rate, key: "voice.rate")
        }
    }
    @Published var pitch: Double = 1.18 {
        didSet {
            let clean = Self.bounded(pitch, in: 0.80...1.50, fallback: 1.18)
            if pitch != clean {
                pitch = clean
                return
            }
            persist(pitch, key: "voice.pitch")
        }
    }
    @Published var soundEffectsEnabled = false {
        didSet {
            persist(soundEffectsEnabled, key: "voice.soundEffectsEnabled")
            if !soundEffectsEnabled { stopPurr() }
        }
    }

    /// Assign to populate an editor only. Sending/uploading/executing needs a separate UI action.
    var onTranscript: ((String) -> Void)?
    var onSpeakingChanged: ((Bool) -> Void)?

    var isPreparing: Bool { sessionID != nil && !isListening }

    static let maximumListeningDuration: TimeInterval = 20
    static let maximumSpeechCharacters = 280

    private let defaults: UserDefaults?
    private var sessionID: UUID?
    private var permissionTask: Task<Void, Never>?
    private var deadlineTask: Task<Void, Never>?
    private var engine: AVAudioEngine?
    private var tapInstalled = false
    private var captureSink: VoiceCaptureSink?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var recognizer: SFSpeechRecognizer?
    private var configurationObserver: NSObjectProtocol?
    private var synthesizer: AVSpeechSynthesizer?
    private var currentUtterance: AVSpeechUtterance?
    private var purrPlayer: AVAudioPlayer?

    /// Initialization does not create an audio engine, synthesizer, recognizer or audio player.
    /// In UI review, not even the supplied preferences are read or written.
    init(defaults: UserDefaults = .standard) {
        self.defaults = UIReview.isEnabled ? nil : defaults
        super.init()
        if UIReview.isEnabled {
            if UIReview.variant == "voice" {
                isListening = true
                transcript = "帮我把这个灵感留住，再一起想想下一步。"
                level = 0.65
            }
            return
        }
        voiceIdentifier = String((defaults.string(forKey: "voice.voiceIdentifier") ?? "").prefix(256))
        if let value = defaults.object(forKey: "voice.rate") as? NSNumber {
            rate = Self.bounded(value.doubleValue, in: 0.30...0.60, fallback: 0.48)
        }
        if let value = defaults.object(forKey: "voice.pitch") as? NSNumber {
            pitch = Self.bounded(value.doubleValue, in: 0.80...1.50, fallback: 1.18)
        }
        if let value = defaults.object(forKey: "voice.soundEffectsEnabled") as? NSNumber {
            soundEffectsEnabled = value.boolValue
        }
    }

    deinit {
        permissionTask?.cancel()
        deadlineTask?.cancel()
        captureSink?.close()
        engine?.stop()
        if tapInstalled { engine?.inputNode.removeTap(onBus: 0) }
        recognitionTask?.cancel()
        if let configurationObserver { NotificationCenter.default.removeObserver(configurationObserver) }
        synthesizer?.delegate = nil
        synthesizer?.stopSpeaking(at: .immediate)
        purrPlayer?.stop()
    }

    /// Enumerates installed, non-personal Chinese system voices only. No language fallback/download.
    var installedChineseVoices: [AVSpeechSynthesisVoice] {
        guard !UIReview.isEnabled else { return [] }
        return AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.lowercased().hasPrefix("zh") && !$0.voiceTraits.contains(.isPersonalVoice) }
            .sorted {
                let lhsCN = $0.language.replacingOccurrences(of: "_", with: "-").lowercased() == "zh-cn"
                let rhsCN = $1.language.replacingOccurrences(of: "_", with: "-").lowercased() == "zh-cn"
                if lhsCN != rhsCN { return lhsCN }
                if $0.quality.rawValue != $1.quality.rawValue { return $0.quality.rawValue > $1.quality.rawValue }
                return $0.identifier < $1.identifier
            }
    }

    // MARK: Explicit recording

    /// The only entry point that may request Speech and microphone permissions.
    /// Permission-pending is not listening; stop/cancel also invalidate pending authorization.
    func startListening() {
        guard !UIReview.isEnabled else {
            error = "界面预览模式不会访问麦克风或语音服务。"
            return
        }
        guard sessionID == nil else { return }
        guard Self.hasUsageDescription("NSSpeechRecognitionUsageDescription"),
              Self.hasUsageDescription("NSMicrophoneUsageDescription") else {
            error = "语音功能尚未配置：App 缺少麦克风或语音识别用途说明。"
            return
        }
        let id = UUID()
        sessionID = id
        transcript = ""
        error = nil
        level = 0
        stopSpeaking()
        stopPurr()
        guard isCurrent(id) else { return }
        permissionTask = Task { [weak self] in
            guard self?.isCurrent(id) == true else { return }
            let speechStatus = await Self.speechAuthorization()
            guard self?.isCurrent(id) == true else { return }
            guard speechStatus == .authorized else {
                self?.finishListening(id, deliverDraft: false,
                    message: "未获语音识别授权。请在系统设置的隐私与安全性中检查语音识别权限。")
                return
            }
            guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN")) else {
                self?.finishListening(id, deliverDraft: false, message: "此设备不支持中文语音识别；不会切换到服务器识别。")
                return
            }
            guard recognizer.supportsOnDeviceRecognition else {
                self?.finishListening(id, deliverDraft: false,
                    message: "此设备尚不支持中文设备端识别或缺少离线资源；不会上传音频。请改用文字输入。")
                return
            }
            guard recognizer.isAvailable else {
                self?.finishListening(id, deliverDraft: false, message: "设备端中文语音识别当前不可用；不会改用在线服务。")
                return
            }
            let microphoneAllowed = await Self.microphoneAuthorization()
            guard self?.isCurrent(id) == true else { return }
            guard microphoneAllowed else {
                self?.finishListening(id, deliverDraft: false,
                    message: "未获麦克风授权。请在系统设置的隐私与安全性中检查麦克风权限。")
                return
            }
            self?.beginRecording(id, recognizer: recognizer)
        }
    }

    /// Stops capture immediately and hands out the latest non-empty partial draft at most once.
    /// Does not wait for a trailing final result and never automatically sends the text.
    func stopListening() {
        guard let id = sessionID else { return }
        finishListening(id, deliverDraft: true)
    }

    /// Stops capture/authorization and discards the draft without a callback.
    func cancelListening() {
        if let id = sessionID { finishListening(id, deliverDraft: false) }
        transcript = ""
        level = 0
    }

    private func beginRecording(_ id: UUID, recognizer: SFSpeechRecognizer) {
        guard isCurrent(id) else { return }
        // Recheck immediately before creating a request; there is no server-capable fallback.
        guard recognizer.supportsOnDeviceRecognition, recognizer.isAvailable else {
            finishListening(id, deliverDraft: false, message: "设备端中文语音识别不可用；未开始录音，也不会上传音频。")
            return
        }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.taskHint = .dictation
        request.addsPunctuation = true
        let engine = AVAudioEngine()
        self.engine = engine
        self.recognizer = recognizer
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate.isFinite, format.sampleRate > 0, format.channelCount > 0,
              format.commonFormat == .pcmFormatFloat32 else {
            finishListening(id, deliverDraft: false, message: "麦克风输入格式不可用，请检查输入设备后重试。")
            return
        }
        let sink = VoiceCaptureSink(request: request, duration: Self.maximumListeningDuration)
        captureSink = sink
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self, sink] buffer, _ in
            guard let value = sink.append(buffer) else { return }
            Task { @MainActor [weak self] in
                guard let self, self.sessionID == id, self.isListening else { return }
                self.level = self.level * 0.55 + value * 0.45
            }
        }
        tapInstalled = true
        recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, failure in
            // Copy only value types to the main actor; no recognition result/audio is persisted.
            let text = result?.bestTranscription.formattedString
            let final = result?.isFinal ?? false
            let message = failure.map { failure -> String in
                let nsError = failure as NSError
                return "设备端语音识别失败（错误码 \(nsError.code)）；音频未改送在线服务，可重试或输入文字。"
            }
            Task { @MainActor [weak self] in
                self?.receiveRecognition(id, text: text, final: final, failure: message)
            }
        }
        do {
            engine.prepare()
            try engine.start()
            isListening = true
            configurationObserver = NotificationCenter.default.addObserver(
                forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.finishListening(id, deliverDraft: false,
                        message: "音频输入设备发生变化，录音已停止；请检查设备后重新开始。")
                }
            }
            deadlineTask = Task { [weak self] in
                do { try await Task.sleep(nanoseconds: 20_000_000_000) }
                catch { return }
                guard !Task.isCancelled else { return }
                self?.finishListening(id, deliverDraft: true)
            }
        } catch {
            finishListening(id, deliverDraft: false, message: "无法启动麦克风录音，请检查输入设备及权限。")
        }
    }

    private func receiveRecognition(_ id: UUID, text: String?, final: Bool, failure: String?) {
        guard isCurrent(id) else { return }
        if let text { transcript = String(text.prefix(2000)) }
        // Some framework callbacks contain BOTH a final result and an error: final wins once.
        if final {
            finishListening(id, deliverDraft: true)
        } else if let failure {
            // Preserve a partial draft on screen for manual editing; an error does not submit it.
            finishListening(id, deliverDraft: false, message: failure)
        }
    }

    private func finishListening(_ id: UUID, deliverDraft: Bool, message: String? = nil) {
        guard sessionID == id else { return }
        sessionID = nil // Invalidate first: cancel/final/error/timeout cannot complete twice.
        permissionTask?.cancel()
        permissionTask = nil
        deadlineTask?.cancel()
        deadlineTask = nil
        if let observer = configurationObserver { NotificationCenter.default.removeObserver(observer) }
        configurationObserver = nil
        // The sink serializes append/endAudio and rejects audio before removing the tap.
        captureSink?.close()
        engine?.stop()
        if tapInstalled {
            engine?.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
        engine?.reset()
        engine = nil
        recognitionTask?.cancel()
        recognitionTask = nil
        captureSink = nil
        recognizer = nil
        isListening = false
        level = 0
        if let message { error = message }
        let draft = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        if deliverDraft, !draft.isEmpty { onTranscript?(draft) }
    }

    private func isCurrent(_ id: UUID) -> Bool {
        sessionID == id && !UIReview.isEnabled && !Task.isCancelled
    }

    private static func speechAuthorization() async -> SFSpeechRecognizerAuthorizationStatus {
        let status = SFSpeechRecognizer.authorizationStatus()
        guard status == .notDetermined else { return status }
        return await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
    }

    private static func microphoneAuthorization() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return true
        case .notDetermined:
            return await withCheckedContinuation { continuation in
                AVCaptureDevice.requestAccess(for: .audio) { continuation.resume(returning: $0) }
            }
        default: return false
        }
    }

    private static func hasUsageDescription(_ key: String) -> Bool {
        guard let value = Bundle.main.object(forInfoDictionaryKey: key) as? String else { return false }
        return !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    // MARK: Local speech and optional sound

    /// Interrupts earlier TTS. Rejects speech while recording OR awaiting recording authorization.
    func speak(_ text: String) {
        guard !UIReview.isEnabled else {
            error = "界面预览模式不会播放语音。"
            return
        }
        guard sessionID == nil, !isListening else {
            error = "请先停止录音，再播放语音，以免录入系统声音。"
            return
        }
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        guard text.count <= Self.maximumSpeechCharacters else {
            error = "朗读限 \(Self.maximumSpeechCharacters) 字以内，请缩短文本。"
            return
        }
        let voices = installedChineseVoices
        guard let voice = voices.first(where: { $0.identifier == voiceIdentifier }) ?? voices.first else {
            error = "没有可用的已安装中文系统声音。请在系统设置中自行安装后重试。"
            return
        }
        stopSpeaking()
        stopPurr()
        // A synchronous onSpeakingChanged(false) callback may have started another action.
        guard sessionID == nil, currentUtterance == nil, !UIReview.isEnabled else { return }
        error = nil
        let synthesizer: AVSpeechSynthesizer
        if let existing = self.synthesizer {
            synthesizer = existing
        } else {
            synthesizer = AVSpeechSynthesizer()
            synthesizer.delegate = self
            self.synthesizer = synthesizer
        }
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        utterance.rate = Float(rate)
        utterance.pitchMultiplier = Float(pitch)
        utterance.volume = 0.70
        currentUtterance = utterance
        synthesizer.speak(utterance)
        setSpeaking(true)
    }

    func stopSpeaking() {
        currentUtterance = nil // Ignore any stale didCancel/didFinish delegate callbacks.
        synthesizer?.stopSpeaking(at: .immediate)
        setSpeaking(false)
    }

    func previewVoice() {
        speak("喵，我在这里。想说的话，会先留在输入框里等你确认。")
    }

    /// Explicit opt-in, local synthetic purr. No file/network/generation service is involved.
    func playPurr() {
        guard !UIReview.isEnabled else {
            error = "界面预览模式不会播放音效。"
            return
        }
        guard soundEffectsEnabled else { return }
        guard sessionID == nil, !isListening, !isSpeaking else {
            error = "录音或朗读期间不会播放呼噜音效。"
            return
        }
        stopPurr()
        do {
            let player = try AVAudioPlayer(data: Self.makePurrWAV(), fileTypeHint: AVFileType.wav.rawValue)
            player.volume = 0.18
            player.numberOfLoops = 0
            purrPlayer = player
            guard player.prepareToPlay(), player.play() else {
                stopPurr()
                error = "本机呼噜音效暂时无法播放。"
                return
            }
            error = nil
        } catch {
            stopPurr()
            self.error = "本机呼噜音效暂时无法播放。"
        }
    }

    private func stopPurr() {
        purrPlayer?.stop()
        purrPlayer = nil
    }

    private func setSpeaking(_ value: Bool) {
        guard isSpeaking != value else { return }
        isSpeaking = value
        onSpeakingChanged?(value)
    }

    private func finishedSpeaking(_ utterance: AVSpeechUtterance) {
        guard currentUtterance === utterance else { return }
        currentUtterance = nil
        setSpeaking(false)
    }

    private func persist(_ value: Any, key: String) {
        guard !UIReview.isEnabled else { return }
        defaults?.set(value, forKey: key)
    }

    private static func bounded(_ value: Double, in limits: ClosedRange<Double>, fallback: Double) -> Double {
        guard value.isFinite else { return fallback }
        return min(limits.upperBound, max(limits.lowerBound, value))
    }

    /// A 1.1-second, mono 16-bit PCM WAV: softly enveloped harmonics and 26 Hz modulation.
    private static func makePurrWAV() -> Data {
        let sampleRate = 22_050
        let count = sampleRate * 11 / 10
        var pcm = Data(capacity: count * 2)
        for i in 0..<count {
            let t = Double(i) / Double(sampleRate)
            let envelope = min(1, t / 0.12) * min(1, (1.1 - t) / 0.20)
            let pulse = 0.55 + 0.45 * sin(2 * .pi * 26 * t)
            let harmonics = sin(2 * .pi * 90 * t) + 0.35 * sin(2 * .pi * 180 * t)
            var sample = Int16(envelope * pulse * harmonics * 4_000).littleEndian
            withUnsafeBytes(of: &sample) { pcm.append(contentsOf: $0) }
        }
        var wav = Data()
        func tag(_ text: String) { wav.append(contentsOf: text.utf8) }
        func u16(_ n: UInt16) { var v = n.littleEndian; withUnsafeBytes(of: &v) { wav.append(contentsOf: $0) } }
        func u32(_ n: UInt32) { var v = n.littleEndian; withUnsafeBytes(of: &v) { wav.append(contentsOf: $0) } }
        tag("RIFF"); u32(UInt32(36 + pcm.count)); tag("WAVE")
        tag("fmt "); u32(16); u16(1); u16(1); u32(UInt32(sampleRate))
        u32(UInt32(sampleRate * 2)); u16(2); u16(16)
        tag("data"); u32(UInt32(pcm.count)); wav.append(pcm)
        return wav
    }
}

extension VoiceController: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in self?.finishedSpeaking(utterance) }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in self?.finishedSpeaking(utterance) }
    }
}

/// Audio-thread-only work is isolated behind a lock; no UI state is touched in the tap.
/// A monotonic deadline also rejects buffers after 20 seconds if the main thread is busy.
private final class VoiceCaptureSink: @unchecked Sendable {
    private let lock = NSLock()
    private let request: SFSpeechAudioBufferRecognitionRequest
    private let deadline: UInt64
    private var open = true
    private var lastMeter: UInt64 = 0

    init(request: SFSpeechAudioBufferRecognitionRequest, duration: TimeInterval) {
        self.request = request
        deadline = DispatchTime.now().uptimeNanoseconds + UInt64(duration * 1_000_000_000)
    }

    func append(_ buffer: AVAudioPCMBuffer) -> Double? {
        lock.lock()
        defer { lock.unlock() }
        guard open else { return nil }
        let now = DispatchTime.now().uptimeNanoseconds
        guard now < deadline else {
            open = false
            request.endAudio()
            return nil
        }
        request.append(buffer)
        guard now - lastMeter >= 50_000_000 else { return nil }
        lastMeter = now
        let count = Int(buffer.frameLength)
        guard count > 0, let channels = buffer.floatChannelData else { return 0 }
        let samples = channels[0]
        let stride = Int(buffer.stride)
        var squares: Double = 0
        for i in 0..<count {
            let sample = Double(samples[i * stride])
            squares += sample * sample
        }
        let rms = sqrt(squares / Double(count))
        guard rms.isFinite, rms > 0 else { return 0 }
        // -60 dBFS floor mapped to zero, 0 dBFS to one.
        return min(1, max(0, (20 * log10(rms) + 60) / 60))
    }

    func close() {
        lock.lock()
        defer { lock.unlock() }
        guard open else { return }
        open = false
        request.endAudio()
    }
}
