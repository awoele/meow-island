import AppKit
import SwiftUI

/// Fixed-size music surface; player integration stays in MediaMonitor.
@MainActor
struct NoirMusicPage: View {
    let ctx: NoirPageContext
    @ObservedObject private var media: MediaMonitor
    @Environment(\.accessibilityReduceMotion) private var systemReducedMotion
    @State private var back = false
    @State private var turn: Double = 0
    @State private var energy: CGFloat = 0
    @State private var scrubPosition: Double?
    @State private var showVolume = false
    @State private var volumeHide: Task<Void, Never>?
    @State private var browsingIndex: Int?
    @State private var lyricWheel: CGFloat = 0

    init(ctx: NoirPageContext) {
        self.ctx = ctx
        _media = ObservedObject(wrappedValue: ctx.env.media)
    }

    private var s: CGFloat { ctx.scale }
    private var reducedMotion: Bool { ctx.reducedMotion || systemReducedMotion }
    private var discSize: CGFloat { 178 * s }
    // The disc sits closer to the left edge; the text column keeps its right margin.
    private var detailWidth: CGFloat { max(0, ctx.size.width - 20 * s - discSize - 28 * s) }
    private var contentWidth: CGFloat { max(0, ctx.size.width - 20 * s) }
    private var position: Double { scrubPosition ?? media.now?.currentPosition ?? 0 }
    private var progress: CGFloat {
        guard let now = media.now, now.duration > 0 else { return 0 }
        return CGFloat(min(1, max(0, position / now.duration)))
    }
    private var lyricLines: [LyricLine] { media.lyrics.filter { !$0.text.isEmpty } }
    private var lyricIndex: Int {
        lyricLines.lastIndex { $0.time <= position + 0.3 } ?? 0
    }

    var body: some View {
        Group {
            if let now = media.now {
                ZStack(alignment: .topLeading) {
                    if reducedMotion {
                        if back { lyricBack(now) } else { playingContent(now) }
                    } else {
                        playingContent(now)
                            .modifier(VinylFace(angle: turn, rear: false))
                            .allowsHitTesting(!back)
                            .accessibilityHidden(back)
                        lyricBack(now)
                            .modifier(VinylFace(angle: turn, rear: true))
                            .allowsHitTesting(back)
                            .accessibilityHidden(!back)
                    }
                }
                .frame(width: contentWidth, height: 202 * s, alignment: .topLeading)
            } else {
                emptyContent
            }
        }
        .padding(.leading, 4 * s).padding(.trailing, 16 * s)
        .padding(.vertical, 12 * s)
        .frame(width: ctx.size.width, height: ctx.size.height, alignment: .topLeading)
        .background(Color.clear)
        .onAppear {
            energy = media.isPlaying && !reducedMotion ? 1 : 0
            if UIReview.isEnabled && UIReview.variant == "music-back" { back = true; turn = 180 }
        }
        .onChange(of: media.isPlaying) { _, _ in reconcileEnergy() }
        .onChange(of: reducedMotion) { _, _ in reconcileEnergy() }
        .onChange(of: media.now?.trackID) { _, _ in
            scrubPosition = nil
            media.cancelSeeking()
            browsingIndex = nil
        }
        .onDisappear {
            volumeHide?.cancel()
            media.cancelSeeking()
        }
        .transaction { transaction in
            if reducedMotion {
                transaction.animation = nil
                transaction.disablesAnimations = true
            }
        }
    }

    private func playingContent(_ now: NowPlaying) -> some View {
        HStack(alignment: .top, spacing: 28 * s) {
            artwork
                .frame(width: discSize, height: 202 * s, alignment: .center)

            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 6 * s) {
                    Text(now.title.isEmpty ? "未命名歌曲" : now.title)
                        .font(Noir.headline(s)).foregroundStyle(Noir.text).noirLines()
                        .frame(maxWidth: .infinity, minHeight: 18 * s, maxHeight: 18 * s, alignment: .leading)
                        .help(now.title)
                    HStack(spacing: 6 * s) {
                        Text(now.artist.isEmpty ? "未知歌手" : now.artist)
                            .font(Noir.callout(s)).foregroundStyle(Noir.secondary).noirLines()
                            .layoutPriority(1)
                            .help(now.artist)
                        Text("·").font(Noir.callout(s)).foregroundStyle(Noir.tertiary)
                        Button { media.openPlayer() } label: {
                            Text(now.playerName).font(Noir.callout(s)).foregroundStyle(Noir.tertiary).noirLines()
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(NoirPressStyle())
                        .help("打开\(now.playerName)")
                        .accessibilityLabel("打开\(now.playerName)")
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, minHeight: 17 * s, maxHeight: 17 * s, alignment: .leading)
                }
                .frame(height: 42 * s, alignment: .topLeading)
                Color.clear.frame(height: 12 * s)
                lyricsContent
                Color.clear.frame(height: 8 * s)
                progressContent(now)
                Color.clear.frame(height: 8 * s)
                controls(now)
            }
            .frame(width: detailWidth, height: 202 * s, alignment: .topLeading)
        }
        .frame(width: contentWidth, height: 202 * s, alignment: .topLeading)
        .background(Color.clear)
    }

    private var artwork: some View {
        ZStack {
            NoirVinylDisc(artwork: media.artwork, playing: media.now?.playing == true,
                          reducedMotion: reducedMotion, diameter: discSize, scale: s)
            if showVolume {
                HStack(spacing: 6 * s) {
                    Image(systemName: media.soundVolume == 0 ? "speaker.slash" : "speaker.wave.2")
                    Text("\(media.soundVolume)%").monospacedDigit()
                }
                .font(Noir.micro(s)).foregroundStyle(Noir.text)
                .padding(.horizontal, 10 * s).padding(.vertical, 5 * s)
                .background(Capsule().fill(Color.black.opacity(0.82)))
                .transition(.opacity)
                .allowsHitTesting(false)
            }
            MusicWheelCapture(scrolled: adjustVolume, clicked: {
                if media.now != nil { toggleSide() }
            }, clickTolerance: 4 * s)
            .frame(width: discSize, height: discSize)
            .clipShape(Circle())
        }
        .frame(width: discSize, height: discSize)
        .help("轻点看歌词，滚轮调音量")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("黑胶唱片")
        .accessibilityHint("轻点看歌词，滚轮调音量")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { if media.now != nil { toggleSide() } }
    }

    private var lyricText: String {
        if lyricLines.indices.contains(lyricIndex) { return lyricLines[lyricIndex].text }
        return media.lyricsState.isEmpty ? "这首歌暂无同步歌词" : media.lyricsState
    }
    private var nextLyric: String? {
        guard lyricLines.indices.contains(lyricIndex + 1) else { return nil }
        return lyricLines[lyricIndex + 1].text
    }
    private var previousLyric: String? {
        guard lyricLines.indices.contains(lyricIndex - 1) else { return nil }
        return lyricLines[lyricIndex - 1].text
    }
    // Three lines: previous · current (highlighted, centre) · next.
    private var lyricsContent: some View {
        VStack(alignment: .leading, spacing: 3 * s) {
            Text(previousLyric ?? " ").font(Noir.caption(s)).foregroundStyle(Noir.faint).noirLines()
                .frame(maxWidth: .infinity, minHeight: 16 * s, maxHeight: 16 * s, alignment: .leading)
                .accessibilityHidden(previousLyric == nil)
            Text(lyricText).font(.system(size: 14.5 * s, weight: .semibold)).foregroundStyle(Noir.text).noirLines()
                .frame(maxWidth: .infinity, minHeight: 20 * s, maxHeight: 20 * s, alignment: .leading)
            Text(nextLyric ?? " ").font(Noir.caption(s)).foregroundStyle(Noir.tertiary).noirLines()
                .frame(maxWidth: .infinity, minHeight: 16 * s, maxHeight: 16 * s, alignment: .leading)
                .accessibilityHidden(nextLyric == nil)
        }
        .id(lyricIndex)
        .transition(.opacity)
        .animation(reducedMotion ? nil : .easeOut(duration: 0.25), value: lyricIndex)
        .frame(height: 58 * s, alignment: .center)
    }

    private func progressContent(_ now: NowPlaying) -> some View {
        VStack(spacing: 0) {
            GeometryReader { geometry in
                // The line spans the full text column (flush with the lyrics); the knob is centred on it.
                let length = max(1, geometry.size.width)
                ZStack(alignment: .topLeading) {
                    MusicSettlingRail(progress: progress, energy: energy, reducedMotion: reducedMotion, scale: s)
                        .frame(width: length, height: 18 * s)
                    NoirKnob(diameter: 14 * s, lit: now.playing) { EmptyView() }
                        .offset(x: length * progress - 7 * s, y: (6 - 5 * energy) * s)
                }
                .frame(width: geometry.size.width, height: 18 * s, alignment: .topLeading)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard now.duration > 0 else { return }
                        if scrubPosition == nil { media.beginSeeking() }
                        scrubPosition = seekPosition(x: value.location.x, length: length, duration: now.duration)
                    }
                    .onEnded { value in
                        guard now.duration > 0 else { return }
                        media.seek(to: seekPosition(x: value.location.x, length: length, duration: now.duration))
                        scrubPosition = nil
                        browsingIndex = nil
                    })
            }
            .frame(height: 18 * s)
            Color.clear.frame(height: 4 * s)
            HStack(spacing: 8 * s) {
                Text(MusicPage.time(position)).noirLines()
                Spacer(minLength: 0)
                Text(MusicPage.time(now.duration)).noirLines()
            }
            .font(Noir.micro(s)).monospacedDigit().foregroundStyle(Noir.tertiary)
            .frame(height: 14 * s)
        }
        .frame(height: 36 * s)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("播放进度")
        .accessibilityValue("\(MusicPage.time(position))，共 \(MusicPage.time(now.duration))")
        .accessibilityAdjustableAction { direction in
            media.seek(to: position + (direction == .increment ? 5 : -5))
        }
    }

    private func seekPosition(x: CGFloat, length: CGFloat, duration: Double) -> Double {
        Double(min(1, max(0, x / length))) * duration
    }

    private func controls(_ now: NowPlaying) -> some View {
        HStack(spacing: 14 * s) {
            NoirIconButton(symbol: "backward.fill", size: 32 * s, glyph: 13 * s, help: "上一首", action: media.previous)
                .accessibilityLabel("上一首")
            Button { media.togglePlay() } label: {
                NoirKnob(diameter: 36 * s, lit: now.playing) {
                    Image(systemName: now.playing ? "pause.fill" : "play.fill")
                        .font(Noir.headline(s)).foregroundStyle(Noir.text)
                }.contentShape(Circle())
            }
            .buttonStyle(NoirPressStyle())
            .help(now.playing ? "暂停" : "播放")
            .accessibilityLabel(now.playing ? "暂停" : "播放")
            NoirIconButton(symbol: "forward.fill", size: 32 * s, glyph: 13 * s, help: "下一首", action: media.next)
                .accessibilityLabel("下一首")
            Spacer(minLength: 0)
        }
        // Pull the first button's glyph flush with the text column's left edge.
        .padding(.leading, -7 * s)
        .frame(height: 36 * s)
    }

    private func lyricBack(_ now: NowPlaying) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8 * s) {
                Text("歌词").font(Noir.caption(s)).foregroundStyle(Noir.rimSoft)
                Text(now.title).font(Noir.caption(s)).foregroundStyle(Noir.secondary).noirLines().help(now.title)
                Spacer(minLength: 0)
                Button("封面", action: toggleSide)
                    .font(Noir.caption(s)).foregroundStyle(Noir.secondary)
                    .buttonStyle(NoirPressStyle()).help("翻回封面")
            }.frame(height: 22 * s)
            Rectangle().fill(Noir.hairline).frame(height: 1 * s)
            Color.clear.frame(height: 7 * s)
            ZStack(alignment: .topLeading) {
                if lyricLines.isEmpty {
                    VStack(alignment: .leading, spacing: 8 * s) {
                        Text(lyricText).font(Noir.body(s)).foregroundStyle(Noir.secondary).noirLines(2)
                        Text("有同步歌词后，随播放定位")
                            .font(Noir.caption(s)).foregroundStyle(Noir.tertiary).noirLines()
                    }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                } else {
                    VStack(alignment: .leading, spacing: 3 * s) {
                        ForEach(-2...2, id: \.self) { slot in
                            lyricRow(index: (browsingIndex ?? lyricIndex) + slot)
                        }
                    }
                    .animation(reducedMotion ? nil : .easeInOut(duration: 0.24), value: lyricIndex)
                }
                MusicWheelCapture(scrolled: browseLyrics, clicked: toggleSide, clickTolerance: 4 * s)
            }
            .frame(width: contentWidth, height: 157 * s, alignment: .topLeading)
            Color.clear.frame(height: 1 * s)
            HStack(spacing: 8 * s) {
                Text(lyricLines.isEmpty ? "暂无歌词" : "\(min(lyricLines.count, (browsingIndex ?? lyricIndex) + 1)) / \(lyricLines.count)")
                    .monospacedDigit()
                Spacer(minLength: 0)
                if browsingIndex != nil {
                    Button("跟随播放") { browsingIndex = nil; lyricWheel = 0 }
                        .buttonStyle(NoirPressStyle()).foregroundStyle(Noir.rimSoft)
                } else {
                    Text("滚轮浏览 · 轻点翻回")
                }
            }
            .font(Noir.micro(s)).foregroundStyle(Noir.tertiary)
            .frame(height: 14 * s)
        }
        .frame(width: contentWidth, height: 202 * s, alignment: .topLeading)
        .background(Color.clear)
    }

    private func lyricRow(index: Int) -> some View {
        let valid = lyricLines.indices.contains(index)
        let active = valid && index == lyricIndex
        return HStack(spacing: 8 * s) {
            Capsule().fill(active ? Noir.rim : Noir.canvas)
                .frame(width: 2 * s, height: 20 * s)
            Text(valid ? lyricLines[index].text : " ")
                .font(Noir.body(s)).fontWeight(active ? .semibold : .regular)
                .foregroundStyle(active ? Noir.rimSoft : (abs(index - lyricIndex) == 1 ? Noir.secondary : Noir.tertiary))
                .lineLimit(2).lineSpacing(2 * s).truncationMode(.tail)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .help(valid ? lyricLines[index].text : "")
        }
        .frame(height: 29 * s)
        .accessibilityHidden(!valid)
        .accessibilityLabel(valid ? lyricLines[index].text : "")
        .accessibilityValue(active ? "当前句" : "")
    }

    private func browseLyrics(_ delta: CGFloat, _ precise: Bool) {
        guard !lyricLines.isEmpty else { return }
        lyricWheel += delta * (precise ? 1 : 12)
        let steps = Int(lyricWheel / 20)
        guard steps != 0 else { return }
        lyricWheel -= CGFloat(steps) * 20
        browsingIndex = max(0, min(lyricLines.count - 1, (browsingIndex ?? lyricIndex) - steps))
    }

    private var emptyContent: some View {
        HStack(alignment: .center, spacing: 22 * s) {
            artwork
            VStack(alignment: .leading, spacing: 10 * s) {
                Text("让音乐陪你一会儿").font(Noir.headline(s)).foregroundStyle(Noir.text).noirLines()
                Text("还没有正在播放的音乐。\n在 Spotify 或 Apple 音乐开始播放，\n封面、歌词与控制会在这里出现。")
                    .font(Noir.callout(s)).foregroundStyle(Noir.secondary).lineLimit(3).truncationMode(.tail)
            }.frame(width: detailWidth, height: 132 * s, alignment: .leading)
        }.frame(height: 202 * s, alignment: .center)
    }

    private func toggleSide() {
        guard scrubPosition == nil else { return }
        withAnimation(reducedMotion ? nil : .easeInOut(duration: 0.55)) {
            back.toggle()
            turn += 180
        }
        if !back { browsingIndex = nil; lyricWheel = 0 }
    }
    private func reconcileEnergy() {
        withAnimation(reducedMotion ? nil : .easeInOut(duration: 0.6)) {
            energy = media.isPlaying && !reducedMotion ? 1 : 0
        }
    }
    private func adjustVolume(_ delta: CGFloat, _ precise: Bool) {
        guard media.now != nil, delta.isFinite, delta != 0 else { return }
        media.adjustVolume(by: Double(delta) * (precise ? 0.35 : 3))
        volumeHide?.cancel()
        withAnimation(reducedMotion ? nil : .easeOut(duration: 0.12)) { showVolume = true }
        volumeHide = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.2))
            guard !Task.isCancelled else { return }
            withAnimation(reducedMotion ? nil : .easeOut(duration: 0.2)) { showVolume = false }
        }
    }
}

/// Animate the existing rail's parameters rather than switching its TimelineView off on pause.
private struct MusicSettlingRail: View, Animatable {
    var progress: CGFloat
    var energy: CGFloat
    let reducedMotion: Bool
    let scale: CGFloat
    var animatableData: CGFloat { get { energy } set { energy = newValue } }
    var body: some View {
        let e = reducedMotion ? 0 : max(0, min(1, energy))
        NoirRhythmRail(progress: progress, playing: e > 0.001, reducedMotion: reducedMotion, scale: scale,
                       midline: 0.72, depth: 5 * e, spread: 22, amplitude: 3.4 * e)
    }
}

/// Local hit target only: no global event monitor and no access to unrelated user input.
private struct MusicWheelCapture: NSViewRepresentable {
    let scrolled: (CGFloat, Bool) -> Void
    let clicked: () -> Void
    let clickTolerance: CGFloat
    func makeNSView(context: Context) -> MusicWheelView {
        let view = MusicWheelView()
        view.scrolled = scrolled; view.clicked = clicked
        view.clickTolerance = clickTolerance
        return view
    }
    func updateNSView(_ nsView: MusicWheelView, context: Context) {
        nsView.scrolled = scrolled; nsView.clicked = clicked
        nsView.clickTolerance = clickTolerance
    }
}
private final class MusicWheelView: NSView {
    var scrolled: ((CGFloat, Bool) -> Void)?
    var clicked: (() -> Void)?
    var clickTolerance: CGFloat = 0
    private var down: NSPoint?
    override var acceptsFirstResponder: Bool { false }
    override func scrollWheel(with event: NSEvent) {
        if event.scrollingDeltaY != 0 { scrolled?(event.scrollingDeltaY, event.hasPreciseScrollingDeltas) }
    }
    override func mouseDown(with event: NSEvent) { down = event.locationInWindow }
    override func mouseUp(with event: NSEvent) {
        defer { down = nil }
        guard let down, abs(down.x - event.locationInWindow.x) < clickTolerance,
              abs(down.y - event.locationInWindow.y) < clickTolerance,
              bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        clicked?()
    }
}


/// Large vinyl record: grooves + big circular cover label. Only spins while playing;
/// pausing freezes the current angle so resume continues smoothly.
private struct NoirVinylDisc: View {
    let artwork: NSImage?
    let playing: Bool
    let reducedMotion: Bool
    let diameter: CGFloat
    let scale: CGFloat
    @State private var baseAngle: Double = 0
    @State private var spinStart: Date?
    private static let degreesPerSecond: Double = 360.0 / 6.0
    private var s: CGFloat { scale }
    private var spinning: Bool { playing && !reducedMotion }

    private func angle(at date: Date) -> Double {
        guard let spinStart else { return baseAngle }
        return baseAngle + date.timeIntervalSince(spinStart) * Self.degreesPerSecond
    }
    private func reconcile() {
        if spinning, spinStart == nil { spinStart = Date() }
        if !spinning, spinStart != nil {
            baseAngle = angle(at: Date()).truncatingRemainder(dividingBy: 360)
            spinStart = nil
        }
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Group {
                if spinning {
                    TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { ctx in record(angle: angle(at: ctx.date)) }
                } else {
                    record(angle: baseAngle)
                }
            }
            .frame(width: diameter, height: diameter)
            tonearm
        }
        .frame(width: diameter, height: diameter)
        .onAppear(perform: reconcile)
        .onChange(of: spinning) { _, _ in reconcile() }
    }

    private func record(angle: Double) -> some View {
        let label = diameter * 0.56
        return ZStack {
            Circle().fill(Color(white: 0.035))
            // Fine grooves between the rim and the label.
            Canvas { gc, size in
                let c = CGPoint(x: size.width / 2, y: size.height / 2)
                let outer = size.width / 2 - 4 * s
                let inner = label / 2 + 3 * s
                var r = inner
                var i = 0
                while r < outer {
                    let path = Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
                    gc.stroke(path, with: .color(.white.opacity(i % 4 == 0 ? 0.075 : 0.035)), lineWidth: 0.5)
                    r += 1.6 * s; i += 1
                }
            }
            Circle().stroke(Color.white.opacity(0.10), lineWidth: 0.8 * s).padding(1 * s)
            // Cover label — rotates with the record.
            ZStack {
                Circle().fill(Noir.fill)
                if let artwork {
                    Image(nsImage: artwork).resizable().scaledToFill().scaleEffect(1.28)
                } else {
                    Image(systemName: "music.note").font(.system(size: 26 * s, weight: .light))
                        .foregroundStyle(Noir.tertiary)
                }
            }
            .frame(width: label, height: label)
            .clipShape(Circle())
            .overlay(Circle().stroke(Color.black.opacity(0.55), lineWidth: 2 * s))
            .rotationEffect(.degrees(angle))
            // Spindle.
            Circle().fill(Color.black).frame(width: 8 * s, height: 8 * s)
                .overlay(Circle().stroke(Color.white.opacity(0.28), lineWidth: 0.7 * s))
            // Stationary light sheen.
            Circle().fill(AngularGradient(stops: [
                .init(color: .clear, location: 0), .init(color: .white.opacity(0.09), location: 0.10),
                .init(color: .clear, location: 0.22), .init(color: .clear, location: 0.56),
                .init(color: .white.opacity(0.06), location: 0.64), .init(color: .clear, location: 0.76),
                .init(color: .clear, location: 1)
            ], center: .center))
            .mask(Circle().strokeBorder(lineWidth: (diameter - label) / 2 - 2 * s))
            .allowsHitTesting(false)
        }
        .shadow(color: .black.opacity(0.45), radius: 8 * s, y: 4 * s)
    }

    private var tonearm: some View {
        let len = diameter * 0.36
        return ZStack(alignment: .top) {
            Capsule().fill(LinearGradient(colors: [Color(white: 0.82), Color(white: 0.55)], startPoint: .top, endPoint: .bottom))
                .frame(width: 3 * s, height: len)
                .offset(y: 8 * s)
            RoundedRectangle(cornerRadius: 2 * s).fill(Color(white: 0.72))
                .frame(width: 8 * s, height: 15 * s)
                .offset(y: 8 * s + len - 4 * s)
            Circle().fill(Noir.knob).frame(width: 18 * s, height: 18 * s)
                .overlay(Circle().stroke(Color.white.opacity(0.22), lineWidth: 1 * s))
            Circle().fill(Color(white: 0.6)).frame(width: 5 * s, height: 5 * s).offset(y: 6.5 * s)
        }
        .frame(width: 20 * s, height: len + 26 * s, alignment: .top)
        .rotationEffect(.degrees(playing ? 20 : -2), anchor: UnitPoint(x: 0.5, y: 9 / (len / s + 26)))
        .animation(reducedMotion ? nil : .easeInOut(duration: 0.5), value: playing)
        .offset(x: 8 * s, y: -8 * s)
        .allowsHitTesting(false)
    }
}
