import AppKit
import SwiftUI

/// Content-only music page. No network, preference writes, or automatic player commands.
@MainActor
struct VinylMusicPage: View {
    @ObservedObject var media: MediaMonitor
    let scale: CGFloat
    let actions: IslandActions // Kept for the existing page integration contract.
    let reduceMotion: Bool
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @State private var appeared = false
    @State private var windowVisible = false
    @State private var back = false
    @State private var turn: Double = 0
    @State private var drag: CGFloat = 0
    @State private var phase: Double = 0
    @State private var spinStart: Date?

    init(media: MediaMonitor, scale: CGFloat, actions: IslandActions, reduceMotion: Bool = false) {
        self.media = media
        self.scale = scale
        self.actions = actions
        self.reduceMotion = reduceMotion
    }

    static func contentHeight(scale: CGFloat) -> CGFloat { 168 * scale }
    private var s: CGFloat { max(0.1, scale) }
    private var reduced: Bool { reduceMotion || systemReduceMotion }
    private var fixture: String { UIReview.isEnabled ? UIReview.variant : "" }
    private var playing: Bool { media.now?.playing == true && fixture != "music-paused" }
    private var shouldSpin: Bool {
        playing && appeared && windowVisible && !reduced
    }
    private var flipAngle: Double {
        if fixture == "music-half" { return reduced ? (back ? 180 : 0) : 72 }
        return turn + Double(drag)
    }

    var body: some View {
        Group {
            if let now = media.now {
                HStack(alignment: .top, spacing: 12 * s) {
                    turntable
                    VStack(alignment: .leading, spacing: 8 * s) {
                        VStack(alignment: .leading, spacing: 4 * s) {
                            Text(now.title).font(.system(size: 16 * s, weight: .semibold, design: .rounded))
                                .foregroundStyle(meowIvory).lineLimit(1)
                            Text(now.artist.isEmpty ? "未知歌手" : now.artist)
                                .font(.system(size: 11 * s, weight: .medium))
                                .foregroundStyle(meowIvory.opacity(0.56)).lineLimit(1)
                        }.frame(height: 44 * s, alignment: .topLeading)
                        progress(position: now.currentPosition, duration: now.duration)
                        HStack(spacing: 8 * s) {
                            control("backward.fill", label: "上一首", action: media.previous)
                            control(playing ? "pause.fill" : "play.fill", label: playing ? "暂停" : "播放", primary: true, action: media.togglePlay)
                            control("forward.fill", label: "下一首", action: media.next)
                            Spacer(minLength: 0)
                        }
                        Button { performUserAction(media.openPlayer) } label: {
                            HStack(spacing: 4 * s) {
                                Text("打开\(now.playerName)")
                            }
                            .font(.system(size: 10 * s, weight: .medium))
                            .foregroundStyle(meowIvory.opacity(0.6))
                            .frame(minHeight: 20 * s, alignment: .leading)
                            .contentShape(Rectangle())
                        }.buttonStyle(IslandControlStyle(reducedMotion: reduced))
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                VStack(alignment: .leading, spacing: 12 * s) {
                    Image(systemName: "opticaldisc").font(.system(size: 28 * s, weight: .ultraLight)).foregroundStyle(moodPink)
                    Text("还没有正在播放的音乐").font(.system(size: 14 * s, weight: .semibold)).foregroundStyle(meowIvory)
                    Text("在 Spotify 或 Apple 音乐播放后，唱片、封面与已有歌词会在这里出现。")
                        .font(.system(size: 11 * s)).foregroundStyle(meowIvory.opacity(0.5)).lineLimit(2)
                }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .frame(height: Self.contentHeight(scale: s), alignment: .topLeading)
        .background {
            VinylWindowVisibility { visible in windowVisible = visible }.frame(width: 0, height: 0)
        }
        .onAppear {
            appeared = true
            if fixture == "music-back" { back = true; turn = 180 }
            reconcileSpin()
        }
        .onDisappear { appeared = false; reconcileSpin() }
        .onChange(of: shouldSpin) { _, _ in reconcileSpin() }
    }

    private var turntable: some View {
        VStack(spacing: 4 * s) {
            ZStack {
                if reduced {
                    if back {
                        lyricSide.transition(.opacity)
                    } else {
                        recordSide.transition(.opacity)
                    }
                } else {
                    recordSide.modifier(VinylFace(angle: flipAngle, rear: false))
                    lyricSide.modifier(VinylFace(angle: flipAngle, rear: true))
                }
            }
            .frame(width: 148 * s, height: 148 * s)
            .contentShape(Rectangle())
            .gesture(flipGesture)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(back ? "歌词背面" : "黑胶唱片")
            .accessibilityValue(back ? lyricText : "封面正面")
            .accessibilityHint("点按或横向轻拖翻面")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { toggleSide() }
            Text(back ? "轻点 · 回到唱片" : "轻点 / 轻拖 · 翻到歌词")
                .font(.system(size: 9.5 * s, weight: .medium))
                .foregroundStyle(meowIvory.opacity(0.50))
                .frame(height: 16 * s)
        }.frame(width: 148 * s)
    }

    private var recordSide: some View {
        ZStack(alignment: .topTrailing) {
            Group {
                if shouldSpin && !back {
                    TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
                        disc(angle: angle(at: context.date))
                    }
                } else {
                    disc(angle: angle(at: Date()))
                }
            }.frame(width: 136 * s, height: 136 * s).offset(x: -4 * s, y: 8 * s)
            tonearm
        }.frame(width: 148 * s, height: 148 * s)
    }

    private func disc(angle: Double) -> some View {
        ZStack {
            Circle().fill(Color.black)
            Circle().fill(RadialGradient(colors: [meowRaised.opacity(0.45), Color.black, meowRaised.opacity(0.8)], center: .center, startRadius: 18 * s, endRadius: 68 * s))
            VinylGrooves().stroke(meowIvory.opacity(0.10), lineWidth: 0.45 * s).padding(5 * s)
            Circle().stroke(meowLine, lineWidth: 0.7 * s).padding(2 * s)
            ZStack {
                Circle().fill(moodPink.opacity(0.78))
                if let artwork = media.artwork {
                    Image(nsImage: artwork).resizable().scaledToFill()
                } else {
                    Image(systemName: "music.note").font(.system(size: 21 * s, weight: .light)).foregroundStyle(meowCanvas)
                }
            }.frame(width: 52 * s, height: 52 * s).clipShape(Circle())
                .overlay { Circle().stroke(meowIvory.opacity(0.2), lineWidth: 1 * s) }
                .rotationEffect(.degrees(angle))
            Circle().fill(meowCanvas).frame(width: 7 * s, height: 7 * s)
                .overlay { Circle().stroke(meowIvory.opacity(0.35), lineWidth: 0.7 * s) }
            // Light is stationary in the room; only the actual label rotates.
            Circle().fill(AngularGradient(stops: [
                .init(color: .clear, location: 0), .init(color: meowIvory.opacity(0.10), location: 0.12),
                .init(color: .clear, location: 0.23), .init(color: .clear, location: 0.58),
                .init(color: meowIvory.opacity(0.07), location: 0.65), .init(color: .clear, location: 0.75),
                .init(color: .clear, location: 1)
            ], center: .center))
                .mask { Circle().stroke(lineWidth: 39 * s).padding(20 * s) }
        }.shadow(color: .black.opacity(0.32), radius: 4 * s, y: 4 * s)
    }

    private var tonearm: some View {
        ZStack(alignment: .top) {
            Path { path in
                path.move(to: CGPoint(x: 12 * s, y: 10 * s))
                path.addLine(to: CGPoint(x: 12 * s, y: 46 * s))
                path.addLine(to: CGPoint(x: 3 * s, y: 61 * s))
            }.stroke(LinearGradient(colors: [meowIvory.opacity(0.8), meowIvory.opacity(0.35)], startPoint: .leading, endPoint: .trailing), style: StrokeStyle(lineWidth: 3 * s, lineCap: .round, lineJoin: .round))
            RoundedRectangle(cornerRadius: 2 * s).fill(moodPink).frame(width: 7 * s, height: 14 * s)
                .rotationEffect(.degrees(28)).offset(x: -9 * s, y: 56 * s)
            Circle().fill(meowRaised).frame(width: 19 * s, height: 19 * s)
                .overlay { Circle().stroke(meowIvory.opacity(0.25), lineWidth: 1 * s) }
            Circle().fill(meowIvory.opacity(0.55)).frame(width: 5 * s, height: 5 * s).offset(y: 7 * s)
        }.frame(width: 24 * s, height: 76 * s)
            .rotationEffect(.degrees(playing ? 24 : -12), anchor: UnitPoint(x: 0.5, y: 10.0 / 76.0))
            .animation(reduced ? nil : .easeInOut(duration: 0.45), value: playing)
            .offset(x: -2 * s, y: 4 * s)
            .allowsHitTesting(false)
    }

    private var lyricIndex: Int? {
        guard let now = media.now else { return nil }
        return media.lyrics.lastIndex { $0.time <= now.currentPosition + 0.3 }
    }
    private var lyricText: String {
        if let current = media.currentLyric { return current }
        if let first = media.lyrics.first { return first.text }
        return media.lyricsState.isEmpty ? "这首歌暂时没有同步歌词" : media.lyricsState
    }
    private var nextLyric: String? {
        guard let index = lyricIndex, media.lyrics.indices.contains(index + 1) else { return nil }
        let text = media.lyrics[index + 1].text
        return text.isEmpty ? nil : text
    }
    private var lyricSide: some View {
        VStack(alignment: .leading, spacing: 8 * s) {
            HStack(spacing: 4 * s) {
                Circle().fill(moodPink).frame(width: 4 * s, height: 4 * s)
                Text("B SIDE · 歌词").font(.system(size: 9 * s, weight: .semibold, design: .monospaced))
            }.foregroundStyle(moodPink)
            Rectangle().fill(meowLine).frame(height: 0.5 * s)
            Text(lyricText).font(.system(size: 12 * s, weight: .semibold, design: .rounded))
                .foregroundStyle(media.lyrics.isEmpty ? meowIvory.opacity(0.5) : meowIvory)
                .lineLimit(3).lineSpacing(3 * s)
                .frame(maxWidth: .infinity, minHeight: 48 * s, alignment: .leading)
            if let next = nextLyric {
                Text(next).font(.system(size: 10 * s)).foregroundStyle(meowIvory.opacity(0.38)).lineLimit(2)
            } else {
                Text(media.lyrics.isEmpty ? "不补写歌词，只等真实内容" : "随音乐，慢慢听")
                    .font(.system(size: 9 * s)).foregroundStyle(meowIvory.opacity(0.3)).lineLimit(1)
            }
            Spacer(minLength: 0)
        }.padding(12 * s).frame(width: 148 * s, height: 148 * s, alignment: .topLeading)
            .background(meowRaised.opacity(0.5), in: RoundedRectangle(cornerRadius: 8 * s))
            .overlay { RoundedRectangle(cornerRadius: 8 * s).stroke(meowLine, lineWidth: 0.6 * s) }
    }

    private func progress(position: Double, duration: Double) -> some View {
        VStack(spacing: 4 * s) {
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(meowLine)
                    Capsule().fill(moodPink.opacity(0.9)).frame(width: geometry.size.width * CGFloat(media.progress))
                }
            }.frame(height: 2 * s)
            HStack {
                Text(Self.time(position))
                Spacer()
                Text(Self.time(duration))
            }.font(.system(size: 9 * s, weight: .medium, design: .monospaced))
                .monospacedDigit().foregroundStyle(meowIvory.opacity(0.4))
        }.frame(height: 24 * s)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("播放进度")
            .accessibilityValue("\(Self.time(position))，共 \(Self.time(duration))")
    }

    private func control(_ symbol: String, label: String, primary: Bool = false, action: @escaping () -> Void) -> some View {
        Button { performUserAction(action) } label: {
            Image(systemName: symbol).font(.system(size: (primary ? 14 : 12) * s, weight: .semibold))
                .foregroundStyle(primary ? meowCanvas : meowIvory.opacity(0.85))
                .frame(width: 36 * s, height: 36 * s)
                .background(primary ? meowIvory : Color.clear, in: Circle())
                .contentShape(Circle())
        }.buttonStyle(IslandControlStyle(reducedMotion: reduced)).accessibilityLabel(label).help(label)
    }

    private func performUserAction(_ action: () -> Void) {
        guard !UIReview.isEnabled else { return }
        action()
    }

    private var flipGesture: some Gesture {
        DragGesture(minimumDistance: 6 * s)
            .onChanged { value in
                guard abs(value.translation.width) > abs(value.translation.height) * 1.15 else { return }
                if !reduced { drag = min(80, max(-80, value.translation.width / s * 1.9)) }
            }
            .onEnded { value in
                let commits = abs(value.translation.width) >= 28 * s && abs(value.translation.width) > abs(value.translation.height) * 1.15
                withAnimation(flipAnimation) {
                    if commits { back.toggle(); turn += value.translation.width >= 0 ? 180 : -180 }
                    drag = 0
                }
            }
            .exclusively(before: TapGesture().onEnded { toggleSide() })
    }
    private var flipAnimation: Animation {
        reduced ? .easeInOut(duration: 0.18) : .spring(response: 0.48, dampingFraction: 0.82)
    }
    private func toggleSide() {
        withAnimation(flipAnimation) { back.toggle(); turn += 180; drag = 0 }
    }
    private func angle(at date: Date) -> Double {
        phase + (spinStart.map { max(0, date.timeIntervalSince($0)) * 18 } ?? 0)
    }
    private func reconcileSpin() {
        let now = Date()
        if shouldSpin {
            if spinStart == nil { spinStart = now }
        } else if spinStart != nil {
            phase = angle(at: now).truncatingRemainder(dividingBy: 360)
            spinStart = nil
        }
    }
    private static func time(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0:00" }
        let value = Int(min(seconds, 359999))
        return String(format: "%d:%02d", value / 60, value % 60)
    }
}

/// Evaluates front-face culling at every interpolated animation frame, not only at the endpoints.
struct VinylFace: AnimatableModifier {
    var angle: Double
    let rear: Bool
    var animatableData: Double { get { angle } set { angle = newValue } }
    func body(content: Content) -> some View {
        let rotation = angle + (rear ? 180 : 0)
        content.rotation3DEffect(.degrees(rotation), axis: (x: 0, y: 1, z: 0), perspective: 0.65)
            .opacity(cos(rotation * .pi / 180) > 0.0001 ? 1 : 0)
    }
}

private struct VinylGrooves: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let size = min(rect.width, rect.height)
        for index in 0..<22 {
            let inset = CGFloat(index) * size * 0.0105
            path.addEllipse(in: CGRect(x: rect.midX - size / 2 + inset, y: rect.midY - size / 2 + inset, width: size - inset * 2, height: size - inset * 2))
        }
        return path
    }
}

/// Stops the local animation clock when this view leaves its window or the window is occluded.
private struct VinylWindowVisibility: NSViewRepresentable {
    let changed: (Bool) -> Void
    func makeNSView(context: Context) -> VinylVisibilityView {
        let view = VinylVisibilityView()
        view.changed = changed
        return view
    }
    func updateNSView(_ nsView: VinylVisibilityView, context: Context) { nsView.changed = changed }
}

private final class VinylVisibilityView: NSView {
    var changed: ((Bool) -> Void)?
    private var observers: [NSObjectProtocol] = []
    private var last: Bool?
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        for name in [NSWindow.didChangeOcclusionStateNotification, NSApplication.didHideNotification, NSApplication.didUnhideNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                DispatchQueue.main.async { self?.report() }
            })
        }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); report() }
    override func viewDidHide() { super.viewDidHide(); report() }
    override func viewDidUnhide() { super.viewDidUnhide(); report() }
    private func report() {
        let visible = window?.occlusionState.contains(.visible) == true && !isHiddenOrHasHiddenAncestor && !NSApp.isHidden
        guard last != visible else { return }
        last = visible
        DispatchQueue.main.async { [weak self] in self?.changed?(visible) }
    }
    deinit { observers.forEach(NotificationCenter.default.removeObserver) }
}
