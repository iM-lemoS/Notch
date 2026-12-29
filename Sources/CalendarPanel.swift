import SwiftUI

/// Six weeks around a month.
struct MonthGrid {
    let month: Date
    let days: [Date]
    let calendar: Calendar
    /// 1 is Sunday, 2 is Monday; 0 follows the Mac. Kept up to date by the settings.
    static var weekStart = 0

    private static func firstWeekday(_ mac: Calendar) -> Int {
        if weekStart > 0 { return weekStart }
        // Unless the user chose a day, macOS starts the week in Portugal on Sunday, unlike calendars there.
        let chosen = UserDefaults.standard.object(forKey: "AppleFirstWeekday") != nil
        return !chosen && Locale.current.region?.identifier == "PT" ? 2 : mac.firstWeekday
    }

    init(month: Date) {
        let mac = Calendar.current
        var calendar = mac
        calendar.locale = Language.locale
        calendar.firstWeekday = MonthGrid.firstWeekday(mac) // the language must not change these
        calendar.minimumDaysInFirstWeek = mac.minimumDaysInFirstWeek
        self.calendar = calendar
        self.month = calendar.dateInterval(of: .month, for: month)?.start ?? month
        let before = (calendar.component(.weekday, from: self.month) - calendar.firstWeekday + 7) % 7
        let first = self.month
        days = (0..<42).compactMap { calendar.date(byAdding: .day, value: $0 - before, to: first) }.map(calendar.startOfDay)
    }

    var interval: DateInterval {
        DateInterval(start: days[0], end: calendar.date(byAdding: .day, value: 1, to: days[41]) ?? days[41])
    }
    var weekdays: [String] {
        let names = calendar.veryShortStandaloneWeekdaySymbols
        return (0..<7).map { names[(calendar.firstWeekday - 1 + $0) % 7].uppercased() }
    }
    func moved(by months: Int) -> Date { calendar.date(byAdding: .month, value: months, to: month) ?? month }
    func contains(_ day: Date) -> Bool { calendar.isDate(day, equalTo: month, toGranularity: .month) }

    static func text(_ date: Date, _ format: String) -> String {
        let f = DateFormatter()
        f.locale = Language.locale
        f.dateFormat = format
        let text = f.string(from: date)
        return text.prefix(1).uppercased() + text.dropFirst()
    }
    static func time(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Language.locale
        f.dateStyle = .none
        f.timeStyle = .short
        return f.string(from: date)
    }
}

/// The month on the left; the events of the chosen day on the right.
struct CalendarPanel: View {
    static let cell: CGFloat = 24
    @ObservedObject var agenda: Agenda
    @ObservedObject var state: NotchState
    var prefs: Prefs
    var tint: Color

    var body: some View {
        let grid = MonthGrid(month: state.month)
        HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 2) {
                title(grid)
                month(grid)
            }
            .fixedSize()
            .contentShape(Rectangle())
            .onHover { state.overMonth = $0 }
            Rectangle().fill(.white.opacity(0.1)).frame(width: 1)
            VStack(alignment: .leading, spacing: 6) {
                Text(MonthGrid.text(state.day, "EEEE, d")).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                    .lineLimit(1).frame(height: 24)
                if agenda.access == .allowed { list } else { invitation }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .onAppear { agenda.show(grid.month) }
        .onChange(of: state.month) { agenda.show(MonthGrid(month: state.month).month) }
        .onDisappear { state.overMonth = false }
    }

    // MARK: Month

    private func title(_ grid: MonthGrid) -> some View {
        HStack(spacing: 0) {
            Text(MonthGrid.text(grid.month, "LLLL yyyy")).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                .lineLimit(1).minimumScaleFactor(0.8).padding(.leading, 4)
            Spacer(minLength: 2)
            if !grid.contains(Date()) || !grid.calendar.isDateInToday(state.day) {
                Button(action: state.showToday) {
                    Text(L("Hoje", "Today")).font(.system(size: 10, weight: .semibold)).foregroundStyle(tint).fixedSize()
                        .padding(.horizontal, 4).frame(height: 20).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            ControlButton(symbol: "chevron.left", label: L("Mês anterior", "Previous month"), size: 9, side: 20, dim: true) { state.month = grid.moved(by: -1) }
            ControlButton(symbol: "chevron.right", label: L("Mês seguinte", "Next month"), size: 9, side: 20, dim: true) { state.month = grid.moved(by: 1) }
        }
        .frame(width: CalendarPanel.cell * 7 + (prefs.weekNumbers ? 20 : 0), height: 24)
    }

    private func month(_ grid: MonthGrid) -> some View {
        Grid(horizontalSpacing: 0, verticalSpacing: 0) {
            GridRow {
                if prefs.weekNumbers { Color.clear.frame(width: 20, height: 1) }
                ForEach(Array(grid.weekdays.enumerated()), id: \.offset) { Text($1).frame(width: CalendarPanel.cell, height: 16) }
            }
            .font(.system(size: 9, weight: .semibold)).foregroundStyle(.white.opacity(0.4)).accessibilityHidden(true)
            ForEach(0..<6, id: \.self) { week in
                GridRow {
                    if prefs.weekNumbers {
                        Text("\(grid.calendar.component(.weekOfYear, from: grid.days[week * 7]))").font(.system(size: 9).monospacedDigit())
                            .foregroundStyle(.white.opacity(0.3)).frame(width: 20)
                    }
                    ForEach(grid.days[week * 7..<week * 7 + 7], id: \.self) { day in
                        DayCell(number: grid.calendar.component(.day, from: day), events: agenda.events(on: day), label: MonthGrid.text(day, "d MMMM"),
                                inMonth: grid.contains(day), today: grid.calendar.isDateInToday(day), selected: day == state.day, tint: tint) {
                            state.day = day
                            if !grid.contains(day) { state.month = MonthGrid(month: day).month }
                        }
                    }
                }
            }
        }
    }

    // MARK: Day

    private var invitation: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(action: agenda.ask) {
                Text(L("Mostrar os meus eventos", "Show my events")).font(.system(size: 11, weight: .semibold)).foregroundStyle(.black)
                    .padding(.horizontal, 12).frame(height: 26).background(Capsule().fill(tint)).contentShape(Capsule())
            }
            .buttonStyle(.plain)
            Text(L("O macOS vai pedir acesso total aos calendários, porque não tem uma opção só de leitura. O Notch só lê os eventos.",
                   "macOS will ask for full access to your calendars, as it has no read-only option. Notch only reads the events."))
                .font(.system(size: 10)).foregroundStyle(.white.opacity(0.5)).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 4)
    }

    @ViewBuilder private var list: some View {
        let events = agenda.events(on: state.day)
        if events.isEmpty {
            Text(L("Sem eventos", "No events")).font(.system(size: 11)).foregroundStyle(.white.opacity(0.45)).padding(.top, 4)
        } else {
            TimelineView(.everyMinute) { context in
                let now = Date() // the date of the entry may be from the minute before
                ScrollViewReader { scroll in
                    ScrollView(showsIndicators: false) {
                        VStack(spacing: 4) {
                            ForEach(events) { event in
                                EventRow(event: event, agenda: agenda, day: state.day, now: max(now, context.date), tint: tint).id(event.id)
                            }
                        }
                    }
                    .onAppear {
                        // Past the all-day ones and what is already over.
                        if let next = events.first(where: { !$0.allDay && !$0.isOver(at: now) }), next.id != events.first?.id { scroll.scrollTo(next.id, anchor: .top) }
                    }
                }
                .id(state.day)
            }
        }
    }
}

private struct DayCell: View {
    var number: Int
    var events: [AgendaEvent]
    var label: String
    var inMonth: Bool
    var today: Bool
    var selected: Bool
    var tint: Color
    var action: () -> Void
    @LocalState private var hover = false

    /// Up to three, one for each calendar.
    private var dots: [NSColor] {
        var seen: Set<String> = []
        return Array(events.filter { seen.insert($0.calendar).inserted }.prefix(3).map(\.color))
    }

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().fill(today ? tint : .white.opacity(selected ? 0.2 : hover ? 0.1 : 0)).padding(1)
                if today, selected { Circle().stroke(.white.opacity(0.9), lineWidth: 1.5).padding(1) }
                Text("\(number)").font(.system(size: 11, weight: today || selected ? .bold : .medium).monospacedDigit())
                    .foregroundStyle(today ? .black : .white.opacity(inMonth ? 0.9 : 0.3))
                    .offset(y: dots.isEmpty ? 0 : -1.5)
                HStack(spacing: 1.5) {
                    ForEach(Array(dots.enumerated()), id: \.offset) { Circle().fill(today ? .black.opacity(0.7) : Color(nsColor: $1)).frame(width: 3, height: 3) }
                }
                .opacity(inMonth ? 1 : 0.4)
                .frame(maxHeight: .infinity, alignment: .bottom).padding(.bottom, 3.5)
            }
            .frame(width: CalendarPanel.cell, height: CalendarPanel.cell).contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hover = $0 }
        .accessibilityLabel(label + (events.isEmpty ? "" : events.count == 1 ? L(", 1 evento", ", 1 event") : L(", \(events.count) eventos", ", \(events.count) events")))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct EventRow: View {
    var event: AgendaEvent
    @ObservedObject var agenda: Agenda
    var day: Date
    var now: Date
    var tint: Color
    @LocalState private var hover = false

    var body: some View {
        let alerted = agenda.alert?.events.contains { $0.id == event.id } == true
        HStack(spacing: 6) {
            Button { agenda.open(event) } label: {
                HStack(spacing: 7) {
                    Capsule().fill(Color(nsColor: event.color)).frame(width: 3)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(agenda.title(event)).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
                        if !event.allDay {
                            Text(alerted ? Agenda.longCountdown(event.start, now) : hours).font(.system(size: 10).monospacedDigit())
                                .foregroundStyle(alerted ? tint : .white.opacity(0.55))
                        }
                    }
                    .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 5).contentShape(Rectangle())
            }
            .buttonStyle(.plain).help(L("Abrir no Calendário", "Open in Calendar"))
            if event.link != nil, !event.isOver(at: now) {
                Button { agenda.join(event) } label: {
                    Text(L("Entrar", "Join")).font(.system(size: 10, weight: .bold)).foregroundStyle(alerted ? .black : .white).fixedSize()
                        .padding(.horizontal, 9).frame(height: 20).background(Capsule().fill(alerted ? tint : .white.opacity(0.16))).contentShape(Capsule())
                }
                .buttonStyle(.plain).help(L("Entrar na videochamada", "Join the video call"))
            }
            if alerted {
                ControlButton(symbol: "xmark", label: L("Dispensar o aviso", "Dismiss the alert"), size: 8, side: 18, dim: true) { agenda.dismiss(event) }
            }
        }
        .padding(.horizontal, 6).frame(height: event.allDay ? 26 : 36)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(alerted ? tint.opacity(0.18) : .white.opacity(hover ? 0.13 : 0.07)))
        .opacity(event.isOver(at: now) ? 0.5 : 1)
        .onHover { hover = $0 }
    }

    /// An event of several days only shows the times that belong to this one.
    private var hours: String {
        let next = Calendar.current.date(byAdding: .day, value: 1, to: day) ?? day
        let start = event.start >= day ? MonthGrid.time(event.start) : nil, end = event.end <= next ? MonthGrid.time(event.end) : nil
        switch (start, end) {
        case let (start?, end?): return event.start == event.end ? start : "\(start) – \(end)"
        case let (start?, nil): return L("a partir das \(start)", "from \(start)")
        case let (nil, end?): return L("até às \(end)", "until \(end)")
        case (nil, nil): return L("Todo o dia", "All day")
        }
    }
}

extension Agenda {
    /// For the closed notch.
    static func countdown(_ start: Date, _ now: Date) -> String {
        let left = start.timeIntervalSince(now)
        if left > 0 { return "\(Int((left / 60).rounded(.up))) min" }
        return left > -60 ? L("agora", "now") : L("há \(Int(-left / 60)) min", "\(Int(-left / 60)) min ago")
    }

    static func longCountdown(_ start: Date, _ now: Date) -> String {
        let left = start.timeIntervalSince(now), text = countdown(start, now)
        return left > 0 ? L("Daqui a \(text)", "In \(text)") : left > -60 ? L("Está a começar", "Starting now") : L("Começou \(text)", "Started \(text)")
    }
}

/// Settings page.
struct CalendarSettings: View {
    @ObservedObject var settings: Settings
    @ObservedObject var agenda: Agenda

    var body: some View {
        Form {
            Section {
                Toggle(L("Separador de calendário", "Calendar tab"), isOn: $settings.prefs.showCalendar)
                if settings.prefs.showCalendar {
                    Picker(L("A semana começa", "Week starts on"), selection: $settings.prefs.weekStart) {
                        Text(L("Automático", "Automatic")).tag(0)
                        Text(L("À segunda-feira", "Monday")).tag(2)
                        Text(L("Ao domingo", "Sunday")).tag(1)
                    }
                    Toggle(L("Números das semanas", "Week numbers"), isOn: $settings.prefs.weekNumbers)
                }
            }
            if settings.prefs.showCalendar {
                if agenda.access == .allowed {
                    alerts
                    Section {
                        ForEach(agenda.calendars) { calendar in
                            Toggle(isOn: shown(calendar.id)) {
                                HStack(spacing: 8) {
                                    Circle().fill(Color(nsColor: calendar.color)).frame(width: 10, height: 10)
                                    Text(calendar.name).lineLimit(1)
                                    Text(calendar.account).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                        }
                    } header: { Text(L("Calendários", "Calendars")) } footer: {
                        Text(L("Falta algum? Adiciona a conta em Definições do Sistema → Contas de Internet.", "Missing one? Add its account in System Settings → Internet Accounts."))
                    }
                } else {
                    Section {
                        Button(L("Mostrar os meus eventos", "Show my events"), action: agenda.ask)
                    } footer: {
                        Text(L("O macOS vai pedir acesso total aos calendários, porque não tem uma opção só de leitura. O Notch só lê os eventos.",
                               "macOS will ask for full access to your calendars, as it has no read-only option. Notch only reads the events."))
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear(perform: agenda.updateAccess)
    }

    private var alerts: some View {
        Section(L("Avisos", "Alerts")) {
            Picker(L("Avisar antes de um evento", "Alert before an event"), selection: $settings.prefs.eventMinutes) {
                ForEach(Prefs.eventOptions, id: \.self) { Text($0 == 0 ? L("Não avisar", "Never") : L("\($0) minutos", "\($0) minutes")).tag($0) }
            }
            if settings.prefs.eventMinutes > 0 {
                Toggle(L("Só dos eventos com videochamada", "Only events with a video call"), isOn: $settings.prefs.onlyCalls)
            }
            Toggle(L("Esconder os nomes dos eventos", "Hide event names"), isOn: $settings.prefs.hideEventNames)
        }
    }

    private func shown(_ id: String) -> Binding<Bool> {
        Binding(get: { !settings.prefs.hiddenCalendars.contains(id) }, set: { on in
            settings.prefs.hiddenCalendars.removeAll { $0 == id }
            if !on { settings.prefs.hiddenCalendars.append(id) }
        })
    }
}
