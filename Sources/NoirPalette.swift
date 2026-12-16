import SwiftUI

// MARK: - Background glow palettes (only the coloured glow changes; black and UI accents stay)
//
// Colours are taken from the Aura site (awoele.github.io/aura-personal-blog) and lifted in
// brightness where needed so they read on pure black.

struct NoirPalette: Equatable {
    let id: String
    let name: String
    /// Main accent: selected states, rails, glows on controls.
    let accent: Color
    /// Lighter companion for text-on-black and highlights.
    let soft: Color
    /// Ambient glow gradient, from the corner outward.
    let glowA: Color
    let glowB: Color

    static func == (l: NoirPalette, r: NoirPalette) -> Bool { l.id == r.id }

    private static func hex(_ v: UInt32) -> Color {
        Color(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }

    /// Aura hero: #3877ea → #8baded → #d9d2ed
    static let ice = NoirPalette(id: "ice", name: "冰蓝", accent: hex(0x7FA6F2), soft: hex(0xC4D7FF),
                                 glowA: hex(0x3877EA), glowB: hex(0xB7B4EC))
    /// TravelFilm: #806542 warm amber, copper #df9a69
    static let amber = NoirPalette(id: "amber", name: "琥珀", accent: hex(0xD8B07C), soft: hex(0xEDD5B2),
                                   glowA: hex(0xA97C48), glowB: hex(0xDF9A69))
    /// IELTS Workbench: #665064 mauve, #d9d2ed lilac
    static let mauve = NoirPalette(id: "mauve", name: "紫藕", accent: hex(0xC7A3C4), soft: hex(0xE5CFE2),
                                   glowA: hex(0x8C6588), glowB: hex(0xC9BCEB))
    /// TrendRadar: #426d60 → teal #254344
    static let teal = NoirPalette(id: "teal", name: "青绿", accent: hex(0x80C4AE), soft: hex(0xC2E4D8),
                                  glowA: hex(0x4C8A77), glowB: hex(0x7FB9C4))
    /// Mystic One / metal: steel #77819c, silver #c2cbd5
    static let silver = NoirPalette(id: "silver", name: "银灰", accent: hex(0xB4BFCD), soft: hex(0xDDE3EA),
                                    glowA: hex(0x6E7A96), glowB: hex(0xC2CBD5))

    /// Dusk: indigo → orchid
    static let dusk = NoirPalette(id: "dusk", name: "暮紫", accent: hex(0xA59BF5), soft: hex(0xD8D2FB),
                                  glowA: hex(0x5B4BD6), glowB: hex(0xD688C0))
    /// Sunset: rose → peach
    static let sunset = NoirPalette(id: "sunset", name: "晚霞", accent: hex(0xF2928F), soft: hex(0xF9D6C6),
                                    glowA: hex(0xD95F7A), glowB: hex(0xF0A878))
    /// Graphite: neutral, lets charts carry the colour.
    static let graphite = NoirPalette(id: "graphite", name: "石墨", accent: hex(0x0A84FF), soft: hex(0xD1D1D6),
                                      glowA: hex(0x3A3A3C), glowB: hex(0x48484A))
    static let all: [NoirPalette] = [ice, dusk, mauve, teal, sunset, amber, silver, graphite]
    static func named(_ id: String) -> NoirPalette? { all.first { $0.id == id } }
    /// The only fixed themes offered in Settings. Anything else saved earlier falls back to per-page.
    static let choices: [NoirPalette] = [ice, sunset, graphite]

    /// Colour used for each page when the theme follows the page.
    /// Palette of the page currently on screen (set by the island root view).
    nonisolated(unsafe) static var current: NoirPalette = ice
    static func forPage(_ page: IslandPage) -> NoirPalette {
        switch page {
        case .cat: return ice
        case .music: return mauve
        case .tools: return silver
        case .manus: return dusk
        case .focus: return teal
        case .today: return sunset
        }
    }
    static func resolve(mode: String, page: IslandPage?) -> NoirPalette {
        if let fixed = choices.first(where: { $0.id == mode }) { return fixed }
        return page.map(forPage) ?? ice
    }
    static let byPageID = "page"
}

/// Ambient corner glow with a two-colour gradient. Black stays black: it is screen-blended light.
struct NoirGradientGlow: View {
    let palette: NoirPalette
    var intensity: Double = 1
    var reducedMotion = false
    var body: some View {
        if reducedMotion { glow(phase: 0) }
        else {
            TimelineView(.animation(minimumInterval: 1.0 / 15.0)) { ctx in
                glow(phase: ctx.date.timeIntervalSinceReferenceDate)
            }
        }
    }
    private func glow(phase: Double) -> some View {
        GeometryReader { g in
            let drift = CGFloat(sin(phase / 3.2)) * 0.04
            let drift2 = CGFloat(cos(phase / 4.1)) * 0.05
            ZStack {
                // Top half stays pure black; colour rises softly from the bottom edge.
                LinearGradient(stops: [
                    .init(color: .clear, location: 0),
                    .init(color: .clear, location: 0.42),
                    .init(color: palette.glowA.opacity(0.10 * intensity), location: 0.72),
                    .init(color: palette.glowA.opacity(0.26 * intensity), location: 1)
                ], startPoint: .top, endPoint: .bottom)
                RadialGradient(colors: [palette.glowA.opacity(0.30 * intensity), .clear],
                               center: UnitPoint(x: 0.22 + drift, y: 1.08), startRadius: 0, endRadius: g.size.width * 0.42)
                RadialGradient(colors: [palette.glowB.opacity(0.24 * intensity), .clear],
                               center: UnitPoint(x: 0.78 + drift2, y: 1.10), startRadius: 0, endRadius: g.size.width * 0.40)
            }
            .blendMode(.screen)
        }
        .allowsHitTesting(false)
    }
}

/// Four calm choices: per page, or one glow everywhere.
struct NoirThemePicker: View {
    @Binding var selection: String
    private var current: String {
        NoirPalette.choices.contains { $0.id == selection } ? selection : NoirPalette.byPageID
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("背景光晕").foregroundStyle(Noir.text)
                Spacer()
                Text(current == NoirPalette.byPageID ? "每页各用一种颜色" : "所有页面统一")
                    .font(Noir.caption(1)).foregroundStyle(Noir.tertiary)
            }
            HStack(spacing: 6) {
                option(id: NoirPalette.byPageID, name: "每页不同",
                       colors: [NoirPalette.ice.glowA, NoirPalette.dusk.glowA, NoirPalette.sunset.glowA])
                ForEach(NoirPalette.choices, id: \.id) { p in
                    option(id: p.id, name: p.name, colors: [p.glowA, p.glowB])
                }
            }
        }
    }
    private func option(id: String, name: String, colors: [Color]) -> some View {
        let on = current == id
        return Button { selection = id } label: {
            HStack(spacing: 6) {
                Circle().fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 10, height: 10)
                Text(name).font(Noir.caption(1)).foregroundStyle(on ? Noir.text : Noir.secondary)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(on ? Noir.fillHover : Color.clear))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(on ? Noir.text.opacity(0.35) : Noir.hairline, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(name)
    }
}
