import SwiftUI

/// Focus & agenda page: focus dial on the left, an "Up Next"-style calendar on the right
/// (big date · lunar day · weekday, then today's events and upcoming events/reminders).
@MainActor
struct NoirFocusPage: View {
    let ctx: NoirPageContext
    @ObservedObject private var companion: CompanionStore
    @ObservedObject private var calendar: CalendarStore
    @ObservedObject private var settings: SettingsStore
    @State private var dragAnchor: CGFloat?
    @State private var hovered: String?

    init(ctx: NoirPageContext) {
        self.ctx = ctx
        _companion = ObservedObject(wrappedValue: ctx.env.companion)
        _calendar = ObservedObject(wrappedValue: ctx.env.calendar)
        _settings = ObservedObject(wrappedValue: ctx.env.settings)
    }

    // MARK: Layout constants (points, multiplied by scale)
    private static let sidePad: CGFloat = 8
    private static let topPad: CGFloat = 6
    /// Numeral column hugs its content: "25" while idle, "24:59" while counting down.
    private var numeralPts: CGFloat { idle ? 100 : 124 }
    /// Left column is fixed; the agenda on the right takes the rest.
    private static let leftColW: CGFloat = 200
    /// Width of the focus cluster (rail + numeral), centred inside the left half.
    private var clusterW: CGFloat { Self.railW + 12 + numeralPts }
    private static let gap: CGFloat = 16
    private static let railW: CGFloat = 64
    private static let railH: CGFloat = 152

    private var s: CGFloat { ctx.scale }
    private var now: Date { companion.now }
    private var contentH: CGFloat { ctx.size.height - (Self.topPad + 2) * s }
    private var halfW: CGFloat { Self.leftColW * s }
    private var rightW: CGFloat { ctx.size.width - (2 * Self.sidePad + 2 * Self.gap + Self.leftColW) * s - 1 }
    private var idle: Bool { companion.focus == .idle }
    private var tickMinutes: [Int] { Array(Set([5, 35] + CompanionStore.presets)).sorted() }
    private var railPosition: CGFloat {
        // One consistent 0...60-minute rail; selection is clamped to 5...60.
        let value = companion.focusRemaining / 3600
        return CGFloat(min(1, max(0, value)))
    }
    private var numeral: String {
        idle ? "\(companion.focusMinutes)" : CompanionStore.clock(companion.focusRemaining)
    }
    private var focusTitle: String {
        switch companion.focus {
        case .idle: return "专注 · 分钟"
        case .running: return "专注中 · 剩余"
        case .paused: return "已暂停 · 剩余"
        }
    }
    private var actionTitle: String {
        switch companion.focus {
        case .idle: return "开始专注"
        case .running: return "暂停"
        case .paused: return "继续"
        }
    }
    private var dailySummary: String {
        "今日 \(companion.focusDoneToday) 个番茄 · 专注 \(CompanionStore.duration(companion.focusSecondsToday))"
    }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            focusColumn
                .frame(width: clusterW * s)
                .frame(width: halfW, height: contentH, alignment: .top)
                .animation(ctx.reducedMotion ? nil : Noir.spring, value: idle)
            Rectangle().fill(Noir.hairline)
                .frame(width: 1, height: contentH - 28 * s)
                .padding(.top, 14 * s)
                .padding(.horizontal, Self.gap * s)
            agendaColumn
                .frame(width: rightW, height: contentH, alignment: .topLeading)
        }
        .padding(.horizontal, Self.sidePad * s)
        .padding(.top, Self.topPad * s)
        .frame(width: ctx.size.width, height: ctx.size.height, alignment: .topLeading)
    }

    // MARK: - Focus (left)

    private var focusColumn: some View {
        VStack(alignment: .leading, spacing: 8 * s) {
            HStack(alignment: .top, spacing: 12 * s) {
                scaleControl
                    .frame(width: Self.railW * s, height: Self.railH * s)
                VStack(alignment: .leading, spacing: 0) {
                    Text(focusTitle)
                        .font(Noir.caption(s))
                        .foregroundStyle(Noir.secondary)
                        .noirLines()
                        .frame(height: 18 * s, alignment: .leading)
                    Color.clear.frame(height: 2 * s)
                    Text(numeral)
                        .font(Noir.numeral((idle ? 60 : 50) * s))
                        .monospacedDigit()
                        .foregroundStyle(Noir.text)
                        .noirLines()
                        .minimumScaleFactor(0.8)
                        .contentTransition(.numericText())
                        .frame(width: numeralW, height: 74 * s, alignment: .leading)
                        .animation(ctx.reducedMotion ? nil : Noir.spring, value: numeral)
                        .accessibilityLabel(idle ? "专注 \(companion.focusMinutes) 分钟" : "剩余 \(numeral)")
                    Color.clear.frame(height: 10 * s)
                    focusActions
                        .frame(height: 28 * s)
                }
                .padding(.vertical, 10 * s)
                .frame(width: numeralW, height: Self.railH * s, alignment: .topLeading)
            }
            .frame(height: Self.railH * s)
            Text(dailySummary)
                .font(Noir.micro(s))
                .foregroundStyle(Noir.tertiary)
                .noirLines()
                .frame(width: clusterW * s, height: 12 * s, alignment: .leading)
                .help(dailySummary)
        }
        .padding(.top, 2 * s)
    }

    private var numeralW: CGFloat { numeralPts * s }

    private var scaleControl: some View {
        ZStack(alignment: .topLeading) {
            ElasticRail(axis: .vertical, position: railPosition,
                        depth: 13 * s, spread: 30 * s, direction: 1,
                        glow: true, lineOpacity: 0.70)
                .frame(width: 32 * s, height: 118 * s)
                .position(x: 48 * s, y: 76 * s)

            ForEach(tickMinutes, id: \.self) { minutes in
                Button { setMinutes(minutes) } label: {
                    HStack(spacing: 3 * s) {
                        Text("\(minutes)")
                            .font(Noir.micro(s))
                            .monospacedDigit()
                            .noirLines()
                            .frame(width: 18 * s, alignment: .trailing)
                        Rectangle().frame(width: 4 * s, height: s)
                    }
                    .foregroundStyle(companion.focusMinutes == minutes && idle ? Noir.secondary : Noir.tertiary)
                    .frame(width: 25 * s, height: 18 * s)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!idle)
                .position(x: 12.5 * s,
                          y: (17 + CGFloat(minutes) / 60 * 118) * s)
                .help("专注 \(minutes) 分钟")
                .accessibilityLabel("设为 \(minutes) 分钟")
            }

            Button { companion.toggleFocus() } label: {
                NoirKnob(diameter: 34 * s, lit: companion.isFocusing) {
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 11 * s, weight: .medium))
                        .foregroundStyle(Noir.text)
                }
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .position(x: 43 * s, y: (17 + railPosition * 118) * s)
            .help(idle ? "轻点开始专注" : "轻点\(actionTitle)")
            .accessibilityLabel(actionTitle)
        }
        .frame(width: Self.railW * s, height: Self.railH * s)
        .contentShape(Rectangle())
        .coordinateSpace(name: "NoirFocusPageScale")
        .highPriorityGesture(scaleDrag, including: idle ? .all : .none)
        .animation(ctx.reducedMotion ? nil : Noir.spring, value: railPosition)
        .accessibilityElement(children: .contain)
        .accessibilityAdjustableAction { direction in
            guard idle else { return }
            switch direction {
            case .increment: setMinutes(companion.focusMinutes + 1)
            case .decrement: setMinutes(companion.focusMinutes - 1)
            @unknown default: break
            }
        }
    }

    private var scaleDrag: some Gesture {
        DragGesture(minimumDistance: 3 * s, coordinateSpace: .named("NoirFocusPageScale"))
            .onChanged { value in
                guard idle else { return }
                if dragAnchor == nil {
                    let start = value.startLocation
                    let onKnob = abs(start.x / s - 43) <= 17
                        && abs(start.y / s - (17 + railPosition * 118)) <= 17
                    dragAnchor = onKnob ? railPosition : (start.y / s - 17) / 118
                }
                let fraction = min(1, max(0, (dragAnchor ?? railPosition)
                                         + value.translation.height / (118 * s)))
                setMinutes(Int((fraction * 60).rounded()))
            }
            .onEnded { _ in dragAnchor = nil }
    }

    private func setMinutes(_ minutes: Int) {
        guard idle else { return }
        let clamped = min(60, max(5, minutes))
        guard companion.focusMinutes != clamped else { return }
        companion.focusMinutes = clamped
    }

    private var focusActions: some View {
        HStack(spacing: 8 * s) {
            Button { companion.toggleFocus() } label: {
                HStack(spacing: 5 * s) {
                    Image(systemName: companion.isFocusing ? "pause.fill" : "play.fill")
                        .font(.system(size: 10 * s, weight: .medium))
                    Text(actionTitle).font(Noir.caption(s)).noirLines()
                }
                .foregroundStyle(Noir.text)
                .frame(width: 88 * s, height: 28 * s)
                .noirSurface(RoundedRectangle(cornerRadius: 8 * s, style: .continuous))
            }
            .buttonStyle(NoirPressStyle())
            if !idle {
                NoirIconButton(symbol: "stop.fill", size: 28 * s, glyph: 10 * s,
                               help: "结束本次专注") { companion.stopFocus() }
            }
            Spacer(minLength: 0)
        }
    }

    // MARK: - Agenda (right)

    private var agendaColumn: some View {
        VStack(alignment: .leading, spacing: 0) {
            dateHeader.frame(height: 50 * s, alignment: .leading)
            Color.clear.frame(height: 10 * s)
            agendaBody
        }
    }

    private var dateHeader: some View {
        let lunar = AgendaText.lunar(now)
        return HStack(alignment: .center, spacing: 9 * s) {
            Text("\(Calendar.current.component(.day, from: now))")
                .font(.system(size: 44 * s, weight: .light))
                .monospacedDigit()
                .foregroundStyle(Noir.text)
                .fixedSize()
            hairline
            stacked(lunar.short, color: Noir.secondary)
            hairline
            stacked(AgendaText.weekday(now), color: Noir.alert)
        }
        .help("\(now.formatted(.dateTime.year().month().day().locale(AgendaText.zh))) · \(lunar.full)")
        .accessibilityElement(children: .combine)
    }

    private var hairline: some View {
        Rectangle().fill(Noir.hairline).frame(width: 1, height: 32 * s)
    }

    private func stacked(_ text: String, color: Color) -> some View {
        VStack(spacing: 2 * s) {
            ForEach(Array(text.enumerated()), id: \.offset) { _, ch in
                Text(String(ch)).font(.system(size: 13 * s, weight: .semibold)).foregroundStyle(color)
            }
        }
        .fixedSize()
    }

    private enum Block: Identifiable {
        case note(String), header(Date), row(AgendaItem), more([AgendaItem])
        var id: String {
            switch self {
            case let .note(t): return "n" + t
            case let .header(d): return "h\(d.timeIntervalSince1970)"
            case let .row(i): return "r" + i.id
            case let .more(items): return "m" + (items.first?.id ?? "")
            }
        }
    }

    private static let headerH: CGFloat = 16, rowH: CGFloat = 32, lineH: CGFloat = 16, spacing: CGFloat = 5

    private var listBudget: CGFloat {
        contentH - 60 * s - (calendar.remindersAuthorized ? 0 : 26 * s)
    }

    /// Fill the fixed column top-down: today's events (no heading — the big date is today),
    /// then upcoming days. Whatever does not fit collapses into "还有 N 个…".
    private var blocks: [Block] {
        let budget = listBudget
        let header = (Self.headerH + Self.spacing) * s, row = (Self.rowH + Self.spacing) * s, line = (Self.lineH + Self.spacing) * s
        var used: CGFloat = 0
        var out: [Block] = []
        func fill(_ items: [AgendaItem]) -> Bool {
            var shown = 0
            for item in items {
                let last = shown == items.count - 1
                guard used + row + (last ? 0 : line) <= budget else { break }
                out.append(.row(item)); used += row; shown += 1
            }
            if shown < items.count { out.append(.more(Array(items.dropFirst(shown)))); return false }
            return true
        }
        // Today = overdue reminders first, then today's events and reminders, in one group.
        let cal = Calendar.current
        let todayReminders = calendar.upcoming.filter { cal.isDate($0.day, inSameDayAs: now) }.flatMap(\.items)
        let today = (calendar.agendaToday + todayReminders).sorted(by: CalendarStore.order)
        let later = calendar.upcoming.filter { !cal.isDate($0.day, inSameDayAs: now) }
        if today.isEmpty {
            out.append(.note("今天无其他日程")); used += line + 2 * s
        } else if !fill(today) {
            return out
        }
        if later.isEmpty && calendar.remindersAuthorized {
            if used + line <= budget { out.append(.note("接下来 7 天没有安排")) }
            return out
        }
        for day in later {
            if used + header + row <= budget {
                out.append(.header(day.day)); used += header
                if !fill(day.items) { return out }
            } else if used + header + line <= budget {
                out.append(.header(day.day)); out.append(.more(day.items)); return out
            } else {
                return out
            }
        }
        return out
    }

    @ViewBuilder private var agendaBody: some View {
        if !calendar.agendaAuthorized && !calendar.remindersAuthorized {
            VStack(alignment: .leading, spacing: 6 * s) {
                Button { calendar.requestAgendaAccess() } label: {
                    HStack(spacing: 5 * s) {
                        Text("允许读取日历和提醒事项").font(Noir.callout(s))
                        Image(systemName: "chevron.right").font(.system(size: 9 * s, weight: .semibold))
                    }
                    .foregroundStyle(Noir.rim)
                    .contentShape(Rectangle())
                }
                .buttonStyle(NoirPressStyle())
                Text("授权后显示今天和接下来 7 天的安排，只在本机读取")
                    .font(Noir.micro(s)).foregroundStyle(Noir.tertiary).noirLines(2)
            }
        } else {
            VStack(alignment: .leading, spacing: Self.spacing * s) {
                ForEach(blocks) { block in
                    switch block {
                    case let .note(text):
                        Text(text)
                            .font(.system(size: 13 * s, weight: .regular))
                            .foregroundStyle(Noir.secondary)
                            .frame(height: Self.lineH * s, alignment: .leading)
                            .padding(.bottom, 2 * s)
                    case let .header(day):
                        Text(AgendaText.dayTitle(day, now: now))
                            .font(.system(size: 11 * s, weight: .semibold))
                            .foregroundStyle(Noir.secondary)
                            .frame(height: Self.headerH * s, alignment: .bottomLeading)
                    case let .row(item):
                        if item.kind == .reminder { reminderRow(item) } else { eventRow(item) }
                    case let .more(items):
                        moreLine(items)
                            .help(items.map { "\(AgendaText.time($0)) \($0.title)" }.joined(separator: "\n"))
                    }
                }
                Spacer(minLength: 0)
                if !calendar.remindersAuthorized {
                    Button { calendar.requestAgendaAccess() } label: {
                        HStack(spacing: 4 * s) {
                            Image(systemName: "checklist").font(.system(size: 10 * s, weight: .semibold))
                            Text("接入提醒事项").font(Noir.micro(s))
                            Image(systemName: "chevron.right").font(.system(size: 8 * s, weight: .semibold))
                        }
                        .foregroundStyle(Noir.rim)
                        .padding(.horizontal, 8 * s).frame(height: 20 * s)
                        .background(Capsule().fill(Noir.fill))
                    }
                    .buttonStyle(NoirPressStyle())
                }
            }
            .frame(maxHeight: .infinity, alignment: .topLeading)
        }
    }

    // MARK: Rows

    private func reminderRow(_ item: AgendaItem) -> some View {
        let done = calendar.completing.contains(item.id)
        return HStack(spacing: 8 * s) {
            Button { calendar.complete(item) } label: {
                ZStack {
                    Circle().stroke(item.color, lineWidth: 1.6 * s)
                    if done {
                        Circle().fill(item.color).padding(3 * s)
                            .transition(.scale.combined(with: .opacity))
                    }
                }
                .frame(width: 15 * s, height: 15 * s)
                .contentShape(Circle())
            }
            .buttonStyle(NoirPressStyle())
            .help("标记为完成")
            .accessibilityLabel("完成：\(item.title)")
            Button { AgendaText.openApp("com.apple.reminders") } label: {
                rowText(item, dimmed: done).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("在“提醒事项”中打开")
        }
        .padding(.horizontal, 9 * s)
        .frame(width: rightW, height: Self.rowH * s, alignment: .leading)
        .noirSurface(RoundedRectangle(cornerRadius: 8 * s, style: .continuous), hover: hovered == item.id)
        .onHover { hovered = $0 ? item.id : (hovered == item.id ? nil : hovered) }
        .animation(ctx.reducedMotion ? nil : Noir.snappy, value: done)
    }

    private func eventRow(_ item: AgendaItem) -> some View {
        Button {
            if let url = item.url { ctx.actions.open(url) } else { AgendaText.openApp("com.apple.iCal") }
        } label: {
            HStack(spacing: 8 * s) {
                Capsule().fill(item.color).frame(width: 3 * s, height: 20 * s).frame(width: 15 * s)
                rowText(item, dimmed: false)
                if item.url != nil {
                    Image(systemName: "video.fill").font(.system(size: 10 * s)).foregroundStyle(Noir.secondary)
                }
            }
            .padding(.horizontal, 9 * s)
            .frame(width: rightW, height: Self.rowH * s, alignment: .leading)
            .noirSurface(RoundedRectangle(cornerRadius: 8 * s, style: .continuous), hover: hovered == item.id)
            .contentShape(Rectangle())
        }
        .buttonStyle(NoirPressStyle())
        .onHover { hovered = $0 ? item.id : (hovered == item.id ? nil : hovered) }
        .help(item.url != nil ? "加入会议：\(item.title)" : "在“日历”中打开")
    }

    private func rowText(_ item: AgendaItem, dimmed: Bool) -> some View {
        HStack(spacing: 6 * s) {
            Text(item.title)
                .font(.system(size: 12.5 * s, weight: .semibold))
                .foregroundStyle(dimmed ? Noir.tertiary : Noir.text)
                .strikethrough(dimmed, color: Noir.tertiary)
                .noirLines()
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(AgendaText.time(item))
                .font(.system(size: 11 * s, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(item.overdue ? Noir.alert : Noir.secondary)
                .noirLines()
                .fixedSize()
        }
    }

    private func moreLine(_ items: [AgendaItem]) -> some View {
        HStack(spacing: 6 * s) {
            HStack(spacing: 2 * s) {
                ForEach(Array(items.prefix(3).enumerated()), id: \.offset) { _, item in
                    Capsule().fill(item.color).frame(width: 3 * s, height: 12 * s)
                }
            }
            Text(AgendaText.more(items)).font(.system(size: 11.5 * s, weight: .medium)).foregroundStyle(Noir.secondary)
        }
        .frame(height: Self.lineH * s, alignment: .leading)
        .padding(.leading, 2 * s)
    }
}
