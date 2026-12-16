import AppKit
import SwiftUI

/// Colours are assigned by rank (share of the week), so the few biggest forms get colour
/// and the long tail stays quiet grey — the way Screen Time does it.
enum StatsColors {
    nonisolated(unsafe) static var map: [PetState: Color] = [:]
    static func hex(_ v: UInt32) -> Color {
        Color(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }
    static var scheme: String { ProcessInfo.processInfo.environment["MEOW_STATS_SCHEME"] ?? "R" }
    static var ramp: [Color] {
        switch scheme {
        case "B": return [0x0A84FF, 0xAEAEB2, 0x8E8E93, 0x636366, 0x48484A, 0x3A3A3C].map(hex)
        case "C": return [0x0A84FF, 0x409CFF, 0x7DBBFF, 0xB8D9FF, 0x636366, 0x48484A].map(hex)
        case "A": return [0x0A84FF, 0x64D2FF, 0xFF9F0A, 0x8E8E93, 0x636366, 0x48484A].map(hex)
        // Sunset tonal ramp: rose → coral → peach → pale peach, then warm greys.
        // Muted (Morandi) rose ramp: dusty rose → clay → sand → cream → mauve → dusk.
        default: return [0xCF7D8E, 0xD39C91, 0xD6B8A2, 0xE6D8CA, 0xA48DA6, 0x6F6483].map(hex)
        }
    }
    /// Solid darker version (mixed toward black) — avoids the muddy look of transparency over the glow.
    static func dim(_ c: Color, _ amount: Double = 0.22) -> Color {
        let n = NSColor(c).usingColorSpace(.sRGB) ?? .gray
        let k = 1 - amount
        return Color(red: Double(n.redComponent) * k, green: Double(n.greenComponent) * k, blue: Double(n.blueComponent) * k)
    }
    static func assign(_ order: [PetState]) {
        let r = ramp
        map = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($0.element, r[min($0.offset, r.count - 1)]) })
    }
}

extension PetState {
    var formColor: Color { StatsColors.map[self] ?? StatsColors.hex(0x48484A) }
    /// Fixed drawing order around every ring.
    nonisolated(unsafe) static var ringOrder: [PetState] = [.agent, .study, .create, .chat, .surf, .chill]
}

/// Segmented ring: one arc per form, round caps, a small constant gap between arcs.
struct FormRing: View {
    struct Slice: Identifiable { let state: PetState; let seconds: Double; var id: String { state.rawValue } }
    let slices: [Slice]
    let diameter: CGFloat
    let line: CGFloat
    let gap: CGFloat
    var progress: Double = 1
    var glow: CGFloat = 0
    var track: Color = Color.white.opacity(0.07)

    var body: some View {
        let total = slices.map(\.seconds).reduce(0, +)
        let gapFraction = slices.count > 1 ? Double(gap / (.pi * (diameter - line))) : 0
        var start = 0.0
        let arcs: [(Slice, Double, Double)] = slices.map { slice in
            let span = total > 0 ? slice.seconds / total : 0
            defer { start += span }
            return (slice, start, start + span)
        }
        return ZStack {
            Circle().stroke(track, lineWidth: line)
            ForEach(arcs, id: \.0.id) { slice, from, to in
                let a = (from + gapFraction / 2) * progress
                let b = max(a + 0.001, (to - gapFraction / 2) * progress)
                Circle()
                    .trim(from: a, to: b)
                    .stroke(slice.state.formColor, style: StrokeStyle(lineWidth: line, lineCap: .butt))
                    .rotationEffect(.degrees(-90))
                    .shadow(color: slice.state.formColor.opacity(glow > 0 ? 0.5 : 0), radius: glow)
            }
        }
        .frame(width: diameter, height: diameter)
    }
}

/// "这一周": left = the chosen day's ring (today by default) with its legend;
/// right = the week's totals and one small ring per day. Two equal columns, fixed height.
@MainActor
struct NoirTodayPage: View {
    let ctx: NoirPageContext
    @ObservedObject private var companion: CompanionStore
    @ObservedObject private var settings: SettingsStore
    @State private var selectedKey: String
    @State private var appeared = false

    init(ctx: NoirPageContext) {
        self.ctx = ctx
        _companion = ObservedObject(wrappedValue: ctx.env.companion)
        _settings = ObservedObject(wrappedValue: ctx.env.settings)
        let offset = UIReview.isEnabled && UIReview.variant == "today-history" ? -3 : 0
        let date = Calendar.current.date(byAdding: .day, value: offset, to: ctx.env.companion.now) ?? ctx.env.companion.now
        _selectedKey = State(initialValue: CompanionStore.key(for: date))
    }

    private var s: CGFloat { ctx.scale }
    private var palette: NoirPalette { NoirPalette.resolve(mode: settings.themeRaw, page: .today) }
    private let columnHeight: CGFloat = 182

    // MARK: Data

    private struct Day: Identifiable {
        let date: Date
        let id: String
        let seconds: [PetState: Double]
        let focusDone: Int
        let focusSeconds: Double
        let isToday: Bool
        var total: Double { seconds.values.reduce(0, +) }
        var weekday: String {
            ["日", "一", "二", "三", "四", "五", "六"][Calendar.current.component(.weekday, from: date) - 1]
        }
        var title: String {
            let c = Calendar.current
            let md = "\(c.component(.month, from: date))月\(c.component(.day, from: date))日"
            return isToday ? "今天 · \(md)" : "周\(weekday) · \(md)"
        }
        var slices: [FormRing.Slice] {
            PetState.ringOrder.compactMap { st in
                let v = seconds[st] ?? 0
                return v > 0 ? FormRing.Slice(state: st, seconds: v) : nil
            }
        }
    }

    private var week: [Day] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: companion.now)
        let todayKey = CompanionStore.key(for: today)
        return (-6...0).map { offset in
            let date = calendar.date(byAdding: .day, value: offset, to: today) ?? today
            let key = CompanionStore.key(for: date)
            var values: [PetState: Double] = [:]
            for (k, v) in companion.seconds(onDay: date) where v.isFinite && v > 0 {
                if let st = PetState(rawValue: k) { values[st, default: 0] += v }
            }
            let focus = companion.focus(onDay: date)
            return Day(date: date, id: key, seconds: values, focusDone: max(0, focus.done),
                       focusSeconds: focus.seconds.isFinite ? max(0, focus.seconds) : 0, isToday: key == todayKey)
        }
    }

    // MARK: Body

    var body: some View {
        let days = week
        var merged: [PetState: Double] = [:]
        for d in days { for (k, v) in d.seconds { merged[k, default: 0] += v } }
        let used = merged.filter { $0.value > 0 }.sorted { $0.value > $1.value }.map(\.key)
        let order = used + PetState.allCases.filter { !used.contains($0) }
        let _ = { PetState.ringOrder = order; StatsColors.assign(order) }()
        let day = days.first { $0.id == selectedKey } ?? days[6]
        return HStack(alignment: .top, spacing: 0) {
            dayColumn(day)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .frame(height: columnHeight * s, alignment: .topLeading)
            Rectangle().fill(Noir.hairline).frame(width: 1 * s, height: columnHeight * s)
                .padding(.horizontal, 18 * s)
            weekColumn(days, selected: day)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .frame(height: columnHeight * s, alignment: .topLeading)
        }
        .padding(.horizontal, 16 * s)
        .padding(.top, 10 * s)
        .frame(width: ctx.size.width, height: ctx.size.height, alignment: .topLeading)
        .onAppear {
            if ctx.reducedMotion { appeared = true } else { withAnimation(.easeOut(duration: 0.8)) { appeared = true } }
        }
        .transaction { t in
            if ctx.reducedMotion { t.animation = nil; t.disablesAnimations = true }
        }
    }

    // MARK: Left — one day

    private func dayColumn(_ day: Day) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(day.title).font(Noir.headline(s)).foregroundStyle(Noir.text).noirLines()
                Spacer(minLength: 4 * s)
                if !day.isToday {
                    Button {
                        withAnimation(Noir.spring) { selectedKey = CompanionStore.key(for: companion.now) }
                    } label: {
                        Text("回到今天").font(Noir.micro(s)).foregroundStyle(Noir.secondary)
                            .padding(.horizontal, 8 * s).frame(height: 18 * s)
                            .background(Capsule().fill(Noir.fill))
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(height: 20 * s)

            Spacer(minLength: 0)
            HStack(alignment: .center, spacing: 16 * s) {
                ZStack {
                    FormRing(slices: day.slices, diameter: 104 * s, line: 10 * s, gap: 2 * s,
                             progress: appeared ? 1 : 0, glow: 0)
                        .animation(ctx.reducedMotion ? nil : Noir.spring, value: day.id)
                    centerTotal(day.total)
                }
                legend(day)
            }
            .frame(height: 108 * s)
            Spacer(minLength: 0)

            HStack(spacing: 14 * s) {
                stat("timer", "\(day.focusDone)", "次专注")
                stat("hourglass", "\(Int(day.focusSeconds / 60))", "分钟专注")
                Spacer(minLength: 0)
            }
            .frame(height: 18 * s)
        }
    }

    private func centerTotal(_ seconds: Double) -> some View {
        let mins = Int(seconds / 60)
        let hours = mins / 60
        let big = Font.system(size: 26 * s, weight: .semibold)
        let unit = Font.system(size: 12 * s, weight: .medium)
        let main: Text = hours > 0
            ? Text("\(hours)").font(big).foregroundColor(Noir.text) + Text("h").font(unit).foregroundColor(Noir.tertiary)
            : Text("\(mins)").font(big).foregroundColor(Noir.text) + Text("m").font(unit).foregroundColor(Noir.tertiary)
        return VStack(spacing: 1 * s) {
            main.monospacedDigit().tracking(-0.4 * s).lineLimit(1).minimumScaleFactor(0.6)
            Text(hours > 0 && mins % 60 > 0 ? "\(mins % 60) 分" : "陪伴")
                .font(Noir.micro(s)).foregroundStyle(Noir.tertiary).noirLines()
        }
        .frame(width: 78 * s)
    }

    private func legend(_ day: Day) -> some View {
        let total = max(1, day.total)
        let rows = day.slices.sorted { $0.seconds > $1.seconds }
        return VStack(alignment: .leading, spacing: 4 * s) {
            if rows.isEmpty {
                Text("这一天还没有陪伴记录").font(Noir.caption(s)).foregroundStyle(Noir.tertiary).noirLines(2)
            }
            ForEach(rows) { item in
                HStack(spacing: 7 * s) {
                    Circle().fill(item.state.formColor).frame(width: 7 * s, height: 7 * s)
                    Text(item.state.shortTitle).font(Noir.caption(s)).foregroundStyle(Noir.secondary)
                        .lineLimit(1).fixedSize()
                    Spacer(minLength: 6 * s)
                    (Text("\(Int((item.seconds / total * 100).rounded()))")
                        .font(.system(size: 12 * s, weight: .semibold)).foregroundColor(Noir.text)
                     + Text("%").font(.system(size: 9 * s, weight: .medium)).foregroundColor(Noir.tertiary))
                        .monospacedDigit().lineLimit(1).fixedSize()
                }
                .frame(height: 15 * s)
                .help("\(item.state.shortTitle) · \(CompanionStore.duration(item.seconds))")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .layoutPriority(1)
    }

    private func stat(_ symbol: String, _ value: String, _ label: String) -> some View {
        HStack(spacing: 4 * s) {
            Image(systemName: symbol).font(.system(size: 9.5 * s, weight: .semibold)).foregroundStyle(Noir.tertiary)
            (Text(value).font(.system(size: 12 * s, weight: .semibold)).foregroundColor(Noir.text)
             + Text(" " + label).font(Noir.micro(s)).foregroundColor(Noir.tertiary))
                .monospacedDigit().lineLimit(1)
        }
    }

    // MARK: Right — the week as a stacked bar chart

    private let barArea: CGFloat = 100

    private func weekColumn(_ days: [Day], selected: Day) -> some View {
        let total = days.map(\.total).reduce(0, +)
        let active = days.filter { $0.total > 0 }
        let average = active.isEmpty ? 0 : total / Double(active.count)
        let maximum = max(1, days.map(\.total).max() ?? 1)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("这一周").font(Noir.headline(s)).foregroundStyle(Noir.text)
                Spacer(minLength: 0)
                Text("近 7 天").font(Noir.micro(s)).foregroundStyle(Noir.tertiary)
            }
            .frame(height: 20 * s)
            Color.clear.frame(height: 8 * s)
            HStack(alignment: .firstTextBaseline, spacing: 12 * s) {
                weekTotal(total).help(CompanionStore.duration(total))
                Spacer(minLength: 0)
                stat("chart.line.flattrend.xyaxis", Self.short(average), "日均")
            }
            .frame(height: 34 * s)
            Spacer(minLength: 0)
            ZStack(alignment: .topLeading) {
                HStack(alignment: .bottom, spacing: 0) {
                    ForEach(days) { day in
                        dayBar(day, selected: day.id == selected.id, maximum: maximum).frame(maxWidth: .infinity)
                    }
                }
                if average > 0 {
                    // Dashed average line across the bar area.
                    let y = 4 * s + barArea * s * (1 - CGFloat(average / maximum))
                    GeometryReader { g in
                        Path { p in p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: g.size.width, y: y)) }
                            .stroke(Color.white.opacity(0.22), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    }
                    .allowsHitTesting(false)
                }
            }
            .frame(height: (barArea + 4 + 6 + 13 + 4) * s)
        }
    }

    private func weekTotal(_ seconds: Double) -> some View {
        let mins = Int(seconds / 60)
        let big = Font.system(size: 28 * s, weight: .semibold)
        let unit = Font.system(size: 12 * s, weight: .medium)
        var text = Text("\(mins / 60)").font(big).foregroundColor(Noir.text) + Text("h").font(unit).foregroundColor(Noir.tertiary)
        if mins % 60 > 0 {
            text = text + Text(" \(mins % 60)").font(big).foregroundColor(Noir.text) + Text("m").font(unit).foregroundColor(Noir.tertiary)
        }
        return text.monospacedDigit().tracking(-0.4 * s).lineLimit(1).minimumScaleFactor(0.6)
    }

    private func dayBar(_ day: Day, selected: Bool, maximum: Double) -> some View {
        let area = barArea * s
        let gap: CGFloat = 1 * s
        let parts = Array(day.slices.reversed()) // drawn top → bottom; 写代码 sits at the base
        let full = day.total > 0 ? max(6 * s, area * CGFloat(day.total / maximum)) : 3 * s
        let height = full * (appeared ? 1 : 0.02)
        let usable = max(0, height - CGFloat(max(0, parts.count - 1)) * gap)
        return Button {
            withAnimation(Noir.spring) { selectedKey = day.id }
        } label: {
            VStack(spacing: 6 * s) {
                Group {
                    if parts.isEmpty {
                        Capsule().fill(Color.white.opacity(0.08)).frame(width: 16 * s, height: 3 * s)
                    } else {
                        VStack(spacing: gap) {
                            ForEach(parts) { item in
                                Rectangle().fill(selected ? item.state.formColor : StatsColors.dim(item.state.formColor))
                                    .frame(height: max(1, usable * CGFloat(item.seconds / max(1, day.total))))
                            }
                        }
                        .frame(width: 16 * s, height: height)
                        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 4 * s, bottomLeadingRadius: 1.5 * s, bottomTrailingRadius: 1.5 * s, topTrailingRadius: 4 * s, style: .continuous))
                    }
                }
                .frame(height: area, alignment: .bottom)
                Text(day.isToday ? "今" : day.weekday)
                    .font(.system(size: 11 * s, weight: selected ? .semibold : .medium))
                    .foregroundStyle(selected ? Noir.text : Noir.tertiary)
                    .frame(height: 13 * s)
            }
            .padding(.top, 4 * s)
            .padding(.bottom, 4 * s)
            .frame(width: 30 * s)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(dayHelp(day))
        .accessibilityLabel("\(day.title)，陪伴 \(CompanionStore.duration(day.total))")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func dayHelp(_ day: Day) -> String {
        let forms = day.slices.map { "\($0.state.shortTitle) · \(CompanionStore.duration($0.seconds))" }
        return (["\(day.title) · \(CompanionStore.duration(day.total))"] + forms).joined(separator: "\n")
    }

    /// "3.5h" / "45m"
    private static func short(_ seconds: Double) -> String {
        if seconds >= 3600 {
            let h = seconds / 3600
            return h >= 10 ? String(format: "%.0fh", h) : String(format: "%.1fh", h)
        }
        return "\(Int(seconds / 60))m"
    }
}
