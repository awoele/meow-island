import SwiftUI
import EventKit
import AppKit

/// One calendar event or dated reminder shown on the calendar page.
struct AgendaItem: Identifiable, Equatable {
    enum Kind: Equatable { case event, reminder }
    let id: String
    let kind: Kind
    let title: String
    /// Event start, or reminder due date.
    let date: Date
    let end: Date?
    /// All-day event, or a reminder that has a date but no time.
    let allDay: Bool
    let color: Color
    let url: URL?
    var overdue = false
}

struct AgendaDay: Identifiable, Equatable {
    let day: Date
    let items: [AgendaItem]
    var id: Date { day }
}

/// Chinese date strings used by the calendar page (lunar day, weekday, day titles).
enum AgendaText {
    static let zh = Locale(identifier: "zh_CN")

    /// Lunar day ("初五"); on the 1st returns the month name instead ("冬月"), like printed calendars.
    static func lunar(_ date: Date) -> (short: String, full: String) {
        let chinese = Calendar(identifier: .chinese)
        let c = chinese.dateComponents([.month, .day, .isLeapMonth], from: date)
        let m = max(1, min(12, c.month ?? 1)), d = max(1, min(30, c.day ?? 1))
        let months = ["正", "二", "三", "四", "五", "六", "七", "八", "九", "十", "冬", "腊"]
        let month = (c.isLeapMonth == true ? "闰" : "") + months[m - 1] + "月"
        let day: String
        switch d {
        case 20: day = "二十"
        case 30: day = "三十"
        default:
            let tens = ["初", "十", "廿", "三"][(d - 1) / 10]
            let ones = ["一", "二", "三", "四", "五", "六", "七", "八", "九", "十"][(d - 1) % 10]
            day = tens + ones
        }
        return (d == 1 ? month : day, "农历" + month + day)
    }

    static func weekday(_ date: Date) -> String {
        let names = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]
        return names[(Calendar.current.component(.weekday, from: date) - 1) % 7]
    }

    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter(); f.locale = zh; f.dateFormat = "M月d日 EEEE"; return f
    }()
    private static let shortDay: DateFormatter = {
        let f = DateFormatter(); f.locale = zh; f.dateFormat = "M月d日"; return f
    }()
    private static let clock: DateFormatter = {
        let f = DateFormatter(); f.locale = zh; f.dateFormat = "HH:mm"; return f
    }()

    /// "今天" / "明天" / "11月15日 星期日".
    static func dayTitle(_ day: Date, now: Date) -> String {
        let cal = Calendar.current
        if cal.isDate(day, inSameDayAs: now) { return "今天" }
        if let t = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now)), cal.isDate(day, inSameDayAs: t) { return "明天" }
        return dayFormatter.string(from: day)
    }

    /// Short label for compact lists: "14:00" today, otherwise "明天" / "周日".
    static func shortWhen(_ item: AgendaItem, now: Date) -> String {
        let cal = Calendar.current
        if item.overdue { return "已过期" }
        if cal.isDate(item.date, inSameDayAs: now) || item.date < now { return item.allDay ? "今天" : clock.string(from: item.date) }
        if let t = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now)), cal.isDate(item.date, inSameDayAs: t) { return "明天" }
        return weekday(item.date)
    }

    static func time(_ item: AgendaItem) -> String {
        if item.overdue {
            let cal = Calendar.current
            let when: String
            if cal.isDateInToday(item.date) { when = item.allDay ? "今天" : clock.string(from: item.date) }
            else if cal.isDateInYesterday(item.date) { when = "昨天" }
            else { when = shortDay.string(from: item.date) }
            return "已过期 · " + when
        }
        if item.allDay { return "全天" }
        if item.kind == .event, let end = item.end, Calendar.current.isDate(end, inSameDayAs: item.date), end > item.date {
            return clock.string(from: item.date) + " – " + clock.string(from: end)
        }
        return clock.string(from: item.date)
    }

    /// "还有 2 个提醒事项" / "还有 1 个日程" / "还有 3 项".
    static func more<C: Collection>(_ items: C) -> String where C.Element == AgendaItem {
        let n = items.count
        if items.allSatisfy({ $0.kind == .reminder }) { return "还有 \(n) 个提醒事项" }
        if items.allSatisfy({ $0.kind == .event }) { return "还有 \(n) 个日程" }
        return "还有 \(n) 项"
    }

    @MainActor static func openApp(_ bundleID: String) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }
}

private struct AgendaReminderRow: @unchecked Sendable {
    let id: String
    let title: String
    let due: Date
    let hasTime: Bool
    let color: CGColor?
}

extension CalendarStore {
    static var remindersAccess: Bool { EKEventStore.authorizationStatus(for: .reminder) == .fullAccess }

    /// Ask for calendar and reminders access, one system prompt after the other.
    func requestAgendaAccess() {
        Task {
            if !Self.hasAccess { _ = try? await store.requestFullAccessToEvents() }
            if !Self.remindersAccess { _ = try? await store.requestFullAccessToReminders() }
            store.refreshSourcesIfNecessary()
            reload()
        }
    }

    /// Today's events (left column) plus 7 days of events and dated reminders (right column).
    func reloadAgenda() {
        guard !UIReview.isEnabled else { return }
        agendaAuthorized = Self.hasAccess
        remindersAuthorized = Self.remindersAccess
        let cal = Calendar.current, now = Date()
        let today0 = cal.startOfDay(for: now)
        guard let tomorrow0 = cal.date(byAdding: .day, value: 1, to: today0),
              let horizon = cal.date(byAdding: .day, value: 7, to: today0) else { return }
        var events: [AgendaItem] = []
        if agendaAuthorized {
            let predicate = store.predicateForEvents(withStart: today0, end: horizon, calendars: nil)
            events = store.events(matching: predicate).filter { $0.endDate > now }.map(Self.agendaItem)
        }
        let todays = events.filter { $0.date < tomorrow0 }.sorted(by: Self.order)
        if todays != agendaToday { agendaToday = todays }
        let future = events.filter { $0.date >= tomorrow0 }
        guard remindersAuthorized else { publishUpcoming(future, reminders: []); return }
        let predicate = store.predicateForIncompleteReminders(withDueDateStarting: today0, ending: horizon, calendars: nil)
        store.fetchReminders(matching: predicate) { [weak self] items in
            let rows = (items ?? []).compactMap(Self.reminderRow)
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated { self?.publishUpcoming(future, reminders: rows) }
            }
        }
    }

    /// Mark a reminder done. It stays visible with a filled check for a moment, then leaves the list.
    func complete(_ item: AgendaItem) {
        guard item.kind == .reminder, !completing.contains(item.id) else { return }
        completing.insert(item.id)
        if !UIReview.isEnabled {
            guard let reminder = store.calendarItem(withIdentifier: item.id) as? EKReminder else {
                completing.remove(item.id); reloadAgenda(); return
            }
            reminder.isCompleted = true
            do { try store.save(reminder, commit: true) } catch { completing.remove(item.id); return }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.completing.remove(item.id)
                if UIReview.isEnabled {
                    self.upcoming = self.upcoming.compactMap { day in
                        let rest = day.items.filter { $0.id != item.id }
                        return rest.isEmpty ? nil : AgendaDay(day: day.day, items: rest)
                    }
                } else {
                    self.reloadAgenda()
                }
            }
        }
    }

    private func publishUpcoming(_ future: [AgendaItem], reminders: [AgendaReminderRow]) {
        let cal = Calendar.current, now = Date()
        let today0 = cal.startOfDay(for: now)
        var buckets: [Date: [AgendaItem]] = [:]
        for r in reminders {
            let day = cal.startOfDay(for: r.due)
            // Overdue reminders are not shown.
            if day < today0 || (r.hasTime && r.due < now) { continue }
            let overdue = false
            buckets[day, default: []].append(AgendaItem(
                id: r.id, kind: .reminder, title: r.title, date: r.due, end: nil, allDay: !r.hasTime,
                color: r.color.map { Color(cgColor: $0) } ?? Noir.secondary, url: nil, overdue: overdue))
        }
        for e in future { buckets[cal.startOfDay(for: e.date), default: []].append(e) }
        // Keep a just-completed reminder on screen until its check animation finishes.
        let present = Set(buckets.values.flatMap { $0.map(\.id) })
        for day in upcoming {
            for item in day.items where completing.contains(item.id) && !present.contains(item.id) {
                buckets[day.day, default: []].append(item)
            }
        }
        let days = buckets.keys.sorted().map { AgendaDay(day: $0, items: (buckets[$0] ?? []).sorted(by: Self.order)) }
        if days != upcoming { upcoming = days }
    }

    static func order(_ a: AgendaItem, _ b: AgendaItem) -> Bool {
        if a.overdue != b.overdue { return a.overdue }
        if a.allDay != b.allDay { return a.allDay }
        if a.date != b.date { return a.date < b.date }
        return a.title < b.title
    }

    private static func agendaItem(_ event: EKEvent) -> AgendaItem {
        let link = info(event).url
        let id = (event.eventIdentifier ?? event.calendarItemIdentifier) + "|\(Int(event.startDate.timeIntervalSince1970))"
        return AgendaItem(id: id, kind: .event, title: event.title ?? "日程", date: event.startDate, end: event.endDate,
                          allDay: event.isAllDay, color: event.calendar.map { Color(cgColor: $0.cgColor) } ?? Noir.rim, url: link)
    }

    nonisolated private static func reminderRow(_ r: EKReminder) -> AgendaReminderRow? {
        guard var comps = r.dueDateComponents else { return nil }
        if comps.calendar == nil { comps.calendar = Calendar.current }
        guard let due = comps.date else { return nil }
        return AgendaReminderRow(id: r.calendarItemIdentifier, title: r.title ?? "未命名提醒", due: due,
                                 hasTime: comps.hour != nil, color: r.calendar?.cgColor)
    }

    /// In-memory sample for visual checks only; never touches EventKit.
    func loadPreviewAgenda() {
        let cal = Calendar.current, now = Date()
        let today0 = cal.startOfDay(for: now)
        func at(_ dayOffset: Int, _ h: Int, _ m: Int) -> Date {
            let d = cal.date(byAdding: .day, value: dayOffset, to: today0) ?? today0
            return cal.date(bySettingHour: h, minute: m, second: 0, of: d) ?? d
        }
        let blue = Color(red: 0.36, green: 0.62, blue: 1.0)
        let green = Color(red: 0.30, green: 0.75, blue: 0.40)
        let orange = Color(red: 1.0, green: 0.62, blue: 0.25)
        let gray = Color(white: 0.55)
        agendaAuthorized = true
        remindersAuthorized = true
        agendaToday = UIReview.variant == "calendar-empty" ? [] : [
            AgendaItem(id: "p-e1", kind: .event, title: "产品评审", date: at(0, 14, 0), end: at(0, 15, 0), allDay: false, color: blue, url: nil),
            AgendaItem(id: "p-e2", kind: .event, title: "和妈妈视频", date: at(0, 20, 30), end: at(0, 21, 0), allDay: false, color: orange, url: nil),
        ]
        upcoming = [
            AgendaDay(day: cal.date(byAdding: .day, value: 1, to: today0) ?? today0, items: [
                AgendaItem(id: "p-r1", kind: .reminder, title: "多喝热水！", date: at(1, 9, 0), end: nil, allDay: false, color: gray, url: nil),
                AgendaItem(id: "p-r2", kind: .reminder, title: "刷牙", date: at(1, 9, 20), end: nil, allDay: false, color: green, url: nil),
            ]),
            AgendaDay(day: cal.date(byAdding: .day, value: 2, to: today0) ?? today0, items: [
                AgendaItem(id: "p-r3", kind: .reminder, title: "取快递", date: at(2, 10, 0), end: nil, allDay: false, color: green, url: nil),
                AgendaItem(id: "p-r4", kind: .reminder, title: "给公主剪指甲", date: at(2, 20, 0), end: nil, allDay: false, color: orange, url: nil),
            ]),
        ]
    }
}
