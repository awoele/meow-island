import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Root (UI layer only; all behaviour comes from MeowEnv stores + IslandActions)

struct NoirIslandView: View {
    @ObservedObject var model: IslandModel
    let env: MeowEnv
    @ObservedObject var pet: PetController
    @ObservedObject var settings: SettingsStore
    @ObservedObject var activity: ActivityCenter
    @ObservedObject var voice: VoiceController
    @ObservedObject var brain: CatBrain
    @ObservedObject var manus: ManusStore
    @ObservedObject var media: MediaMonitor
    let actions: IslandActions
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @State private var dropRequest = UUID()

    init(model: IslandModel, env: MeowEnv, actions: IslandActions) {
        self.model = model; self.env = env
        pet = env.pet; settings = env.settings; activity = env.activity
        voice = env.voice; brain = env.brain; manus = env.manus; media = env.media
        self.actions = actions
    }

    private var reducedMotion: Bool { systemReduceMotion || settings.motion == .still }
    private var expanded: Bool { model.isExpanded }
    @State private var bodyLingers = false
    private var s: CGFloat { model.scale }
    private var size: CGSize { model.currentSize }
    private var ear: CGFloat { (expanded ? 14 : 8) * s }
    private var top: CGFloat { model.topInset }
    private var wingW: CGFloat { (model.collapsedSize.width - model.notchGap) / 2 }
    private var rowMidY: CGFloat { top / 2 }
    private var leftWingX: CGFloat { ear + size.width / 2 - model.notchGap / 2 - wingW / 2 }
    private var rightWingX: CGFloat { ear + size.width / 2 + model.notchGap / 2 + wingW / 2 }
    /// Left edge of the right wing's main glyph, measured from the wing's left edge: a little inside the
    /// cat's mirror position so the widest extra ("12m") still fits before the rounded corner.
    private var wingGlyphLead: CGFloat {
        let box = WingView.glyphBox(height: top)
        return max(4 * s, wingW / 2 - box / 2 - 13 * s)
    }
    private var idleCollapsed: Bool { !expanded && model.toast == nil && !model.dropTargeting && model.lyric == nil }

    // Fixed expanded grid (pt × scale). Height budget: 14 + 218 + 10 + 44 + 10 = 296. Pages get 218-12 so every page keeps a bottom margin.
    static let pagePad: CGFloat = 20
    static let pageTop: CGFloat = 14
    static let pageHeight: CGFloat = 218
    static let pageBottomInset: CGFloat = 12
    static let navHeight: CGFloat = 44
    private var pageSize: CGSize { CGSize(width: size.width - 2 * Self.pagePad * s, height: Self.pageHeight * s) }
    private var pageOrigin: CGPoint { CGPoint(x: ear + Self.pagePad * s, y: top + Self.pageTop * s) }
    private var showsCat: Bool { (!expanded || model.page == .cat) && !model.catOut }
    private var showsCatSpot: Bool { (!expanded || model.page == .cat) && model.catOut }

    private var playing: Bool {
        guard !reducedMotion else { return false }
        switch settings.motion {
        case .always: return true
        case .expandedOnly: return expanded
        case .still: return false
        }
    }

    /// Collapsed: each form framed so Gongzhu's head is the same size and on the same line.
    private var compactCatRect: CGRect? {
        guard !expanded, model.layeredCat, let first = model.animation?.frames.first else { return nil }
        return CompactCatFit.rect(pose: model.rigPose, imageSize: CGSize(width: first.width, height: first.height),
                                  strip: top, eyeCenterX: leftWingX - 4)
    }
    private var catSize: CGSize {
        if let r = compactCatRect { return r.size }
        return expanded ? CGSize(width: 118 * s, height: 124 * s) : CGSize(width: min(wingW, (top + 5) * 1.25), height: max(24, top + 5))
    }
    private var catCenter: CGPoint {
        if let r = compactCatRect { return CGPoint(x: r.midX, y: r.midY) }
        return expanded
            ? CGPoint(x: pageOrigin.x + NoirHomePage.catColumn * s / 2, y: pageOrigin.y + (NoirHomePage.heroHeight - 20) * s / 2 + 4 * s)
            : CGPoint(x: leftWingX + 1, y: rowMidY + 0.5)
    }

    private var palette: NoirPalette {
        let p = NoirPalette.resolve(mode: settings.themeRaw, page: model.page)
        NoirPalette.current = p
        return p
    }
    var body: some View {
        let shape = NotchShellShape(ear: ear, bottomRadius: expanded ? 30 * s : (size.height > top + 1 ? 20 * s : min(12 * s, top / 2)))
        ZStack(alignment: .topLeading) {
            shape.fill(Color.black)
            // The body (glow + page) stays in the tree until the shell has shrunk, fading out with it —
            // removing it instantly left a bare black slab for a few frames (the "flash" when collapsing).
            if expanded || bodyLingers {
                Group {
                    if voice.isListening {
                        NoirAmbientLight(tint: Noir.ok, intensity: ambientIntensity, reducedMotion: reducedMotion)
                    } else {
                        NoirGradientGlow(palette: palette, intensity: ambientIntensity, reducedMotion: reducedMotion)
                    }
                }
                .animation(reducedMotion ? nil : .easeInOut(duration: 0.45), value: palette.id)
                .opacity(expanded ? 1 : 0)
                .animation(reducedMotion ? IslandMotionTokens.reducedFade : .easeOut(duration: 0.22), value: expanded)
                .transition(.opacity)
            }
            if showsCat {
                ZStack {
                    if !model.layeredCat { PetSprite(model: model, state: pet.state, playing: playing) }
                    PetRigView(interaction: model.interaction, pose: model.rigPose, animation: model.animation, signal: sceneSignal,
                               compact: !expanded, playing: playing, reducedMotion: reducedMotion,
                               rendersCat: model.layeredCat,
                               onPullOut: { point in DesktopPetController.shared.beginCarry(at: point) },
                               onPress: { expanded ? actions.petCat() : actions.expand() },
                               onRelease: { actions.holdOpen(false) },
                               onDropTargeting: actions.setDropTargeting,
                               onDropFiles: actions.dropFiles,
                               onDropText: actions.dropText)
                }
                .frame(width: catSize.width, height: catSize.height)
                .position(catCenter)
                .help(expanded ? "按住头部轻轻抚摸，也可以碰耳朵、点爪爪" : "展开小岛")
                .transition(.opacity.combined(with: .scale(scale: 0.86)))
            }
            if showsCatSpot { catSpot.frame(width: catSize.width, height: catSize.height).position(catCenter).transition(.opacity) }
            if !expanded { rightWing.transition(.opacity); underNotch }
            if expanded || bodyLingers {
                expandedContent
                    .opacity(expanded ? 1 : 0)
                    .animation(reducedMotion ? IslandMotionTokens.reducedFade : .easeOut(duration: 0.16), value: expanded)
                    .allowsHitTesting(expanded)
                    .transition(.asymmetric(
                        insertion: reducedMotion ? .opacity : .opacity.combined(with: .offset(y: -8)).animation(Noir.spring.delay(0.08)),
                        removal: .identity))
            }
        }
        .frame(width: size.width + 2 * ear, height: size.height)
        .clipShape(shape)
        .contentShape(shape)
        .onTapGesture { model.toast != nil ? actions.tapToast() : actions.expand() }
        .onDrop(of: [.fileURL, .plainText], isTargeted: Binding(get: { model.dropTargeting }, set: { actions.setDropTargeting($0) })) { handleDrop($0) }
        .shadow(color: .black.opacity(idleCollapsed ? 0 : 0.5), radius: idleCollapsed ? 0 : (expanded ? 24 : 10), y: idleCollapsed ? 0 : (expanded ? 10 : 3))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(reducedMotion ? IslandMotionTokens.reducedFade : IslandMotionTokens.expand, value: expanded)
        .animation(reducedMotion ? IslandMotionTokens.reducedFade : Noir.spring, value: model.page)
        .animation(reducedMotion ? nil : .easeInOut(duration: 0.28), value: model.toast?.id)
        .animation(reducedMotion ? nil : .easeInOut(duration: 0.28), value: model.dropTargeting)
        .animation(reducedMotion ? nil : .easeInOut(duration: 0.28), value: model.lyric == nil)
        .environment(\.colorScheme, .dark)
        .environment(\.islandReducedMotion, reducedMotion)
        .onChange(of: expanded) { _, isOpen in
            if isOpen { bodyLingers = true; return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.32) {
                if !model.isExpanded { bodyLingers = false }
            }
        }
        .onAppear { bodyLingers = expanded }
    }

    private var ambientIntensity: Double {
        if voice.isListening || brain.chatBusy || !manus.running.isEmpty { return 1.25 }
        return 0.8
    }

    private var sceneSignal: PetSceneSignal {
        if UIReview.isEnabled, CommandLine.arguments.contains("--pet-idle") { return .normal }
        if voice.isListening { return .listening }
        if voice.isSpeaking { return .speaking }
        if !manus.pending.isEmpty { return .waiting }
        if brain.chatBusy { return .thinking }
        if !manus.running.isEmpty { return .working }
        return .normal
    }

    // MARK: Expanded

    private var expandedContent: some View {
        let ctx = NoirPageContext(env: env, model: model, actions: actions, size: CGSize(width: pageSize.width, height: pageSize.height - Self.pageBottomInset * s), scale: s, reducedMotion: reducedMotion)
        return ZStack(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                NoirPageSurface(page: model.page, ctx: ctx)
                    .id(model.page)
                    .transition(pageTransition)
            }
            .frame(width: pageSize.width, height: pageSize.height, alignment: .topLeading)
            .clipped()
            .opacity(model.dropTargeting ? 0.12 : 1)
            .allowsHitTesting(!model.dropTargeting)
            .offset(x: pageOrigin.x, y: pageOrigin.y)

            if model.dropTargeting { dropOverlay.offset(x: pageOrigin.x, y: pageOrigin.y) }

            NoirNavBar(model: model, manus: manus, media: media, actions: actions, scale: s, reducedMotion: reducedMotion)
                .frame(width: pageSize.width, height: Self.navHeight * s)
                .offset(x: pageOrigin.x, y: top + (Self.pageTop + Self.pageHeight + 10) * s)
        }
    }

    private var pageTransition: AnyTransition {
        if reducedMotion { return .opacity }
        let d = CGFloat(model.pageDirection)
        return .asymmetric(insertion: .opacity.combined(with: .offset(x: 26 * d)),
                           removal: .opacity.combined(with: .offset(x: -18 * d)))
    }

    private var dropOverlay: some View {
        HStack(spacing: 16 * s) {
            Color.clear.frame(width: model.page == .cat ? NoirHomePage.catColumn * s : 0)
            VStack(alignment: .leading, spacing: 8 * s) {
                Image(systemName: "tray.and.arrow.down").font(.system(size: 26 * s, weight: .light))
                Text("松手，公主接着").font(Noir.display(s)).noirLines()
                Text("文件只放进本机暂存 · 不自动上传").font(Noir.caption(s)).foregroundStyle(Noir.tertiary).noirLines()
            }
            .foregroundStyle(Noir.text)
            Spacer(minLength: 0)
        }
        .frame(width: pageSize.width, height: pageSize.height)
        .allowsHitTesting(false)
    }

    // MARK: Collapsed wings

    /// Her empty spot while she plays on the desktop: a paw print; tap to call her back.
    private var catSpot: some View {
        Button { DesktopPetController.shared.callHome() } label: {
            VStack(spacing: 6 * s) {
                Image(systemName: "pawprint.fill")
                    .font(.system(size: expanded ? 30 * s : max(11, top * 0.42), weight: .semibold))
                    .foregroundStyle(Color.white.opacity(expanded ? 0.5 : 0.62))
                if expanded {
                    Text("\(settings.displayName)在桌面玩")
                        .font(.system(size: 12 * s, weight: .medium)).foregroundStyle(Noir.secondary)
                    Text("点我叫她回来")
                        .font(.system(size: 11 * s)).foregroundStyle(Noir.tertiary)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("叫\(settings.displayName)回小岛")
    }

    private var rightWing: some View {
        ZStack {
            if model.dropTargeting {
                WingView(item: WingItem(kind: .app, symbol: "tray.and.arrow.down.fill", tint: Noir.text, pulse: true), scale: s, height: top)
                    .frame(width: wingW, height: top, alignment: .leading)
                    .offset(x: wingGlyphLead)
                    .position(x: rightWingX, y: rowMidY + 0.5)
            } else if let item = activity.wing {
                WingView(item: item, scale: s, height: top)
                    .id(item.id)
                    .transition(.asymmetric(insertion: .scale(scale: 0.6, anchor: .leading).combined(with: .opacity), removal: .opacity))
                    // The main glyph always sits in the same slot; a spinner / number only appears to its right,
                    // so switching never shifts the icon sideways.
                    .frame(width: wingW, height: top, alignment: .leading)
                    .offset(x: wingGlyphLead)
                    .position(x: rightWingX, y: rowMidY + 0.5)  // same midline as the cat
            }
            if settings.paused {
                Image(systemName: "pause.circle.fill")
                    .font(.system(size: 8 * s, weight: .bold)).foregroundStyle(Noir.secondary)
                    .background(Circle().fill(Color.black))
                    .position(x: rightWingX + wingW / 2 - 7 * s, y: top - 7 * s)
            }
        }
        .animation(reducedMotion ? nil : Noir.spring, value: activity.wing?.id)
        .allowsHitTesting(false)
    }


    // MARK: Collapsed live strip under the notch (drop · banner · lyric)

    @ViewBuilder private var underNotch: some View {
        let w = size.width - 20 * s
        let bodyH = size.height - top
        if model.dropTargeting {
            HStack(spacing: 12 * s) {
                Image(systemName: "tray.and.arrow.down").font(.system(size: 22 * s, weight: .light)).foregroundStyle(Noir.rimSoft)
                VStack(alignment: .leading, spacing: 3 * s) {
                    Text("松手，交给\(settings.displayName)").font(Noir.headline(s)).foregroundStyle(Noir.text).noirLines()
                    Text("文件进本机暂存 · 文字交给 AI 处理").font(Noir.caption(s)).foregroundStyle(Noir.tertiary).noirLines()
                }
                Spacer(minLength: 0)
            }
            .frame(width: w, height: bodyH)
            .position(x: ear + size.width / 2, y: top + bodyH / 2 - 3 * s)
            .transition(.opacity)
            .allowsHitTesting(false)
        } else if let toast = model.toast {
            NoirToastBanner(toast: toast, scale: s)
                .id(toast.kind ?? toast.id.uuidString)
                .frame(width: w, height: bodyH - 4 * s)
                .position(x: ear + size.width / 2, y: top + bodyH / 2 - 2 * s)
                .transition(.opacity.combined(with: .offset(y: -6)))
                .allowsHitTesting(false)
        } else if let lyric = model.lyric {
            HStack(spacing: 7 * s) {
                Image(systemName: "music.note").font(.system(size: 10 * s, weight: .semibold)).foregroundStyle(Noir.rimSoft)
                Text(lyric).font(Noir.callout(s)).foregroundStyle(Noir.text.opacity(0.92)).noirLines()
                    .id(lyric).transition(.opacity.combined(with: .offset(y: 5)))
            }
            .frame(width: w)
            .position(x: ear + size.width / 2, y: top + bodyH / 2 - 2 * s)
            .animation(reducedMotion ? nil : .easeInOut(duration: 0.3), value: lyric)
            .help(lyric)
            .allowsHitTesting(false)
        }
    }

    // MARK: Drop (same contract as before: native drag pasteboard is authoritative)

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        let nativeFiles = (NSPasteboard(name: .drag).readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        if !nativeFiles.isEmpty { dropRequest = UUID(); actions.dropFiles(Array(nativeFiles.prefix(128))); return true }
        let files = Array(providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }.prefix(128))
        let token = UUID(); dropRequest = token
        if !files.isEmpty {
            actions.setDropTargeting(true)
            let group = DispatchGroup(); let collector = URLCollector()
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
                    dropRequest = UUID(); actions.dropFiles(collector.urls)
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
                MainActor.assumeIsolated {
                    guard dropRequest == token else { return }
                    dropRequest = UUID(); actions.dropFiles([])
                }
            }
            return true
        }
        if let provider = providers.first(where: { $0.canLoadObject(ofClass: NSString.self) }) {
            _ = provider.loadObject(ofClass: NSString.self) { value, _ in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard dropRequest == token else { return }
                        dropRequest = UUID(); actions.setDropTargeting(false)
                        if let text = value as? String, !text.isEmpty {
                            if let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)), url.isFileURL { actions.dropFiles([url]) }
                            else { actions.dropText(text) }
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


/// Notification / HUD banner shown under the notch while collapsed.
struct NoirToastBanner: View {
    let toast: IslandToast
    let scale: CGFloat
    var body: some View {
        let s = scale
        if let progress = toast.progress {
            HStack(spacing: 12 * s) {
                Image(systemName: toast.symbol).font(.system(size: 17 * s, weight: .medium)).foregroundStyle(Noir.text)
                    .frame(width: 24 * s).contentTransition(.symbolEffect(.replace))
                GeometryReader { g in
                    let p = CGFloat(min(1, max(0, progress)))
                    ZStack(alignment: .leading) {
                        ElasticRail(position: p, depth: 4 * s, spread: 16 * s, direction: -1, lineOpacity: 0.3)
                            .frame(width: g.size.width, height: 12 * s)
                        NoirKnob(diameter: 12 * s, lit: true) { EmptyView() }
                            .offset(x: g.size.width * p - 6 * s, y: -2 * s)
                    }
                    .frame(height: g.size.height)
                    .animation(Noir.snappy, value: progress)
                }
                .frame(height: 16 * s)
                if let detail = toast.detail {
                    Text(detail).font(Noir.caption(s)).monospacedDigit().foregroundStyle(Noir.secondary)
                        .frame(minWidth: 30 * s, alignment: .trailing).noirLines()
                }
            }
            .padding(.horizontal, 4 * s)
        } else {
            HStack(alignment: .center, spacing: 9 * s) {
                Group {
                    if let icon = toast.icon {
                        Image(nsImage: icon).resizable().interpolation(.high).scaledToFit()
                    } else {
                        Image(systemName: toast.symbol).font(.system(size: 16 * s, weight: .medium)).foregroundStyle(Noir.text)
                            .frame(width: 30 * s, height: 30 * s).background(Circle().fill(Noir.fillHover))
                    }
                }
                .frame(width: 30 * s, height: 30 * s)
                VStack(alignment: .leading, spacing: 1.5 * s) {
                    Text(toast.text).font(.system(size: 12 * s, weight: .semibold)).foregroundStyle(Noir.text).noirLines()
                    if let body = toast.body {
                        Text(body).font(.system(size: 11 * s)).foregroundStyle(Noir.secondary).noirLines(2)
                    }
                }
                Spacer(minLength: 0)
                if toast.url != nil || toast.kind == "manus-wait" || toast.kind?.hasPrefix("delivery-") == true {
                    Image(systemName: "chevron.right").font(.system(size: 11 * s, weight: .semibold)).foregroundStyle(Noir.tertiary)
                }
            }
            .padding(.horizontal, 0)
        }
    }
}

/// Volume / brightness level in the collapsed wing: a tiny elastic rail.
struct NoirWingLevel: View {
    let symbol: String
    let progress: Double
    let scale: CGFloat
    var body: some View {
        HStack(spacing: 5 * scale) {
            Image(systemName: symbol).font(.system(size: 11 * scale, weight: .semibold)).foregroundStyle(Noir.text)
            ElasticRail(position: CGFloat(min(1, max(0, progress))), depth: 3 * scale, spread: 9 * scale, direction: -1, lineOpacity: 0.55)
                .frame(width: 34 * scale, height: 10 * scale)
                .animation(Noir.snappy, value: progress)
        }
    }
}

// MARK: - Page router

private struct NoirPageSurface: View {
    let page: IslandPage
    let ctx: NoirPageContext
    var body: some View {
        content.frame(width: ctx.size.width, height: ctx.size.height, alignment: .topLeading)
    }
    @ViewBuilder private var content: some View {
        if UIReview.isEnabled && UIReview.variant == "wing-gallery" { NoirWingGallery(ctx: ctx) } else { pageContent }
    }
    @ViewBuilder private var pageContent: some View {
        switch page {
        case .cat: NoirHomePage(ctx: ctx)
        case .music: NoirMusicPage(ctx: ctx)
        case .tools: NoirToolsPage(ctx: ctx)
        case .manus: NoirManusPage(ctx: ctx)
        case .focus: NoirFocusPage(ctx: ctx)
        case .today: NoirTodayPage(ctx: ctx)
        }
    }
}

// MARK: - Navigation bar with elastic rail

struct NoirNavBar: View {
    @ObservedObject var model: IslandModel
    @ObservedObject var manus: ManusStore
    @ObservedObject var media: MediaMonitor
    let actions: IslandActions
    let scale: CGFloat
    let reducedMotion: Bool
    @State private var hovered: IslandPage?
    @State private var gearHover = false

    private var s: CGFloat { scale }
    static let pages: [IslandPage] = [.cat, .music, .tools, .manus, .focus, .today]

    /// Outline when idle, filled when selected (same glyph where SF Symbols has no fill).
    private func symbol(_ page: IslandPage, selected: Bool) -> String {
        switch page {
        case .cat: return selected ? "pawprint.fill" : "pawprint"
        case .music: return "music.note"
        case .tools: return selected ? "square.grid.2x2.fill" : "square.grid.2x2"
        case .manus: return "sparkles"
        case .focus: return selected ? "clock.fill" : "clock"
        case .today: return selected ? "chart.bar.fill" : "chart.bar"
        }
    }
    private func badge(_ page: IslandPage) -> Color? {
        switch page {
        case .manus: return manus.pending.isEmpty ? (manus.running.isEmpty ? nil : Noir.text.opacity(0.55)) : Noir.warn.opacity(0.85)
        case .music: return media.isPlaying ? Noir.text.opacity(0.55) : nil
        default: return nil
        }
    }

    var body: some View {
        GeometryReader { g in
            let gearW = 36 * s
            let slotsW = g.size.width - gearW - 18 * s
            let slot = slotsW / CGFloat(Self.pages.count)
            let index = CGFloat(Self.pages.firstIndex(of: model.page) ?? 0)
            let selectedX = (index + 0.5) * slot
            ZStack(alignment: .topLeading) {
                // The top line dips into a soft arc over the selected icon and springs to the next one.
                // Tall frame (line stays at its centre) so the blurred glow fades out instead of being clipped into a box.
                ElasticRail(position: selectedX / max(1, g.size.width), depth: 7 * s, spread: 30 * s, direction: -1, lineOpacity: 0.16)
                    .frame(width: g.size.width, height: 48 * s)
                    .offset(y: -24 * s)
                    .animation(reducedMotion ? nil : Noir.spring, value: model.page)
                ForEach(Array(Self.pages.enumerated()), id: \.element) { i, page in
                    let isOn = model.page == page
                    Button { actions.setPage(page) } label: {
                        Group {
                            if page == .manus, ManusLogo.template != nil {
                                // Official Manus mark; slightly smaller box so it reads the same size as the SF glyphs.
                                ManusLogoMark(color: .white).frame(width: 20 * s, height: 20 * s)
                            } else {
                                Image(systemName: symbol(page, selected: isOn))
                                    .resizable()
                                    .fontWeight(.regular)
                                    .scaledToFit()
                            }
                        }
                            .frame(width: 19 * s, height: 19 * s)
                            .foregroundStyle(isOn ? Noir.text : Noir.text.opacity(hovered == page ? 0.75 : 0.42))
                            .animation(reducedMotion ? nil : .easeOut(duration: 0.18), value: isOn)
                            .frame(width: slot, height: g.size.height)
                            .contentShape(Rectangle())
                            .overlay(alignment: .center) {
                                if let c = badge(page) {
                                    Circle().fill(c).frame(width: 4 * s, height: 4 * s)
                                        .offset(x: 12 * s, y: -10 * s)
                                }
                            }
                    }
                    .buttonStyle(NoirPressStyle())
                    .onHover { hovered = $0 ? page : (hovered == page ? nil : hovered) }
                    .help(page.title)
                    .offset(x: CGFloat(i) * slot, y: 3 * s)
                }
                Rectangle().fill(Noir.hairline).frame(width: 1, height: 22 * s)
                    .position(x: slotsW + 9 * s, y: g.size.height / 2 + 3 * s)

                Button(action: actions.openSettings) {
                    Image(systemName: "gearshape")
                        .resizable()
                        .fontWeight(.regular)
                        .scaledToFit()
                        .frame(width: 19 * s, height: 19 * s)
                        .foregroundStyle(Noir.text.opacity(gearHover ? 0.75 : 0.42))
                        .frame(width: 34 * s, height: 34 * s)
                        .contentShape(Rectangle())
                }
                .buttonStyle(NoirPressStyle())
                .onHover { gearHover = $0 }
                .help("设置")
                    .position(x: g.size.width - gearW / 2, y: g.size.height / 2 + 3 * s)
            }
        }
    }
}

// MARK: - Home (matches the approved pure-black prototype)

struct NoirHomePage: View {
    static let catColumn: CGFloat = 120
    static let heroHeight: CGFloat = 150

    let ctx: NoirPageContext
    @ObservedObject var companion: CompanionStore
    @ObservedObject var pet: PetController
    @ObservedObject var notifications: NotificationWatcher
    @ObservedObject var notificationActions: NotificationActions
    @ObservedObject var brain: CatBrain
    @ObservedObject var settings: SettingsStore
    @ObservedObject var voice: VoiceController
    @ObservedObject var attention: AttentionCenter
    @ObservedObject var manus: ManusStore
    @ObservedObject var conversation: ManusConversationStore
    @ObservedObject var activity: ActivityCenter
    @ObservedObject var drafts = IslandDrafts.shared
    @State private var conversationOpen = false
    @State private var shareOpen = false
    @State private var sharedItems: [MirroredNotification] = []
    @FocusState private var inputFocused: Bool

    init(ctx: NoirPageContext) {
        self.ctx = ctx
        let env = ctx.env
        companion = env.companion; pet = env.pet; notifications = env.notifications
        notificationActions = env.notificationActions; brain = env.brain; settings = env.settings
        voice = env.voice; attention = env.attention; manus = env.manus; conversation = env.manus.conversation; activity = env.activity
    }

    private var s: CGFloat { ctx.scale }
    private var interactionActive: Bool { conversationOpen || shareOpen || voice.isListening || voice.isPreparing }

    private var bubble: String {
        if voice.isListening { return voice.transcript.isEmpty ? "我在听，说完再点一下麦克风。" : voice.transcript }
        if voice.isPreparing { return "等你确认系统授权，不会在后台偷偷听。" }
        if let error = voice.error { return error }
        if let reaction = companion.reaction { return reaction }
        if brain.chatBusy { return conversation.lastSendAcknowledged ? "收到啦，让我想想…" : "公主在听…" }
        if let error = conversation.lastError { return error }
        if brain.proposal != nil, let last = brain.visibleChat.last { return last.text }
        if let last = conversation.messages.last(where: { $0.role == "assistant" }) { return last.text }
        if let last = brain.visibleChat.last, last.fromCat, Date().timeIntervalSince(last.date) < 600 { return last.text }
        if manus.loadingCredentials { return "正在等系统解锁 Manus 连接。" }
        if attention.isQuiet { return "我把声音放轻一点，陪你。" }
        return companion.statusLine(for: pet.state)
    }

    private var manusStatus: String? {
        if !manus.pending.isEmpty { return "\(manus.pending.count) 项待你确认" }
        if !manus.running.isEmpty { return "\(manus.running.count) 个任务进行中" }
        if brain.chatBusy { return "思考中" }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 18 * s) {
                Color.clear.frame(width: Self.catColumn * s, height: Self.heroHeight * s)
                    .overlay(alignment: .bottom) { catCaption }
                info
                Spacer(minLength: 0)
            }
            .frame(height: Self.heroHeight * s)
            .overlay(alignment: .topTrailing) { cornerTray }
            Spacer(minLength: 0)
            inputBar
        }
        .frame(width: ctx.size.width, height: ctx.size.height, alignment: .topLeading)
        .task(id: conversation.targetKey) {
            await conversation.refreshDirectory()
            await conversation.refreshMessages()
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: 12_000_000_000) } catch { return }
                if !conversation.isSending && !conversationOpen { await conversation.refreshMessages() }
            }
        }
        .onChange(of: conversation.targetKey) { _, _ in brain.dismissProposal() }
        .onReceive(NotificationCenter.default.publisher(for: .meowFocusHomeInput)) { _ in inputFocused = true }
        .onChange(of: interactionActive) { _, active in ctx.actions.holdOpen(active) }
        .onDisappear { voice.cancelListening(); ctx.actions.holdOpen(false) }
        .onAppear {
            if UIReview.isEnabled && CommandLine.arguments.contains("--open-conversation") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { conversationOpen = true }
            }
        }
        .popover(isPresented: $shareOpen, arrowEdge: .trailing) {
            NotificationShareReview(items: sharedItems, targetTitle: conversation.targetTitle) {
                shareOpen = false
                brain.summarizeNotifications(sharedItems, consent: true)
            } cancel: { shareOpen = false }
            .preferredColorScheme(.dark)
        }
    }

    /// The cat only speaks on the home page while you are actually talking to her
    /// (voice, a fresh reply, a suggestion, or a local reaction). Manus/Agent status lives on the Manus page.
    private var speech: String? {
        if voice.isListening || voice.isPreparing || voice.error != nil { return bubble }
        if let reaction = companion.reaction { return reaction }
        if brain.chatBusy || brain.proposal != nil { return bubble }
        if let last = brain.visibleChat.last, last.fromCat, Date().timeIntervalSince(last.date) < 300 { return last.text }
        if let last = conversation.messages.last, last.role == "assistant", Date().timeIntervalSince(last.date) < 300 { return last.text }
        return nil
    }

    /// What she is doing right now, under her paws: "陪你写代码 · 25 分钟".
    private var catCaption: some View {
        let minutes = Int(companion.seconds(for: pet.state) / 60)
        let time = minutes < 1 ? "刚刚" : minutes < 60 ? "\(minutes) 分钟" : "\(minutes / 60) 时 \(minutes % 60) 分"
        return HStack(spacing: 6 * s) {
            Group {
                if let icon = pet.appIcon { Image(nsImage: icon).resizable().interpolation(.high).scaledToFit() }
                else { Image(systemName: pet.state.symbol).font(.system(size: 11 * s, weight: .semibold)).foregroundStyle(Noir.tertiary) }
            }
            .frame(width: 16 * s, height: 16 * s)
            Text(time)
                .font(Noir.micro(s)).monospacedDigit()
                .foregroundStyle(Noir.tertiary).noirLines()
        }
        .fixedSize()
        .frame(height: 18 * s)
            .help("今天以\(pet.state.shortTitle)形态陪了你 \(minutes) 分钟")
    }

    // Name, then either what the cat is saying or the latest three notifications.
    private var info: some View {
        VStack(alignment: .leading, spacing: 10 * s) {
            HStack(alignment: .center, spacing: 10 * s) {
                Text(settings.displayName).font(.system(size: 22 * s, weight: .semibold)).foregroundStyle(Noir.text).noirLines().fixedSize()
                formChip
            }
            .frame(height: 26 * s, alignment: .leading)
            recentList
            if let line = speech { replyLine(line) }
        }
        .padding(.top, 6 * s)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .popover(isPresented: $conversationOpen, arrowEdge: .trailing) {
            CatConversation(brain: brain, settings: settings, voice: voice, attention: attention).preferredColorScheme(.dark)
        }
    }

    // Her latest words: one line under the messages; tap opens the full conversation.
    private func replyLine(_ line: String) -> some View {
        HStack(spacing: 8 * s) {
            Button { conversationOpen = true } label: {
                HStack(spacing: 7 * s) {
                    Image(systemName: voice.isListening ? "waveform" : "quote.bubble.fill")
                        .font(.system(size: 11 * s, weight: .semibold))
                        .foregroundStyle(voice.error != nil ? Noir.alert : Noir.rimSoft)
                    Text(line)
                        .font(.system(size: 12.5 * s))
                        .foregroundStyle(voice.error != nil ? Noir.alert : Noir.secondary)
                        .noirLines()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(line)
            if let proposal = brain.proposal {
                Button { brain.acceptProposal() } label: {
                    HStack(spacing: 5 * s) {
                        Image(systemName: proposal.symbol).font(.system(size: 10 * s, weight: .semibold))
                        Text(proposal.title).font(Noir.micro(s)).noirLines()
                    }
                    .foregroundStyle(Noir.text)
                    .padding(.horizontal, 9 * s).frame(height: 22 * s)
                    .background(Capsule().fill(Noir.fillHover))
                    .fixedSize()
                }
                .buttonStyle(NoirPressStyle()).help(proposal.explanation)
                NoirIconButton(symbol: "xmark", size: 20 * s, glyph: 9 * s, tint: Noir.tertiary, help: "先不执行") { brain.dismissProposal() }
            }
        }
        .frame(height: 22 * s)
        .padding(.top, 2 * s)
        .transition(.opacity)
    }

    static func shortAge(_ date: Date) -> String {
        let m = max(0, Int(Date().timeIntervalSince(date) / 60))
        if m < 1 { return "刚刚" }
        if m < 60 { return "\(m)分" }
        if m < 1440 { return "\(m / 60)时" }
        return "\(m / 1440)天"
    }
    private var recentItems: [MirroredNotification] { Array(notifications.recent.prefix(3)) }
    /// Unread count is drawn once per app, on its first visible notification.
    private func firstRow(of item: MirroredNotification) -> Bool {
        recentItems.first(where: { Self.appKey($0.app) == Self.appKey(item.app) })?.id == item.id
    }
    /// Dock badges and notification banners may name the same app differently (微信 / WeChat).
    static func appKey(_ name: String) -> String {
        let n = name.lowercased().trimmingCharacters(in: .whitespaces)
        let aliases = ["wechat": "微信", "messages": "信息", "mail": "邮件", "calendar": "日历",
                       "reminders": "提醒事项", "facetime": "facetime", "qq": "qq", "dingtalk": "钉钉",
                       "lark": "飞书", "feishu": "飞书", "wecom": "企业微信"]
        return aliases[n] ?? n
    }
    private func badge(for app: String) -> String? {
        let key = Self.appKey(app)
        return notifications.badges.first(where: { Self.appKey($0.key) == key })?.value
    }
    /// Apps with unread badges that are not already shown in the recent list.
    private var otherBadges: [(key: String, value: String)] {
        let shown = Set(recentItems.map { Self.appKey($0.app) })
        return notifications.badges.filter { !shown.contains(Self.appKey($0.key)) }.sorted { $0.key < $1.key }
    }

    private var formLabel: (symbol: String, text: String) {
        if voice.isListening { return ("waveform", "倾听中") }
        if attention.isQuiet { return ("moon.stars.fill", "安静陪伴") }
        let shown: PetState
        switch activity.pose {
        case let .form(state): shown = state
        default: return (pet.state.symbol, activity.pose.title)
        }
        if settings.paused { return ("pause.fill", "\(shown.shortTitle) · 暂停") }
        if settings.pinned == shown { return ("pin.fill", "\(shown.shortTitle) · 已固定") }
        if shown != pet.state, shown == .agent, !manus.running.isEmpty { return (shown.symbol, "\(shown.shortTitle) · Manus 工作中") }
        return (shown.symbol, shown.shortTitle)
    }

    // Current form, following the frontmost app. Click to pin a form or go back to automatic.
    private var formChip: some View {
        Menu {
            Button { settings.pinnedRaw = ""; settings.paused = false } label: {
                Label("跟随软件自动切换", systemImage: settings.pinned == nil && !settings.paused ? "checkmark" : "arrow.triangle.2.circlepath")
            }
            Divider()
            ForEach(PetState.allCases) { state in
                Button { settings.paused = false; settings.pinnedRaw = state.rawValue } label: {
                    Label("固定为\(state.shortTitle)", systemImage: settings.pinned == state ? "checkmark" : state.symbol)
                }
            }
        } label: {
            HStack(spacing: 5 * s) {
                Image(systemName: formLabel.symbol).font(.system(size: 10.5 * s, weight: .semibold))
                Text(formLabel.text).font(.system(size: 11.5 * s, weight: .medium)).noirLines()
            }
            .foregroundStyle(pet.state.theme)
            .padding(.horizontal, 9 * s).frame(height: 22 * s)
            .background(Capsule().fill(pet.state.theme.opacity(0.13)))
            .fixedSize(horizontal: true, vertical: false)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("当前软件：\(pet.appName)。形态会跟着前台软件切换，点一下可以固定某个形态。")
    }

    // Latest three mirrored notifications, one line each; click opens the app.
    @ViewBuilder private var recentList: some View {
        if !notifications.trusted {
            Text("打开辅助功能权限后，这里显示最近的消息。").font(Noir.caption(s)).foregroundStyle(Noir.tertiary).noirLines()
        } else if recentItems.isEmpty {
            Text(companion.statusLine(for: pet.state)).font(.system(size: 14 * s)).foregroundStyle(Noir.secondary).noirLines(2)
        } else {
            VStack(alignment: .leading, spacing: 6 * s) {
                ForEach(recentItems) { item in
                    Button { _ = notificationActions.openApp(named: item.app) } label: {
                        HStack(spacing: 9 * s) {
                            Group {
                                if let icon = item.icon { Image(nsImage: AppIconTrim.image(icon)).resizable().interpolation(.high).scaledToFit() }
                                else { Image(systemName: "app.badge").font(.system(size: 12 * s)).foregroundStyle(Noir.tertiary) }
                            }
                            .frame(width: 19 * s, height: 19 * s)
                            .frame(width: 22 * s, height: 22 * s)
                            .overlay(alignment: .topTrailing) {
                                if firstRow(of: item), let count = badge(for: item.app) {
                                    Text(count)
                                        .font(.system(size: 8.5 * s, weight: .bold, design: .rounded)).monospacedDigit()
                                        .foregroundStyle(.white).padding(.horizontal, 3 * s)
                                        .frame(minWidth: 13 * s, minHeight: 13 * s)
                                        .background(notificationActions.isMuted(item.app) ? Color.gray : Noir.alert, in: Capsule())
                                        .overlay(Capsule().stroke(Color.black, lineWidth: 1.2))
                                        .fixedSize().offset(x: 6 * s, y: -5 * s)
                                }
                            }
                            Text(item.title.isEmpty ? item.app : item.title)
                                .font(.system(size: 11.5 * s, weight: .medium)).foregroundStyle(Noir.text).noirLines()
                                .frame(maxWidth: 96 * s, alignment: .leading).fixedSize(horizontal: true, vertical: false).layoutPriority(1)
                            Text(item.body.replacingOccurrences(of: "\n", with: " "))
                                .font(.system(size: 11.5 * s)).foregroundStyle(Noir.tertiary).noirLines()
                            Spacer(minLength: 6 * s)
                            Text(Self.shortAge(item.date)).font(Noir.micro(s)).monospacedDigit().foregroundStyle(Noir.faint).fixedSize()
                        }
                        .frame(height: 22 * s)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(NoirPressStyle())
                    .help("\(item.app) · \(item.title)\n\(item.body)")
                }
            }
        }
    }

    // Unread apps + quiet menu, tucked into the empty top-right of the hero.
    private var cornerTray: some View {
        HStack(spacing: 10 * s) {
            if !notifications.trusted {
                NoirIconButton(symbol: "bell.badge", size: 28 * s, glyph: 13 * s, tint: Noir.warn, help: "通知需要辅助功能权限，点此核对") { Accessibility.requestTrust() }
            } else {
                let badges = otherBadges
                ForEach(badges.prefix(3), id: \.key) { name, count in
                    NoirUnreadIcon(name: name, count: count, scale: s * 0.86, controls: notificationActions)
                }
                if badges.count > 3 {
                    let rest = Array(badges.dropFirst(3))
                    Menu {
                        ForEach(rest, id: \.key) { name, count in
                            Button("打开 \(name)（\(count) 条未读）") { _ = notificationActions.openApp(named: name) }
                        }
                    } label: {
                        Text("+\(rest.count)").font(.system(size: 10.5 * s, weight: .semibold, design: .rounded))
                            .foregroundStyle(Noir.secondary)
                            .padding(.horizontal, 6 * s).frame(height: 20 * s)
                            .background(Capsule().fill(Noir.fill))
                    }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .help("还有 \(rest.count) 个应用有未读：\(rest.map(\.key).joined(separator: "、"))")
                }
            }
            quietMenu
        }
        .padding(.top, 2 * s)
    }

    private var quietMenu: some View {
        Menu {
            if attention.manualQuietUntil != nil { Button("结束手动免打扰") { attention.resume() } }
            Button("安静陪伴 30 分钟") { attention.quiet(for: 30) }
            Button("安静陪伴 1 小时") { attention.quiet(for: 60) }
            Divider()
            Toggle("自动场景免打扰", isOn: $settings.sceneQuiet)
            Toggle("自动朗读 AI 回复", isOn: $settings.voiceEnabled)
            if attention.deferredCount > 0 { Text("暂存了 \(attention.deferredCount) 条提醒") }
        } label: {
            Image(systemName: attention.isQuiet ? "moon.fill" : "moon")
                .font(.system(size: 14 * s, weight: .medium))
                .foregroundStyle(attention.isQuiet ? Noir.rimSoft : Noir.text.opacity(0.6))
                .frame(width: 28 * s, height: 28 * s)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .help(attention.reason ?? "安静陪伴、朗读与快捷建议")
    }

    // The prototype's single input capsule: text · mic | send.
    private var inputBar: some View {
        let canSend = !brain.chatBusy && !manus.loadingCredentials
            && !drafts.chat.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return HStack(spacing: 10 * s) {
            ZStack(alignment: .leading) {
                if voice.isListening {
                    HStack(spacing: 10 * s) {
                        VoiceWaveform(level: voice.level, active: true, color: Noir.rimSoft).frame(width: 34 * s, height: 20 * s)
                        Text(voice.transcript.isEmpty ? "正在听…" : voice.transcript).font(Noir.body(s)).foregroundStyle(Noir.text).noirLines()
                    }
                } else {
                    TextField("和\(settings.displayName)说说话…", text: $drafts.chat)
                        .textFieldStyle(.plain)
                        .font(Noir.body(s))
                        .foregroundStyle(Noir.text)
                        .focused($inputFocused)
                        .onSubmit { if canSend { send() } }
                        .help("续接\(conversation.compactTitle)，不新建任务。打招呼、开始专注这类简单的话公主在本机直接回应，不用积分。")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if voice.isSpeaking {
                NoirIconButton(symbol: "speaker.slash.fill", size: 30 * s, glyph: 14 * s, help: "停止朗读") { voice.stopSpeaking() }
            }
            NoirIconButton(symbol: voice.isListening || voice.isPreparing ? "stop.fill" : "mic",
                           size: 32 * s, glyph: 16 * s, tint: voice.isListening ? Noir.rimSoft : Noir.text, active: voice.isListening,
                           help: voice.isListening ? "停止，转为可编辑草稿（不会自动发送）" : "点按说话，只在本机识别") {
                if voice.isListening || voice.isPreparing { voice.stopListening() } else { voice.startListening() }
            }
            Rectangle().fill(Noir.hairline).frame(width: 1, height: 20 * s)
            Group {
                if brain.chatBusy || manus.loadingCredentials {
                    ProgressView().controlSize(.small).frame(width: 32 * s, height: 32 * s)
                } else {
                    NoirIconButton(symbol: "paperplane.fill", size: 32 * s, glyph: 15 * s, tint: canSend ? Noir.text : Noir.faint, help: manus.needsConversationChoice ? "第一次发送会建立一个“喵岛会话”，之后一直续接它" : "发送到\(conversation.compactTitle)，续聊不新建任务") { if canSend { send() } }
                        .disabled(!canSend)
                }
            }
        }
        .padding(.leading, 18 * s).padding(.trailing, 8 * s)
        .frame(height: 46 * s)
        .noirGlass(Capsule())
        .overlay(Capsule().stroke(inputFocused ? Noir.rim.opacity(0.55) : Color.clear, lineWidth: 1))
        .shadow(color: inputFocused ? Noir.rim.opacity(0.25) : .clear, radius: 10)
        .animation(.easeOut(duration: 0.2), value: inputFocused)
        .disabled(voice.isPreparing)
    }

    private func send() {
        guard !brain.chatBusy else { return }
        brain.send(drafts.chat); drafts.chat = ""
    }
}

/// Large unread app icon with count, monochrome-safe.
struct NoirUnreadIcon: View {
    let name: String
    let count: String
    let scale: CGFloat
    @ObservedObject var controls: NotificationActions
    @State private var hover = false
    var body: some View {
        Button { _ = controls.openApp(named: name) } label: {
            ZStack(alignment: .topTrailing) {
                Group {
                    if let icon = Accessibility.icon(forAppNamed: name) {
                        Image(nsImage: AppIconTrim.image(icon)).resizable().interpolation(.high).scaledToFit()
                    } else {
                        Image(systemName: "app.badge").font(.system(size: 22 * scale)).foregroundStyle(Noir.secondary)
                    }
                }
                .frame(width: 25 * scale, height: 25 * scale)
                .frame(width: 30 * scale, height: 30 * scale)
                .saturation(controls.isMuted(name) ? 0.2 : 1)
                .scaleEffect(hover ? 1.06 : 1)
                Text(count)
                    .font(.system(size: 9.5 * scale, weight: .bold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(.white).padding(.horizontal, 4 * scale)
                    .frame(minWidth: 16 * scale, minHeight: 16 * scale)
                    .background(controls.isMuted(name) ? Color.gray : Noir.alert, in: Capsule())
                    .overlay(Capsule().stroke(Color.black, lineWidth: 1.5))
                    .fixedSize().offset(x: 6 * scale, y: -4 * scale)
            }
        }
        .buttonStyle(NoirPressStyle())
        .onHover { hover = $0 }
        .animation(Noir.snappy, value: hover)
        .help("\(name) · \(count) 条未读\(controls.isMuted(name) ? "（已静音）" : "")")
        .contextMenu {
            Button("打开 \(name)") { _ = controls.openApp(named: name) }
            if controls.isMuted(name) { Button("恢复小岛提醒") { controls.unmute(name) } }
            Button("小岛静音 30 分钟") { controls.muteApp(name, minutes: 30) }
            Button("今天不在小岛提醒") { controls.muteForToday(name) }
        }
    }
}
