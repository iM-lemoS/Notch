import AppKit
import Combine
import EventKit
import SwiftUI

struct AgendaEvent: Identifiable, Equatable {
    var id: String           // the same event on another day has another id
    var title: String
    var start: Date
    var end: Date
    var allDay = false
    var color: NSColor = .systemBlue
    var calendar = ""
    var link: URL?           // video call
    var item = ""            // to open it in Calendar

    func isOver(at date: Date) -> Bool { end <= date }
}

struct AgendaCalendar: Identifiable, Equatable {
    var id: String, name: String, account: String, color: NSColor
}

/// What the closed notch says about the events that are about to start.
struct AgendaAlert: Equatable {
    var events: [AgendaEvent] // all start at the same time
    var named: Bool           // there is room for the name only for a moment
    var urgent: Bool          // last minute, or already started
    var start: Date { events[0].start }
}

/// The user's calendars, from the macOS Calendar. Only reads.
final class Agenda: ObservableObject {
    enum Access { case unknown, denied, allowed }

    /// Where events come from. Replaced in tests.
    struct Source {
        var access: () -> Access
        var request: (@escaping () -> Void) -> Void
        var calendars: () -> [AgendaCalendar]
        /// Called outside the main thread, as it can take a while.
        var events: (DateInterval) -> [AgendaEvent]
        var reset: () -> Void
    }

    @Published private(set) var access: Access
    @Published private(set) var calendars: [AgendaCalendar] = []
    /// By the start of each day.
    @Published private(set) var days: [Date: [AgendaEvent]] = [:]
    @Published private(set) var alert: AgendaAlert?
    var needsAccess: () -> Void = {}

    /// Only looks: never makes macOS ask.
    static var systemAccess: Access {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: .allowed
        case .notDetermined: .unknown
        default: .denied // also "add only", which does not let Notch read
        }
    }

    private let source: Source
    private let settings: Settings
    private let now: () -> Date
    private let queue = DispatchQueue(label: "local.notch.agenda", qos: .userInitiated)
    private var months: [Date] = []          // on screen, or seen a moment ago
    private var upcoming: [AgendaEvent] = [] // next hours, for the alerts
    private var dismissed: Set<String> = []
    private var joined: String?
    private var timer: Timer?
    private var generation = 0
    private var observers: [Any] = []
    private var pending = false

    init(settings: Settings, source: Source = .system, now: @escaping () -> Date = Date.init) {
        self.settings = settings
        self.source = source
        self.now = now
        access = source.access()
    }

    func start() {
        let center = NotificationCenter.default
        for name in [Notification.Name.EKEventStoreChanged, .NSCalendarDayChanged, .NSSystemTimeZoneDidChange, NSLocale.currentLocaleDidChangeNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.changed() })
        }
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.changed()
        })
        let options = settings.$prefs.map { [AnyHashable($0.showCalendar), $0.hiddenCalendars, $0.eventMinutes, $0.onlyCalls, $0.weekStart] }.removeDuplicates()
        observers.append(options.dropFirst().receive(on: DispatchQueue.main).sink { [weak self] _ in self?.reload() })
        reload()
    }

    /// macOS sends several of these in a row while it syncs.
    private func changed() {
        guard !pending else { return }
        pending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            self?.pending = false
            self?.reload()
        }
    }

    // MARK: Access

    /// From the button in the panel. macOS asks only once; after a no, the guide shows where to change it.
    func ask() {
        updateAccess()
        switch access {
        case .allowed: break
        case .denied: needsAccess()
        case .unknown: source.request { [weak self] in DispatchQueue.main.async { self?.updateAccess() } }
        }
    }

    func updateAccess() {
        let new = source.access()
        guard new != access else { return }
        access = new
        source.reset() // what was read without permission was empty
        reload()
    }

    // MARK: Reading

    func show(_ month: Date) {
        guard !months.contains(month) else { return }
        months = Array((months + [month]).suffix(3))
        reload()
    }

    func events(on day: Date) -> [AgendaEvent] { days[day] ?? [] }

    func reload() {
        generation += 1
        guard settings.prefs.showCalendar, access == .allowed else {
            if !days.isEmpty { days = [:] }
            if !calendars.isEmpty { calendars = [] }
            upcoming = []
            return refreshAlert()
        }
        let current = generation, date = now(), hidden = Set(settings.prefs.hiddenCalendars), months = months, source = source
        queue.async { [weak self] in
            let calendars = source.calendars()
            func read(_ interval: DateInterval) -> [AgendaEvent] {
                source.events(interval).filter { !hidden.contains($0.calendar) }.sorted {
                    ($0.allDay ? 0 : 1, $0.start, $0.title, $0.id) < ($1.allDay ? 0 : 1, $1.start, $1.title, $1.id)
                }
            }
            var days: [Date: [AgendaEvent]] = [:]
            for month in months {
                let grid = MonthGrid(month: month), interval = grid.interval
                let events = read(interval)
                for day in grid.days {
                    let next = grid.calendar.date(byAdding: .day, value: 1, to: day) ?? day.addingTimeInterval(86400)
                    // An event that ends at midnight is not on the next day; one with no duration is on its own.
                    let own = events.filter { $0.start < next && ($0.end > day || $0.start >= day) }
                    days[day] = own.isEmpty ? nil : own
                }
            }
            let upcoming = read(DateInterval(start: date.addingTimeInterval(-Agenda.lateTime), duration: Agenda.lookAhead + Agenda.lateTime * 2))
            DispatchQueue.main.async {
                guard let self, self.generation == current else { return }
                if calendars != self.calendars { self.calendars = calendars }
                if days != self.days { self.days = days }
                self.upcoming = upcoming
                self.refreshAlert()
            }
        }
    }

    // MARK: Alerts

    static let lateTime = 600.0, nameTime = 8.0
    private static let lookAhead = 6 * 3600.0

    /// The events to talk about now: the closest ones, and any others that start with them.
    static func alert(_ events: [AgendaEvent], at now: Date, minutes: Int, onlyCalls: Bool, dismissed: Set<String>) -> AgendaAlert? {
        guard minutes > 0 else { return nil }
        let near = events.filter { e in
            let left = e.start.timeIntervalSince(now)
            return !e.allDay && left <= Double(minutes) * 60 && left > -lateTime && !(left < 0 && e.isOver(at: now))
                && (!onlyCalls || e.link != nil) && !dismissed.contains(e.id)
        }
        guard let start = near.map(\.start).min(by: { abs($0.timeIntervalSince(now)) < abs($1.timeIntervalSince(now)) }) else { return nil }
        let left = start.timeIntervalSince(now)
        return AgendaAlert(events: near.filter { $0.start == start }, named: Double(minutes) * 60 - left < nameTime || abs(left) <= 60, urgent: left <= 60)
    }

    /// Next moment when the alert may change, so that nothing runs in between.
    static func nextChange(_ events: [AgendaEvent], after now: Date, minutes: Int) -> Date? {
        let lead = Double(minutes) * 60
        return events.filter { !$0.allDay }.flatMap { e in
            [-lead, nameTime - lead, -60, 0, 60, lateTime].map(e.start.addingTimeInterval) + [e.end]
        }.filter { $0 > now }.min()
    }

    private func refreshAlert() {
        timer?.invalidate()
        timer = nil
        let p = settings.prefs, date = now()
        let new = p.showCalendar ? Agenda.alert(upcoming, at: date, minutes: p.eventMinutes, onlyCalls: p.onlyCalls, dismissed: dismissed) : nil
        if new != alert { alert = new }
        guard p.showCalendar, access == .allowed else { return }
        let next = p.eventMinutes > 0 ? Agenda.nextChange(upcoming, after: date, minutes: p.eventMinutes) : nil
        // Events further away have not been read yet.
        let refill = date.addingTimeInterval(Agenda.lookAhead - Double(p.eventMinutes) * 60)
        let timer = Timer(fire: Date().addingTimeInterval(min(next ?? refill, refill).timeIntervalSince(date) + 0.05), interval: 0, repeats: false) { [weak self] _ in
            (next ?? refill) < refill ? self?.refreshAlert() : self?.reload()
        }
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func dismiss(_ event: AgendaEvent) {
        dismissed.insert(event.id)
        refreshAlert()
    }

    func join(_ event: AgendaEvent) {
        guard let link = event.link else { return }
        NSWorkspace.shared.open(link)
        joined = event.id
        dismiss(event)
    }

    /// The meeting a call most likely belongs to: the one joined from here, or the one with a video call that started closest to now.
    func ongoing(at date: Date) -> AgendaEvent? {
        let now = upcoming.filter { !$0.allDay && $0.link != nil && $0.start.addingTimeInterval(-Agenda.lateTime) <= date && $0.end > date }
        return now.first { $0.id == joined } ?? now.min { abs($0.start.timeIntervalSince(date)) < abs($1.start.timeIntervalSince(date)) }
    }

    func open(_ event: AgendaEvent) {
        let id = event.item.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        if !id.isEmpty, let url = URL(string: "ical://ekevent/\(id)?method=show&options=more"), NSWorkspace.shared.open(url) { return }
        if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.iCal") { NSWorkspace.shared.open(app) }
    }

    /// The name to show, unless the user hides names while sharing the screen.
    func title(_ event: AgendaEvent) -> String {
        settings.prefs.hideEventNames ? L("Evento", "Event") : event.title.isEmpty ? L("Sem título", "Untitled") : event.title
    }
}

extension Agenda.Source {
    static var system: Agenda.Source {
        let store = EKEventStore()
        return Agenda.Source(
            access: { Agenda.systemAccess },
            request: { done in store.requestFullAccessToEvents { _, _ in done() } },
            calendars: {
                store.calendars(for: .event).map {
                    AgendaCalendar(id: $0.calendarIdentifier, name: $0.title, account: $0.source?.title ?? "", color: $0.color ?? .systemBlue)
                }.sorted { ($0.account.lowercased(), $0.name.lowercased(), $0.id) < ($1.account.lowercased(), $1.name.lowercased(), $1.id) }
            },
            events: { interval in
                store.events(matching: store.predicateForEvents(withStart: interval.start, end: interval.end, calendars: nil)).compactMap { event in
                    let refused = event.attendees?.contains { $0.isCurrentUser && $0.participantStatus == .declined } ?? false
                    guard event.status != .canceled, !refused, let start = event.startDate, let end = event.endDate else { return nil }
                    let item = event.eventIdentifier ?? event.calendarItemIdentifier
                    return AgendaEvent(id: "\(item) \(start.timeIntervalSince1970)", title: event.title ?? "", start: start, end: end,
                                       allDay: event.isAllDay, color: event.calendar?.color ?? .systemBlue, calendar: event.calendar?.calendarIdentifier ?? "",
                                       link: CallLink.find(in: [event.url?.absoluteString, event.location, event.notes]), item: item)
                }
            },
            reset: { store.reset() })
    }
}

/// Finds the video call of an event. Anyone can send an invitation, so only links to rooms
/// of these services are accepted, and never anything that is not https.
enum CallLink {
    static func find(in texts: [String?]) -> URL? {
        for text in texts.compactMap({ $0 }) {
            let range = NSRange(text.startIndex..., in: text)
            for match in pattern.matches(in: text, range: range) {
                guard let found = Range(match.range, in: text) else { continue }
                let link = text[found].replacingOccurrences(of: "&amp;", with: "&").trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!)]}*_"))
                if let url = URL(string: link), let room = room(url) { return room }
            }
        }
        return nil
    }

    private static let pattern = try! NSRegularExpression(pattern: #"https://[^\s<>"'\\]+"#, options: .caseInsensitive)

    static func room(_ url: URL, unwrap: Bool = true) -> URL? {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false), parts.scheme?.lowercased() == "https",
              parts.user == nil, parts.password == nil, parts.port == nil, let host = parts.host?.lowercased() else { return nil }
        func at(_ domain: String) -> Bool { host == domain || host.hasSuffix("." + domain) }
        // Outlook and Google hide the real link inside one of their own.
        if unwrap, at("safelinks.protection.outlook.com") || (host == "www.google.com" && parts.path == "/url") {
            let inside = parts.queryItems?.first { ["url", "q"].contains($0.name) }?.value
            return inside.flatMap(URL.init(string:)).flatMap { room($0, unwrap: false) }
        }
        let path = parts.path.lowercased()
        func starts(_ options: String...) -> Bool { options.contains { path.hasPrefix($0) && path.count > $0.count } }
        let ok = switch true {
        case host == "meet.google.com": path.range(of: "^/([a-z]{3}-[a-z]{4}-[a-z]{3}|lookup/.+)/?$", options: .regularExpression) != nil
        case at("zoom.us"), at("zoom.com"): starts("/j/", "/my/", "/w/", "/s/")
        case host == "teams.microsoft.com", host == "teams.live.com": starts("/l/meetup-join/", "/meet/")
        case at("webex.com"): starts("/meet/", "/join/", "/wbxmjs/joinservice/", "/m/") || path.hasSuffix("/j.php")
        default: false
        }
        return ok ? url : nil
    }
}
