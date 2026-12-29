import SwiftUI

struct DateGrid: View {
    @Environment(AppStore.self) private var app
    var selected: Int64?
    var expanded: Bool
    var allowPast = false
    var choose: (Int64) -> Void
    @State private var more = false
    @State private var firstMonth = 0
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var availableWidth: CGFloat = 320
    @State private var wheel = false
    @State private var wheelDate = Date()
    private var needsWheel: Bool { availableWidth < 7 * 44 || typeSize.isAccessibilitySize }
    private var wheelStart: Date {
        if allowPast { return .distantPast }
        return min(start, selected.map { DayBoundary.date($0) } ?? start)
    }
    private var full: Bool { expanded || more }
    private var cal: Calendar { DayBoundary.calendar }
    private var weekday: Int { app.prefs.calendarFirstWeekday == 1 ? 1 : 2 }
    private var start: Date { DayBoundary.date(app.day.start) }
    private func weekStart(_ date: Date) -> Int64 {
        let wd = cal.component(.weekday, from: date)
        return DayBoundary(date).adding(-((wd + 7 - weekday) % 7))
    }
    private var days: [String] {
        let labels = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]
        return (0..<7).map { labels[($0 + weekday - 1) % 7] }
    }
    private func month(_ d: Date) -> String {
        let c = cal.dateComponents([.month, .year], from: d)
        return String(c.year!) + " 年 " + String(c.month!) + " 月"
    }
    private var caption: String {
        let end = month(DayBoundary.date(weekStart(start) + 20 * DayBoundary.dayLength))
        let a = month(start)
        return a == end ? a : a + " – " + end
    }
    var body: some View {
        VStack(spacing: 0) {
            if needsWheel || wheel {
                Button {
                    wheelDate = selected.map { DayBoundary.date($0) } ?? start
                    wheel.toggle()
                } label: {
                    Label(wheel ? "返回日历" : "用滚轮选择日期", systemImage: wheel ? "calendar" : "calendar.badge.clock")
                        .cx(14, .medium).frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
                }.foregroundStyle(Color.action).cxID("date.wheel")
            }
            if wheel {
                DatePicker("选择日期", selection: $wheelDate, in: wheelStart..., displayedComponents: [.date])
                    .datePickerStyle(.wheel).labelsHidden().frame(maxWidth: .infinity)
                Button("使用这个日期") { choose(DayBoundary(wheelDate).start) }
                    .cx(15, .semibold).frame(maxWidth: .infinity, minHeight: 44)
                    .foregroundStyle(Color.action).cxID("date.wheel.apply")
            } else {
                monthContent
            }
        }.background {
            GeometryReader { proxy in
                Color.clear.onChange(of: proxy.size.width, initial: true) { _, value in availableWidth = value }
            }
        }.padding(.bottom, 6)
    }
    @ViewBuilder private var monthContent: some View {
            if !full {
                HStack(spacing: 7) {
                    Text(caption).cx(13, .semibold).foregroundStyle(Color.deep).lineLimit(1).minimumScaleFactor(
                        0.77)
                    Spacer(minLength: 1)
                    TextLink("更多日期") { more = true }.cxID("schedule.expand")
                }.padding(.leading, 8).padding(.trailing, 4).frame(minHeight: 46)
            }
            HStack(spacing: 0) {
                ForEach(days, id: \.self) { name in
                    Text(name).cx(12).foregroundStyle(Color.fog).frame(maxWidth: .infinity)
                }
            }.frame(minHeight: 26)
            if full {
                calendar
            } else {
                datedRows(weekStart(start), count: 3, from: nil, until: nil)
            }
    }
    private var calendar: some View {
        let anchor = cal.dateInterval(of: .month, for: start)?.start ?? start
        let shown = selected.map { DayBoundary.date($0) } ?? start
        let delta = cal.dateComponents([.month], from: anchor, to: shown).month ?? 0
        let offset = min(900, max(-900, delta))
        return ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach((min(-24, offset - 2) + firstMonth)..<(max(25, offset + 2) + firstMonth), id: \.self) {
                        m in
                        if let date = cal.date(byAdding: .month, value: m, to: anchor) {
                            monthBlock(date, current: m == 0 && offset == 0).id(m)
                        }
                    }
                    TextLink("继续两年") {
                        firstMonth += 24
                        scroll.scrollTo(firstMonth, anchor: .top)
                    }
                }
            }.frame(height: expanded ? 392 : 310)
                .onAppear { scroll.scrollTo(offset, anchor: .top) }
        }
    }
    @ViewBuilder private func monthBlock(_ date: Date, current: Bool) -> some View {
        let monthStart = DayBoundary(date).start
        let next = DayBoundary(cal.date(byAdding: .month, value: 1, to: date) ?? date).start
        let first =
            current && firstMonth == 0 && (selected ?? app.day.start) >= weekStart(start)
            ? weekStart(start) : weekStart(date)
        let count = max(1, Int((next - first) / DayBoundary.dayLength + 6) / 7)
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text(month(date)).cx(13, .semibold).foregroundStyle(Color.deep)
                Rectangle().fill(Color.hair).frame(height: 0.5)
            }.padding(.horizontal, 6).frame(height: 38)
            datedRows(first, count: count, from: monthStart, until: next)
        }
    }
    @ViewBuilder private func datedRows(_ base: Int64, count: Int, from: Int64?, until: Int64?) -> some View {
        ForEach(0..<count, id: \.self) { week in
            HStack(spacing: 0) {
                ForEach(0..<7, id: \.self) { column in
                    let stamp = base + Int64(week * 7 + column) * DayBoundary.dayLength
                    if stamp < (from ?? Int64.min) || stamp >= (until ?? Int64.max) {
                        Color.clear.frame(maxWidth: .infinity, minHeight: 44, maxHeight: 44)
                    } else {
                        cell(stamp)
                    }
                }
            }
        }
    }
    private func cell(_ stamp: Int64) -> some View {
        let date = DayBoundary.date(stamp)
        let c = cal.dateComponents([.day, .month, .weekday], from: date)
        let on = DayBoundary(date).contains(selected)
        let disabled = !allowPast && stamp < app.day.start && !on
        let weekend = c.weekday == 1 || c.weekday == 7
        let tint: Color =
            on ? .btnStrongFg : disabled ? Color.muted : app.day.contains(stamp) ? Color.action
            : weekend ? Color.ink.opacity(0.76) : Color.ink
        return Button {
            choose(stamp)
        } label: {
            VStack(spacing: 0) {
                if c.day == 1 && !full { Text("\(c.month!)月").cx(9, .medium).foregroundStyle(tint) }
                Text("\(c.day!)").cx(16, on ? .semibold : .regular).foregroundStyle(tint).monospacedDigit()
            }.frame(minWidth: 36, minHeight: 36)
                .background {
                    if on { Circle().fill(Color.btnStrongBg) }
                }
                .overlay {
                    if !on && app.day.contains(stamp) { Circle().stroke(Color.sky.opacity(0.32), lineWidth: 1) }
                }
                .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
        }.disabled(disabled).accessibilityLabel(DayBoundary.display(stamp, full: true)).accessibilityAddTraits(
            on ? .isSelected : []
        )
        .cxID("date." + DayBoundary.iso(date))
    }
}
struct ScheduleBoard: View {
    @Environment(AppStore.self) private var app
    @State private var time: TaskTiming
    @State private var alertOpen = false
    var dismiss: () -> Void
    var apply: (TaskTiming) -> Void
    init(item: TodoItem?, dismiss: @escaping () -> Void, apply: @escaping (TaskTiming) -> Void) {
        _time = State(initialValue: TaskTiming(item))
        self.dismiss = dismiss
        self.apply = apply
    }
    private func pick(_ stamp: Int64?, someday: Bool = false) {
        time.choose(stamp, someday: someday)
        if !alertOpen || stamp == nil { apply(time) }
    }
    var body: some View {
        Floating("时间", icon: "date", dismiss: {
            // An in-card reminder is still part of the editable draft. Quick actions
            // and bulk changes must not be committed by an incidental dismissal.
            if app.taskDraft != nil && time.changedAlert { apply(time) }
            else { dismiss() }
        }) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    quick(.today, "star13", .solar)
                    quick(.evening, "moon19", Color.auxiliary)
                }.padding(.top, 8)
                DateGrid(selected: time.start, expanded: false) { pick($0) }.thinLine()
                Choice("某天", icon: "someday19", color: Color.auxiliary, hint: "移除排期与提醒", checked: time.someday) {
                    pick(nil, someday: true)
                }.cxID("schedule.someday")
                Choice(
                    time.alert.map { DayBoundary.display($0, clock: true) } ?? "添加提醒",
                    icon: time.alert == nil ? "plus" : "bell19"
                ) {
                    alertOpen.toggle()
                    if alertOpen {
                        if time.start == nil { time.choose(app.day.start) }
                        if time.alert == nil {
                            time.alert = max(
                                DayBoundary.timestamp(app.now) + 3_600_000,
                                (time.start ?? app.day.start) + 9 * 3_600_000)
                        }
                        time.changedAlert = true
                    }
                }.cxID("schedule.reminder")
                if alertOpen {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            DatePicker(
                                "提醒", selection: $time.alert.day(default: app.now),
                                displayedComponents: [.date, .hourAndMinute]
                            )
                            .labelsHidden().datePickerStyle(.compact)
                            Spacer(minLength: 4)
                            Button("移除提醒") {
                                time.changedAlert = true
                                time.alert = nil
                                apply(time)
                            }.cx(13, .medium).foregroundStyle(Color.danger).hitArea()
                        }
                        if !app.prefs.alerts {
                            Text("提醒时间会保留，系统通知可在设置中开启。").cx(12).foregroundStyle(Color.muted)
                        }
                    }
                    .padding(.horizontal, 12).padding(.vertical, 10)
                    .background(Color.surfaceSoft, in: RoundedRectangle(cornerRadius: CXRadius.field, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: CXRadius.field, style: .continuous)
                            .stroke(Color.hair, lineWidth: 0.7)
                    }
                }
            }
        } footer: {
            if alertOpen && app.taskDraft == nil {
                PanelButton("完成") { apply(time) }
            } else {
                PanelButton("清除计划时间", danger: true) { pick(nil) }.cxID("schedule.clear")
            }
        }
    }
    func quick(_ option: Schedule, _ icon: String, _ tint: Color) -> some View {
        let stamp = option.start(in: app.day)
        let checked =
            option == .today
            ? app.day.contains(time.start) && !app.day.isEvening(time.start)
            : app.day.isEvening(time.start)
        return Button {
            pick(stamp)
        } label: {
            HStack(spacing: 6) {
                Mark(icon, 20, tint)
                Text(option.rawValue).cx(15, checked ? .semibold : .regular).foregroundStyle(
                    checked ? Color.sky : Color.ink)
                if checked { Mark("check", 14) }
            }.frame(maxWidth: .infinity, minHeight: 46)
                .background(
                    checked ? Color.surfaceTint : Color.surfaceControl,
                    in: RoundedRectangle(cornerRadius: CXRadius.field, style: .continuous)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: CXRadius.field, style: .continuous).stroke(
                        checked ? Color.sky.opacity(0.30) : Color.clear, lineWidth: 1)
                }
        }.cxID(option == .today ? "schedule.today" : "schedule.evening")
    }
}
struct DeadlineBoard: View {
    @Environment(AppStore.self) private var app
    var current: Int64?
    var dismiss: () -> Void
    var apply: (Int64?) -> Void
    @State private var specifyTime = false
    @State private var time = Date()
    var body: some View {
        Floating("截止日期", icon: "flag13", dismiss: dismiss) {
            DateGrid(selected: current, expanded: true, allowPast: true) { day in
                if specifyTime {
                    let offset = DayBoundary.timestamp(time) - DayBoundary(time).start
                    apply(day + offset)
                } else {
                    apply(day)
                }
            }
            HStack {
                Toggle("指定时刻", isOn: $specifyTime).cx(14).tint(.sky)
                if specifyTime {
                    DatePicker("截止时刻", selection: $time, displayedComponents: .hourAndMinute).labelsHidden()
                }
            }.padding(.horizontal, 7).frame(minHeight: 45)
        } footer: {
            PanelButton("清除截止日期", danger: true) { apply(nil) }.cxID("deadline.clear")
        }
        .onAppear {
            if let current {
                time = DayBoundary.date(current)
                specifyTime = current != DayBoundary(time).start
            } else {
                time = DayBoundary.date(app.day.eveningStart)
            }
        }
    }
}
