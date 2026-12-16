import SwiftUI
import UniformTypeIdentifiers

let meowCoral = Color(red: 0.95, green: 0.65, blue: 0.54)
let moodPink = Color(red: 0.90, green: 0.58, blue: 0.72)
let fishOrange = Color(red: 0.91, green: 0.76, blue: 0.49)
/// Light warm tone for "Manus is waiting for you" so the ring reads as a gentle nudge, not an alarm.
/// "Waiting for you": a clear but softened system yellow (not the heavy pure yellow).
let manusWaitTint = Color(red: 0.99, green: 0.80, blue: 0.30)
let manusBlue = Color(red: 0.55, green: 0.73, blue: 0.94)
let meowSage = Color(red: 0.53, green: 0.77, blue: 0.65)
let meowAlert = Color(red: 0.93, green: 0.42, blue: 0.49)
let meowIvory = Color(red: 0.96, green: 0.96, blue: 0.98)
let meowCanvas = Color.black
let meowRaised = Color(white: 0.065)
let meowLine = Color.white.opacity(0.11)
let meowLilac = Color(red: 0.74, green: 0.67, blue: 0.96)
let meowMint = Color(red: 0.53, green: 0.84, blue: 0.73)

extension PetState {
    var theme: Color {
        switch self {
        case .agent: return manusBlue
        case .surf: return meowMint
        case .chat: return meowSage
        case .study: return meowLilac
        case .create: return fishOrange
        case .chill: return moodPink
        }
    }
    var particles: [String] {
        switch self {
        case .agent: return ["checkmark.circle.fill", "sparkles", "bolt.fill"]
        case .surf: return ["globe", "heart.fill", "sparkle"]
        case .chat: return ["bubble.left.fill", "ellipsis.bubble.fill", "heart.fill"]
        case .study: return ["book.closed.fill", "pencil", "lightbulb.fill"]
        case .create: return ["paintbrush.fill", "sparkles", "star.fill"]
        case .chill: return ["music.note", "fish.fill", "sparkle"]
        }
    }
}

struct IslandView: View {
    @ObservedObject var model: IslandModel
    let env: MeowEnv
    @ObservedObject var pet: PetController
    @ObservedObject var settings: SettingsStore
    @ObservedObject var activity: ActivityCenter
    @ObservedObject var voice: VoiceController
    @ObservedObject var brain: CatBrain
    @ObservedObject var attention: AttentionCenter
    let actions: IslandActions
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @State private var dropRequest = UUID()
    private var reducedMotion: Bool { systemReduceMotion || settings.motion == .still }

    init(model: IslandModel, env: MeowEnv, actions: IslandActions) {
        self.model = model
        self.env = env
        self.pet = env.pet
        self.settings = env.settings
        self.activity = env.activity
        self.voice = env.voice
        self.brain = env.brain
        self.attention = env.attention
        self.actions = actions
    }

    private var expanded: Bool { model.isExpanded }
    private var idleCollapsed: Bool { !expanded && model.toast == nil && !model.dropTargeting && model.lyric == nil }
    private var s: CGFloat { model.scale }
    private var size: CGSize { model.currentSize }
    private var theme: Color { pet.state.theme }
    private var bodyHeight: CGFloat { size.height - model.topInset }
    private var bodyMidY: CGFloat { model.topInset + bodyHeight / 2 }
    private var rowMidY: CGFloat { model.topInset / 2 }
    private var wingW: CGFloat { (model.collapsedSize.width - model.notchGap) / 2 }
    private var leftWingX: CGFloat { size.width / 2 - model.notchGap / 2 - wingW / 2 }
    private var rightWingX: CGFloat { size.width / 2 + model.notchGap / 2 + wingW / 2 }
    private var catColumn: CGFloat { 124 * s }

    private var playing: Bool {
        guard !reducedMotion else { return false }
        switch settings.motion {
        case .always: return true
        case .expandedOnly: return expanded
        case .still: return false
        }
    }

    private var catSize: CGSize {
        expanded ? CGSize(width: catColumn, height: 152 * s) : CGSize(width: wingW + 2, height: max(22, model.topInset - 1))
    }

    private var catCenter: CGPoint {
        expanded ? CGPoint(x: 20 * s + catColumn / 2, y: bodyMidY + 2 * s) : CGPoint(x: leftWingX + 2, y: rowMidY + 1)
    }

    private var infoX0: CGFloat { 20 * s + catColumn + 16 * s }
    private var infoWidth: CGFloat { size.width - infoX0 - 20 * s }

    var body: some View {
        let radius = expanded ? 24 * s : (size == model.collapsedSize ? min(14 * s, model.topInset / 2) : 22 * s)
        let shape = UnevenRoundedRectangle(bottomLeadingRadius: radius, bottomTrailingRadius: radius, style: .continuous)

        ZStack(alignment: .topLeading) {
            shape.fill(expanded ? meowCanvas : Color.black)

            ZStack {
                if !model.layeredCat {
                    PetSprite(model: model, state: pet.state, playing: playing)
                }
                PetRigView(interaction: model.interaction, pose: model.rigPose, animation: model.animation, signal: sceneSignal,
                           compact: !expanded, playing: playing, reducedMotion: reducedMotion,
                           rendersCat: model.layeredCat,
                           onPress: { expanded ? actions.petCat() : actions.expand() },
                           onRelease: { actions.holdOpen(false) },
                           onDropTargeting: actions.setDropTargeting,
                           onDropFiles: actions.dropFiles,
                           onDropText: actions.dropText)
            }
            .frame(width: catSize.width, height: catSize.height)
            .position(catCenter)
            .help(expanded ? "按住头部轻轻抚摸，也可以碰耳朵、点爪爪" : "展开小岛")

            if expanded {
                PetLiveCaption(interaction: model.interaction, fallback: poseCaption, reducedMotion: reducedMotion)
                    .font(.system(size: 9.5 * s, weight: .semibold, design: .rounded))
                    .foregroundStyle(meowIvory.opacity(0.55))
                    .lineLimit(1)
                    .frame(width: catColumn)
                    .position(x: catCenter.x, y: size.height - 16 * s)
                    .transition(.opacity)
            }

            if !expanded {
                rightWing.transition(.opacity)
            }

            if expanded {
                ZStack {
                    IslandPanelContent(model: model, env: env, actions: actions)
                        .opacity(model.dropTargeting ? 0.16 : 1)
                        .allowsHitTesting(!model.dropTargeting)
                    if model.dropTargeting {
                        VStack(alignment: .leading, spacing: 10 * s) {
                            Image(systemName: "tray.and.arrow.down").font(.system(size: 26 * s, weight: .light))
                            Text("松手，公主接着").font(.system(size: 16 * s, weight: .medium))
                            Text("文件只放进本机暂存 · 不自动上传")
                                .font(.system(size: 10 * s)).foregroundStyle(.white.opacity(0.45))
                        }
                        .foregroundStyle(.white.opacity(0.9))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                        .allowsHitTesting(false)
                    }
                }
                    .frame(width: infoWidth, height: bodyHeight - 24 * s, alignment: .topLeading)
                    .position(x: infoX0 + infoWidth / 2, y: bodyMidY)
                    .transition(.asymmetric(
                        insertion: reducedMotion ? .opacity : .opacity.combined(with: .offset(x: -14)).animation(.spring(response: 0.42, dampingFraction: 0.86).delay(0.09)),
                        removal: .opacity.animation(.easeOut(duration: 0.1))
                    ))
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(shape)
        .contentShape(shape)
        .onTapGesture { model.toast != nil ? actions.tapToast() : actions.expand() }
        .onDrop(of: [.fileURL, .plainText], isTargeted: Binding(get: { model.dropTargeting }, set: { actions.setDropTargeting($0) })) { providers in
            handleDrop(providers)
        }
        .shadow(color: .black.opacity(idleCollapsed ? 0 : 0.40), radius: idleCollapsed ? 0 : (expanded ? 22 : 10), y: idleCollapsed ? 0 : (expanded ? 9 : 3))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(reducedMotion ? IslandMotionTokens.reducedFade : IslandMotionTokens.expand, value: expanded)
        .animation(reducedMotion ? IslandMotionTokens.reducedFade : IslandMotionTokens.standard, value: model.page)
        .animation(reducedMotion ? nil : .easeInOut(duration: 0.28), value: model.toast?.id)
        .animation(reducedMotion ? nil : .easeInOut(duration: 0.28), value: model.dropTargeting)
        .animation(reducedMotion ? nil : .easeInOut(duration: 0.28), value: model.lyric == nil)
        .animation(reducedMotion ? nil : .easeInOut(duration: 0.3), value: pet.state)
        .environment(\.colorScheme, .dark)
        .environment(\.islandReducedMotion, reducedMotion)
    }

    private var sceneSignal: PetSceneSignal {
        if UIReview.isEnabled, CommandLine.arguments.contains("--pet-idle") { return .normal }
        if voice.isListening { return .listening }
        if voice.isSpeaking { return .speaking }
        if !env.manus.pending.isEmpty { return .waiting }
        if brain.chatBusy { return .thinking }
        if !env.manus.running.isEmpty { return .working }
        return .normal
    }

    private var poseCaption: String {
        if voice.isListening { return "正在认真听你" }
        if voice.isSpeaking { return "轻声回应你" }
        if brain.chatBusy { return "想一想，再行动" }
        if attention.isQuiet { return "我陪你安静一会儿" }
        if model.page == .cat, case .form = activity.pose { return "按住摸摸头" }
        switch activity.pose {
        case .form: return "\(settings.displayName) · \(pet.state.shortTitle)"
        default: return "\(settings.displayName) · \(activity.pose.title)中"
        }
    }

    // MARK: Collapsed

    private var rightWing: some View {
        ZStack {
            if !model.hasNotch {
                Image(systemName: pet.state.symbol)
                    .font(.system(size: 11 * s, weight: .bold))
                    .foregroundStyle(theme)
                    .position(x: size.width / 2, y: rowMidY)
            }
            if model.dropTargeting {
                Image(systemName: "tray.and.arrow.down.fill")
                    .font(.system(size: 17 * s, weight: .medium)).foregroundStyle(.white)
                    .position(x: rightWingX - 2, y: rowMidY)
            } else if let toast = model.toast {
                VStack(spacing: 1) {
                    Image(systemName: toast.symbol).font(.system(size: 11 * s, weight: .medium))
                    Text(toast.detail ?? String(toast.text.prefix(5))).font(.system(size: 7 * s, weight: .medium)).lineLimit(1)
                }
                .foregroundStyle(.white.opacity(0.9)).frame(width: wingW - 4)
                .position(x: rightWingX - 2, y: rowMidY)
                .help(toast.text + (toast.body.map { " · " + $0 } ?? ""))
            } else if let lyric = model.lyric {
                Text(lyric).font(.system(size: 8.5 * s)).lineLimit(1)
                    .foregroundStyle(.white.opacity(0.7)).frame(width: wingW - 4)
                    .position(x: rightWingX - 2, y: rowMidY).help(lyric)
            } else if let item = activity.wing {
                WingView(item: item, scale: s, height: model.topInset)
                    .id(item.id)
                    .transition(.asymmetric(insertion: .scale(scale: 0.6).combined(with: .opacity), removal: .opacity))
                    .position(x: rightWingX - 2, y: rowMidY)
            }
            if settings.paused || settings.pinned != nil {
                Image(systemName: settings.paused ? "pause.circle.fill" : "pin.circle.fill")
                    .font(.system(size: 8 * s, weight: .bold))
                    .foregroundStyle(theme)
                    .background(Circle().fill(Color.black))
                    .position(x: rightWingX + wingW / 2 - 7 * s, y: model.topInset - 7 * s)
            }
        }
        .animation(reducedMotion ? nil : .spring(response: 0.45, dampingFraction: 0.8), value: activity.wing?.id)
        .allowsHitTesting(false)
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        // Finder and native NSDraggingSource may expose a file URL as plain text
        // through SwiftUI. The live drag pasteboard is authoritative at drop time.
        let nativeFiles = (NSPasteboard(name: .drag).readObjects(forClasses: [NSURL.self],
                           options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        if !nativeFiles.isEmpty {
            dropRequest = UUID()
            actions.dropFiles(Array(nativeFiles.prefix(128)))
            return true
        }
        let files = Array(providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }.prefix(128))
        let token = UUID()
        dropRequest = token
        if !files.isEmpty {
            // Lift the paw immediately. Provider decoding is local and asynchronous;
            // stale completions and timeouts cannot claim that a file was received.
            actions.setDropTargeting(true)
            let group = DispatchGroup()
            let collector = URLCollector()
            for provider in files {
                group.enter()
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    if let url, url.isFileURL { collector.add(url) }
                    group.leave()
                }
            }
            group.notify(queue: .main) {
                MainActor.assumeIsolated {
                    guard dropRequest == token else { return }
                    dropRequest = UUID()
                    actions.dropFiles(collector.urls)
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
                MainActor.assumeIsolated {
                    guard dropRequest == token else { return }
                    dropRequest = UUID()
                    actions.dropFiles([])
                }
            }
            return true
        }
        if let provider = providers.first(where: { $0.canLoadObject(ofClass: NSString.self) }) {
            _ = provider.loadObject(ofClass: NSString.self) { value, _ in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard dropRequest == token else { return }
                        dropRequest = UUID()
                        actions.setDropTargeting(false)
                        if let text = value as? String, !text.isEmpty {
                            if let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)), url.isFileURL {
                                actions.dropFiles([url])
                            } else { actions.dropText(text) }
                        }
                    }
                }
            }
            return true
        }
        actions.setDropTargeting(false)
        return false
    }

}

final class URLCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [URL] = []
    func add(_ url: URL) { lock.lock(); storage.append(url); lock.unlock() }
    var urls: [URL] { lock.lock(); defer { lock.unlock() }; return storage }
}

/// Collapsed right wing, Dynamic Island "compact" style (Apple HIG):
/// a bare glyph / logo mark with no container, plus the key live info on its right.
/// · every glyph sits in the same box (matches the cat's height);
/// · motion: native spinner = working on it, soft breathing = needs you, otherwise still;
/// · trailing: a number, music bars, or the spinner.
struct WingView: View {
    @Environment(\.islandReducedMotion) private var reduceMotion
    let item: WingItem
    let scale: CGFloat
    let height: CGFloat
    static func diameter(height: CGFloat) -> CGFloat { min(max(18, (height + 5) * 0.78), height - 1) }
    /// Main glyph box: about the cat's visible height.
    static func glyphBox(height: CGFloat) -> CGFloat { diameter(height: height) * 0.95 }
    private var isManus: Bool { item.kind == .manusWaiting || item.kind == .manusRunning }

    var body: some View {
        let s = scale
        let box = Self.glyphBox(height: height)
        HStack(spacing: 5 * s) {
            glyph(box: box)
                .frame(width: box, height: box)
                .modifier(WingBreathe(active: item.pulse && !reduceMotion && item.kind != .manusWaiting))
                .overlay(alignment: .topTrailing) {
                    if let dot = item.dot { StatusDot(color: dot, size: max(6, 7 * s)).offset(x: 2 * s, y: -1 * s) }
                }
            if item.kind == .music {
                WingEqualizer(color: item.icon.map(ArtworkTint.color) ?? item.tint, scale: s).frame(width: 18 * s, height: 14 * s)
            } else if let text = item.text {
                WingNumber(text: text, tint: item.tint, scale: s)
            } else if item.kind == .manusWaiting {
                WingWaitDot(color: item.tint, size: 15 * s)
            } else if item.spin {
                WingSpinner(color: item.tint, size: 15 * s)
            }
        }
        .frame(height: height)
    }

    @ViewBuilder
    private func glyph(box: CGFloat) -> some View {
        if item.kind == .music {
            // Album art the way the iPhone island shows it: a small rounded square.
            WingCover(artwork: item.icon, scale: scale)
                .frame(width: box * 0.9, height: box * 0.9)
                .clipShape(RoundedRectangle(cornerRadius: box * 0.22, style: .continuous))
        } else if isManus, ManusLogo.template != nil {
            // Logo mark without a container, in the state colour.
            ManusLogoMark(color: meowIvory)
                .frame(width: box * 0.96, height: box * 0.96)
        } else if let icon = item.icon {
            // Foreground app: its own native icon, untouched.
            Image(nsImage: AppIconTrim.image(icon)).resizable().interpolation(.high).scaledToFit()
        } else if let symbol = item.symbol {
            Image(systemName: symbol)
                .resizable().scaledToFit()
                .fontWeight(.semibold)
                .foregroundStyle(item.tint)
                .frame(width: box * 0.82, height: box * 0.82)
        }
    }
}

/// Soft opacity breathing for "needs you" (no scaling, no glow).
struct WingBreathe: ViewModifier {
    let active: Bool
    func body(content: Content) -> some View {
        if active {
            TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
                let k = 0.5 + 0.5 * sin(context.date.timeIntervalSinceReferenceDate * 2.4)
                content.opacity(0.45 + 0.55 * k)
            }
        } else { content }
    }
}

/// "Waiting for you" — the running spinner's counterpart: a yellow ring that softly breathes.
struct WingWaitDot: View {
    @Environment(\.islandReducedMotion) private var reduceMotion
    let color: Color
    let size: CGFloat
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion)) { context in
            let k = reduceMotion ? 1 : 0.5 + 0.5 * sin(context.date.timeIntervalSinceReferenceDate * 2.4)
            Circle()
                .stroke(color, lineWidth: max(1.6, size * 0.14))
                .frame(width: size * 0.8, height: size * 0.8)
                .opacity(0.45 + 0.55 * k)
                .frame(width: size, height: size)
        }
        .accessibilityLabel("等你确认")
    }
}

/// The system activity indicator look: 8 fading spokes stepping round.
struct WingSpinner: View {
    @Environment(\.islandReducedMotion) private var reduceMotion
    let color: Color
    let size: CGFloat
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.1)) { context in
            let step = reduceMotion ? 0 : Int(context.date.timeIntervalSinceReferenceDate * 10) % 8
            ZStack {
                ForEach(0..<8, id: \.self) { i in
                    Capsule()
                        .fill(color.opacity(0.25 + 0.75 * Double((i - step + 8) % 8) / 7))
                        .frame(width: size * 0.13, height: size * 0.3)
                        .offset(y: -size * 0.33)
                        .rotationEffect(.degrees(Double(i) * 45))
                }
            }
            .frame(width: size, height: size)
        }
        .accessibilityLabel("正在处理")
    }
}

/// "Needs you": the whole ring softly breathes (no scaling, no glow), same rhythm everywhere.
struct WingBreathRing: View {
    @Environment(\.islandReducedMotion) private var reduceMotion
    let color: Color
    let lineWidth: CGFloat
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion)) { context in
            let k = reduceMotion ? 1 : 0.5 + 0.5 * sin(context.date.timeIntervalSinceReferenceDate * 2.4)
            Circle().stroke(color, lineWidth: lineWidth).opacity(0.3 + 0.7 * k)
        }
        .allowsHitTesting(false)
    }
}

/// Colored status dot with a soft breathing halo (static when motion is reduced).
struct StatusDot: View {
    @Environment(\.islandReducedMotion) private var reduceMotion
    let color: Color
    let size: CGFloat
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20.0, paused: reduceMotion)) { context in
            let k = reduceMotion ? 0 : 0.5 + 0.5 * sin(context.date.timeIntervalSinceReferenceDate * 3.2)
            ZStack {
                Circle().fill(color.opacity(0.35 * k)).frame(width: size * (1.15 + 0.55 * k), height: size * (1.15 + 0.55 * k))
                Circle().fill(color).frame(width: size, height: size)
                    .overlay(Circle().stroke(Color.black, lineWidth: max(1.2, size * 0.22)))
            }
            .frame(width: size * 2.2, height: size * 2.2)
        }
        .frame(width: size, height: size)
        .allowsHitTesting(false)
    }
}

/// Slow opacity breathing (0.45 ↔ 0.85) for calm attention states.
struct BreatheOpacity: ViewModifier {
    @Environment(\.islandReducedMotion) private var reduceMotion
    let active: Bool
    func body(content: Content) -> some View {
        if active && !reduceMotion {
            TimelineView(.animation(minimumInterval: 1.0 / 20.0)) { context in
                let k = 0.5 + 0.5 * sin(context.date.timeIntervalSinceReferenceDate * 2.2)
                content.opacity(0.45 + 0.4 * k)
            }
        } else {
            content.opacity(active ? 0.75 : 1)
        }
    }
}

struct PulseModifier: ViewModifier {
    @Environment(\.islandReducedMotion) private var reduceMotion
    let active: Bool
    let color: Color
    func body(content: Content) -> some View {
        if active && !reduceMotion {
            TimelineView(.animation(minimumInterval: 1.0 / 20.0)) { context in
                let t = context.date.timeIntervalSinceReferenceDate
                let k = 0.5 + 0.5 * sin(t * 5)
                content
                    .scaleEffect(1 + 0.08 * k)
                    .shadow(color: color.opacity(0.4 + 0.5 * k), radius: 2 + 4 * k)
            }
        } else {
            content
        }
    }
}

struct SpinRing: View {
    @Environment(\.islandReducedMotion) private var reduceMotion
    let color: Color
    var lineWidth: CGFloat = 1.6
    /// Faint full circle behind the moving arc.
    var track = false
    /// Seconds per revolution.
    var period: Double = 1.4
    var body: some View {
        ZStack {
            if track { Circle().stroke(color.opacity(0.18), lineWidth: lineWidth) }
            if reduceMotion { arc }
            else {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
                    let angle = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period) / period * 360
                    arc.rotationEffect(.degrees(angle))
                }
            }
        }
        .allowsHitTesting(false)
    }
    private var arc: some View {
        Circle().trim(from: 0, to: 0.3)
            .stroke(AngularGradient(colors: [color.opacity(0), color], center: .center, startAngle: .degrees(0), endAngle: .degrees(108)),
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
    }
}

struct ToastRow: View {
    let toast: IslandToast
    let scale: CGFloat

    var body: some View {
        let s = scale
        if let progress = toast.progress {
            HStack(spacing: 9 * s) {
                Image(systemName: toast.symbol)
                    .font(.system(size: 20 * s, weight: .semibold))
                    .foregroundStyle(toast.color)
                    .frame(width: 28 * s)
                    .contentTransition(.symbolEffect(.replace))
                VStack(alignment: .leading, spacing: 3 * s) {
                    if toast.kind != "volume" {
                        Text(toast.text)
                            .font(.system(size: 10.5 * s, weight: .semibold, design: .rounded))
                            .foregroundStyle(meowIvory.opacity(0.85))
                            .lineLimit(1)
                    }
                    GeometryReader { geometry in
                        ZStack(alignment: .leading) {
                            Capsule().fill(meowIvory.opacity(0.14))
                            Capsule()
                                .fill(toast.color)
                                .frame(width: max(4, geometry.size.width * min(1, max(0, progress))))
                                .animation(.spring(response: 0.25, dampingFraction: 0.9), value: progress)
                        }
                    }
                    .frame(height: 5 * s)
                }
                if let detail = toast.detail {
                    Text(detail)
                        .font(.system(size: 11 * s, weight: .heavy, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(meowIvory.opacity(0.9))
                        .frame(minWidth: 30 * s, alignment: .trailing)
                }
            }
            .padding(.horizontal, 6 * s)
            .frame(maxHeight: .infinity)
        } else {
            HStack(alignment: .center, spacing: 9 * s) {
                ZStack(alignment: .bottomTrailing) {
                    if let icon = toast.icon {
                        Image(nsImage: icon).resizable().interpolation(.high).scaledToFit().frame(width: 34 * s, height: 34 * s)
                    } else {
                        Image(systemName: toast.symbol)
                            .font(.system(size: 20 * s, weight: .semibold))
                            .foregroundStyle(toast.color)
                            .frame(width: 34 * s, height: 34 * s)
                            .background(toast.color.opacity(0.16), in: Circle())
                    }
                }
                VStack(alignment: .leading, spacing: 2 * s) {
                    Text(toast.text)
                        .font(.system(size: 12.5 * s, weight: .semibold, design: .rounded))
                        .foregroundStyle(meowIvory.opacity(0.95))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    if let body = toast.body {
                        Text(body)
                            .font(.system(size: 11 * s, weight: .regular))
                            .foregroundStyle(meowIvory.opacity(0.62))
                            .lineLimit(2)
                    }
                }
                Spacer(minLength: 0)
                if toast.url != nil || toast.kind == "manus-wait" {
                    Image(systemName: "arrow.up.right.circle.fill")
                        .font(.system(size: 13 * s, weight: .bold))
                        .foregroundStyle(toast.color.opacity(0.8))
                }
            }
            .padding(.horizontal, 4 * s)
            .frame(maxHeight: .infinity)
        }
    }
}

// MARK: Expanded shell

struct IslandPanelContent: View {
    @ObservedObject var model: IslandModel
    let env: MeowEnv
    @ObservedObject var pet: PetController
    @ObservedObject var settings: SettingsStore
    @ObservedObject var manus: ManusStore
    @ObservedObject var media: MediaMonitor
    @ObservedObject var voice: VoiceController
    @ObservedObject var attention: AttentionCenter
    let actions: IslandActions
    @Namespace private var navNamespace
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    private var reducedMotion: Bool { systemReduceMotion || settings.motion == .still }

    init(model: IslandModel, env: MeowEnv, actions: IslandActions) {
        self.model = model
        self.env = env
        self.pet = env.pet
        self.settings = env.settings
        self.manus = env.manus
        self.media = env.media
        self.voice = env.voice
        self.attention = env.attention
        self.actions = actions
    }

    private var s: CGFloat { model.scale }
    private var theme: Color { pet.state.theme }

    var body: some View {
        VStack(alignment: .leading, spacing: 8 * s) {
            header.frame(height: 32 * s)
            ZStack(alignment: .topLeading) {
                IslandPageSurface(page: model.page, model: model, env: env, actions: actions, reducedMotion: reducedMotion)
                    .id(model.page)
                    .transition(.islandPageTurn(direction: model.pageDirection, reducedMotion: reducedMotion))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .clipped()
        }
    }

    private func badge(for page: IslandPage) -> Bool {
        switch page {
        case .manus: return !manus.pending.isEmpty
        case .music: return media.isPlaying
        default: return false
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 8 * s) {
            Text(model.page == .cat ? settings.displayName : model.page.title)
                .font(.system(size: 16 * s, weight: .semibold))
                .foregroundStyle(meowIvory)
                .lineLimit(1).minimumScaleFactor(0.8).truncationMode(.middle)
            if model.page == .cat {
                HStack(spacing: 3) {
                    Image(systemName: voice.isListening ? "waveform" : attention.isQuiet ? "moon.stars.fill" : pet.state.symbol)
                    Text(voice.isListening ? "倾听中" : voice.isPreparing ? "等待授权" : attention.isQuiet ? "安静陪伴" : pet.state.shortTitle).lineLimit(1)
                }
                .font(.system(size: 9 * s, weight: .medium))
                .padding(.horizontal, 6 * s)
                .padding(.vertical, 4 * s)
                .background(theme.opacity(0.085), in: Capsule())
                .foregroundStyle(theme)
                .fixedSize()
            }
            Spacer(minLength: 4)
            HStack(spacing: 3 * s) {
                ForEach(IslandPage.allCases) { page in
                    PageNavButton(page: page, selected: model.page == page, hasBadge: badge(for: page), scale: s, namespace: navNamespace, reducedMotion: reducedMotion) { actions.setPage(page) }
                }
            }
            .padding(.horizontal, 1 * s).fixedSize(horizontal: true, vertical: false)
            Button(action: actions.openSettings) {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 13 * s, weight: .regular))
                    .frame(width: 28 * s, height: 32 * s)
                    .foregroundStyle(meowIvory.opacity(0.65))
                    .contentShape(Circle())
            }
            .buttonStyle(IslandControlStyle(reducedMotion: reducedMotion))
            .help("设置")
        }
    }
}


private struct IslandPageSurface: View {
    let page: IslandPage
    @ObservedObject var model: IslandModel
    let env: MeowEnv
    let actions: IslandActions
    let reducedMotion: Bool
    private var s: CGFloat { model.scale }
    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            content
                .frame(maxWidth: .infinity, minHeight: 154 * s, alignment: .topLeading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .allowsHitTesting(page == model.page)
            .accessibilityHidden(page != model.page)
    }
    @ViewBuilder private var content: some View {
        switch page {
        case .cat: CatPage(env: env, scale: s, actions: actions)
        case .music: VinylMusicPage(media: env.media, scale: s, actions: actions, reduceMotion: reducedMotion)
        case .tools: ToolsPage(model: model, tools: env.tools, settings: env.settings, actions: actions)
        case .manus: ManusPage(env: env, scale: s, actions: actions)
        case .focus: FocusPage(companion: env.companion, calendar: env.calendar, settings: env.settings, theme: env.pet.state.theme, scale: s, actions: actions)
        case .today: TodayPage(companion: env.companion, brain: env.brain, settings: env.settings, theme: env.pet.state.theme, scale: s)
        }
    }
}


/// "12m" → big rounded digits + a small, dimmer unit, sharing one baseline.
struct WingNumber: View {
    let text: String
    let tint: Color
    let scale: CGFloat
    var body: some View {
        let digits = String(text.prefix { $0.isNumber })
        let unit = String(text.dropFirst(digits.count))
        HStack(alignment: .firstTextBaseline, spacing: 1 * scale) {
            if !digits.isEmpty {
                Text(digits).font(.system(size: 13 * scale, weight: .semibold, design: .rounded)).monospacedDigit()
            }
            if !unit.isEmpty {
                Text(unit).font(.system(size: digits.isEmpty ? 11.5 * scale : 10.5 * scale, weight: .semibold, design: .rounded))
                    .opacity(digits.isEmpty ? 1 : 0.75)
            }
        }
        .foregroundStyle(tint)
        .lineLimit(1)
        .fixedSize()
    }
}

/// Collapsed "now playing": a small rounded cover, like the iPhone Dynamic Island.
struct WingCover: View {
    let artwork: NSImage?
    let scale: CGFloat
    var body: some View {
        Group {
            if let artwork { Image(nsImage: artwork).resizable().interpolation(.high).scaledToFill() }
            else {
                ZStack {
                    Color(white: 0.12)
                    Image(systemName: "music.note").font(.system(size: 10 * scale, weight: .semibold)).foregroundStyle(meowIvory.opacity(0.75))
                }
            }
        }
        .clipShape(Circle())
    }
}

/// Soft, light accent taken from the cover so the bars match the song.
@MainActor
enum ArtworkTint {
    private static var cache: [ObjectIdentifier: Color] = [:]
    static func color(_ image: NSImage) -> Color {
        let key = ObjectIdentifier(image)
        if let hit = cache[key] { return hit }
        var result = meowIvory
        if let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
           let small = rep.converting(to: .deviceRGB, renderingIntent: .default) {
            var r = 0.0, g = 0.0, b = 0.0, n = 0.0
            let step = max(1, small.pixelsWide / 16)
            for y in stride(from: 0, to: small.pixelsHigh, by: step) {
                for x in stride(from: 0, to: small.pixelsWide, by: step) {
                    guard let c = small.colorAt(x: x, y: y) else { continue }
                    let sat = c.saturationComponent, bri = c.brightnessComponent
                    let w = 0.2 + sat * bri   // favour colourful pixels over grey/black
                    r += c.redComponent * w; g += c.greenComponent * w; b += c.blueComponent * w; n += w
                }
            }
            if n > 0 {
                let base = NSColor(red: r / n, green: g / n, blue: b / n, alpha: 1)
                // Lift into a soft pastel so it reads on pure black without looking loud.
                let soft = NSColor(hue: base.hueComponent, saturation: min(0.45, base.saturationComponent * 0.9),
                                   brightness: 0.92, alpha: 1)
                result = Color(nsColor: soft)
            }
        }
        cache[key] = result
        return result
    }
}

/// Four soft bars that dance with the music; still when motion is reduced.
struct WingEqualizer: View {
    @Environment(\.islandReducedMotion) private var reduceMotion
    let color: Color
    let scale: CGFloat
    private static let speeds: [Double] = [3.1, 4.3, 2.6, 3.7]
    private static let phases: [Double] = [0.0, 1.9, 3.4, 0.8]
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            HStack(alignment: .center, spacing: 2.2 * scale) {
                ForEach(0..<4, id: \.self) { i in
                    let a = sin(t * Self.speeds[i] + Self.phases[i])
                    let b = sin(t * Self.speeds[i] * 1.73 + Self.phases[i] * 2)
                    let k = reduceMotion ? [0.45, 0.8, 0.6, 0.35][i] : 0.28 + 0.72 * abs(a * 0.65 + b * 0.35)
                    Capsule().fill(color)
                        .frame(width: 2.4 * scale, height: max(3 * scale, 14 * scale * k))
                }
            }
            .frame(height: 14 * scale)
        }
    }
}
