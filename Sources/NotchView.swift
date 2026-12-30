import AppKit
import SwiftUI

// In SDK 27 `@State` is a macro that only ships with full Xcode; the alias uses the
// property wrapper directly, so the Command Line Tools are enough to build.
typealias LocalState = SwiftUI.State

enum Tab: String, CaseIterable {
    case music, calendar, shelf, tools
    case sources // inside Music, without a button of its own in the header
    var symbol: String { switch self { case .music, .sources: "music.note"; case .calendar: "calendar"; case .shelf: "tray.full.fill"; case .tools: "slider.horizontal.3" } }
    var label: String { switch self { case .music, .sources: L("Música", "Music"); case .calendar: L("Calendário", "Calendar"); case .shelf: L("Ficheiros", "Files"); case .tools: L("Ferramentas", "Tools") } }
}

/// What there is to show in the closed notch.
struct Live: Equatable {
    var music = false
    var timer = false
    var notice: Notice?
    var event: AgendaAlert?
    var call: Microphone.Call?
    var arrival: Arrivals.News?
    var strip = Arrivals.Strip.none // above the shelf, in the open panel
    var others = 0 // other apps playing at the same time, shown next to the cover
    var rows = 0   // the same, in the open panel
    /// Text on the right (countdown or notice), which needs more room than the bars.
    var wide: Bool { top != .none }
    /// Only one thing at a time: the most urgent.
    enum Top { case call, notice, arrival, event, timer, none }
    var top: Top {
        if call?.muted == true { return .call }
        return notice != nil ? .notice : arrival != nil ? .arrival : event != nil ? .event : call != nil ? .call : timer ? .timer : .none
    }
    /// The name of an event about to start, which has nowhere else to go on a display with a notch.
    var named: Bool { top == .event && event?.named == true }
}

/// Everything the app knows, shared by the notches on all displays.
final class Hub {
    let settings: Settings
    let media = Media()
    let shelf: Shelf
    let countdown = Countdown()
    let awake = Awake()
    let battery = Battery()
    let audio = Audio()
    let notices = Notices()
    let mixer: Mixer
    let agenda: Agenda
    let microphone: Microphone
    let prompter: Prompter
    let arrivals: Arrivals
    let files: FileActions
    let guide: Guide
    let windows: Windows
    var openSettings: () -> Void = {}

    init(defaults: UserDefaults = .standard, events: Agenda.Source = .system, microphones: Microphone.Devices = .system, system: WindowSystem = .system, now: @escaping () -> Date = Date.init) {
        settings = Settings(defaults: defaults)
        agenda = Agenda(settings: settings, source: events, now: now)
        microphone = Microphone(settings: settings, defaults: defaults, devices: microphones, now: now)
        prompter = Prompter(settings: settings, defaults: defaults, now: now)
        shelf = Shelf(defaults: defaults)
        arrivals = Arrivals(settings: settings, now: now)
        mixer = Mixer(media: media, settings: settings)
        guide = Guide(settings: settings)
        files = FileActions(settings: settings, shelf: shelf, arrivals: arrivals, notices: notices)
        windows = Windows(settings: settings, system: system)
        windows.needsAccess = { [guide] in guide.start(.windows) }
        agenda.needsAccess = { [guide] in guide.start(.calendar) }
        arrivals.needsAccess = { [guide, arrivals] in guide.start(.folders(arrivals.denied)) }
        guide.done = { [agenda, arrivals, windows] need in
            switch need {
            case .calendar: agenda.updateAccess()
            case .folders: arrivals.retry()
            case .windows: windows.accessGranted()
            default: break
            }
        }
        mixer.microphones = { [microphone] in microphone.received($0) }
        microphone.began = { [settings, mixer] in if settings.prefs.pauseOnCall { mixer.pauseAll(except: $0) } }
        mixer.needs = { [guide] in guide.start($0, after: $1) }
        mixer.outputLost = { [notices] source, output in
            notices.show(Notice(symbol: "speaker.slash.fill", title: output.name, value: L("\(source.name) em pausa", "\(source.name) paused"), warning: true), for: 5)
        }
    }

    var live: Live {
        let p = settings.prefs
        let music = media.track.map { $0.playing || !p.hideWhenPaused } ?? false
        return Live(music: music, timer: countdown.active && p.compactTimer, notice: notices.current, event: agenda.alert, call: microphone.call,
                    arrival: arrivals.news, strip: arrivals.strip(p),
                    others: others(open: false).count, rows: others(open: true).count)
    }

    static let maxOthers = 2 // the rest are in the list of sources
    func others(open: Bool) -> [AudioSource] {
        guard settings.prefs.showSources, settings.prefs.showTogether, media.track != nil else { return [] }
        return Array(mixer.others(open: open, bundle: media.track?.bundle).prefix(Hub.maxOthers))
    }
}

/// Measurements of a display: with a physical notch, or with a simulated "pill".
struct Metrics: Equatable {
    var hasNotch: Bool
    var notchWidth: CGFloat
    var barHeight: CGFloat
    var tall = false // a display standing on its side

    /// Top strip of the panel, with the tabs and status on either side of the notch.
    var header: CGFloat { hasNotch ? barHeight : 30 }
    var contentTop: CGFloat { header + 8 }

    /// Space between the cover and the bars: the physical notch or the title.
    func gap(_ p: Prefs, _ live: Live) -> CGFloat {
        hasNotch ? notchWidth : p.compactTitle || live.wide ? p.pillTitleWidth : 12
    }
    func wing(_ p: Prefs, _ live: Live) -> CGFloat {
        live.named && hasNotch ? 142 : live.wide ? max(barHeight + 6, 56) : p.compactArtwork || p.compactBars ? barHeight + 6 + extra(p, live) : hasNotch ? 0 : 10
    }
    var compactCover: CGFloat { barHeight - 12 }
    /// Room for the icons of the other apps, next to the cover.
    private func extra(_ p: Prefs, _ live: Live) -> CGFloat {
        p.compactArtwork && live.music ? CGFloat(live.others) * (compactCover + 4) : 0
    }
    /// `rows`: other apps shown under the controls.
    func expandedSize(_ p: Prefs, rows: Int = 0, strip: CGFloat = 0, calendar: Bool = false, call: Bool = false) -> CGSize {
        let header = header + (call ? CallBar.height + 8 : 0)
        let width = max(p.panelWidth, notchWidth + (p.tabs.count > 3 ? 206 : 190))
        if calendar { return CGSize(width: max(width, p.weekNumbers ? 460 : 440), height: header + 220) }
        return CGSize(width: width, height: header + 168 - (p.showProgress ? 0 : 26) + CGFloat(rows) * 40 + strip)
    }
    /// The teleprompter: narrow, so that the eyes do not move from side to side.
    func promptSize(_ p: Prefs) -> CGSize {
        CGSize(width: max(p.promptWidth, notchWidth + 150), height: header + 8 + Prompter.lineHeight(p.promptSize) * Prompter.visible)
    }
    func picker(_ p: Prefs) -> PickerGrid { PickerGrid(layouts: WindowLayout.shown(p), metrics: self) }
    /// Size of the transparent window: the panel plus room for the shadow and bounce.
    func canvas(_ p: Prefs) -> CGSize {
        let size = expandedSize(p, rows: p.showSources && p.showTogether ? Hub.maxOthers : 0, call: p.callMode)
        let files = p.showShelf ? expandedSize(p, strip: Arrivals.Strip.recents.height, call: p.callMode) : .zero
        let month = p.showCalendar ? expandedSize(p, calendar: true, call: p.callMode) : .zero
        let prompt = promptSize(p), picker = p.windows ? picker(p).size : .zero
        return CGSize(width: max(size.width, month.width, prompt.width, picker.width) + 80, height: max(size.height, files.height, month.height, prompt.height, picker.height) + 50)
    }
}

final class NotchState: ObservableObject {
    @Published var expanded = false
    @Published var fullscreen = false
    @Published var prompting = false // the teleprompter takes the place of everything else
    @Published var arranging: OtherWindow? // a window is being dragged here, and the layouts take the place of everything else
    @Published var tab = Tab.music
    @Published var catching = false // files are being dragged somewhere: ready to receive them
    @Published var dragging = false // files are being dragged here
    @Published var filesOver = false // files are over the window
    @Published var choosing: pid_t? // app whose output is being chosen
    @Published var month = MonthGrid(month: Date()).month // on screen in the calendar
    @Published var day = Calendar.current.startOfDay(for: Date())
    var overMonth = false // the pointer is over the month: swiping changes it
    @Published var metrics: Metrics
    init(metrics: Metrics) { self.metrics = metrics }

    func showToday() {
        day = Calendar.current.startOfDay(for: Date())
        month = MonthGrid(month: day).month
    }

    /// Where dragged files open the panel. It reaches below the notch so that they need not touch
    /// the top edge of the screen, where macOS opens Mission Control.
    func catchSize(_ live: Live, _ p: Prefs) -> CGSize {
        let size = compactSize(live, p)
        return CGSize(width: max(size.width, 220) + 180, height: size.height + 60)
    }

    func expandedSize(_ live: Live, _ p: Prefs) -> CGSize {
        prompting ? metrics.promptSize(p) : arranging != nil ? metrics.picker(p).size : metrics.expandedSize(p, rows: tab == .music ? live.rows : 0, strip: tab == .shelf ? live.strip.height : 0, calendar: tab == .calendar, call: live.call != nil)
    }

    func compactSize(_ live: Live, _ p: Prefs) -> CGSize {
        let full = CGSize(width: metrics.gap(p, live) + metrics.wing(p, live) * 2, height: metrics.barHeight)
        if metrics.hasNotch {
            return live.music || live.wide ? full : CGSize(width: metrics.notchWidth, height: metrics.barHeight)
        }
        let content = live.wide || (live.music && (p.compactArtwork || p.compactBars || p.compactTitle))
        return content && !(fullscreen && p.hideInFullscreen) ? full : .zero
    }
}

struct NotchShape: Shape {
    var ear: CGFloat
    var radius: CGFloat
    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(ear, radius) }
        set { ear = newValue.first; radius = newValue.second }
    }

    // The concave "ears" extend outside the rectangle, against the top of the screen.
    func path(in r: CGRect) -> Path {
        let rad = min(radius, r.height / 2, r.width / 2)
        let e = min(ear, r.height / 2)
        var p = Path()
        p.move(to: CGPoint(x: r.minX - e, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: r.minX, y: r.minY + e), control: CGPoint(x: r.minX, y: r.minY))
        p.addLine(to: CGPoint(x: r.minX, y: r.maxY - rad))
        p.addQuadCurve(to: CGPoint(x: r.minX + rad, y: r.maxY), control: CGPoint(x: r.minX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - rad, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.maxY - rad), control: CGPoint(x: r.maxX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY + e))
        p.addQuadCurve(to: CGPoint(x: r.maxX + e, y: r.minY), control: CGPoint(x: r.maxX, y: r.minY))
        p.closeSubpath()
        return p
    }
}

/// One hierarchy for both states: the cover and the bars travel between the notch and the
/// panel, while the rest has a fixed size and is revealed as the shape grows.
struct NotchView: View {
    let hub: Hub
    @ObservedObject var state: NotchState
    @ObservedObject private var media: Media
    @ObservedObject private var settings: Settings
    @ObservedObject private var countdown: Countdown
    @ObservedObject private var notices: Notices
    @ObservedObject private var mixer: Mixer
    @ObservedObject private var agenda: Agenda
    @ObservedObject private var microphone: Microphone
    @ObservedObject private var arrivals: Arrivals
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(hub: Hub, state: NotchState) {
        self.hub = hub
        self.state = state
        media = hub.media
        settings = hub.settings
        countdown = hub.countdown
        notices = hub.notices
        mixer = hub.mixer
        agenda = hub.agenda
        microphone = hub.microphone
        arrivals = hub.arrivals
    }

    private struct Phase: Equatable { var open: Bool; var size: CGSize; var tab: Tab; var choosing: Bool }

    var body: some View {
        let open = state.expanded
        let metrics = state.metrics
        let prefs = settings.prefs
        let live = hub.live
        let gap = metrics.gap(prefs, live), wing = metrics.wing(prefs, live)
        let panel = state.expandedSize(live, prefs)
        let compact = state.compactSize(live, prefs)
        let hidden = !open && compact.width == 0
        let tint = prefs.artworkTint ? media.tint : settings.tint
        // When hidden, the pill keeps its width and retracts above the screen.
        let size = open ? panel : hidden ? CGSize(width: gap + wing * 2, height: 0) : compact
        let shape = NotchShape(ear: open ? 10 : 5, radius: open ? prefs.cornerRadius : 10)
        let top = metrics.contentTop + (live.call == nil ? 0 : CallBar.height + 8)
        let onMusic = open && !state.prompting && state.arranging == nil && state.tab == .music && state.choosing == nil
        let compactMusic = !open && !hidden && live.music
        let glass = open && !state.prompting && prefs.background == .glass

        // Background and content are layers over a rectangle of the exact size, so nothing
        // inside can stop it from shrinking until it disappears.
        Color.clear
            .frame(width: size.width, height: size.height)
            .background {
                ZStack {
                    if glass { GlassBehind(shape: shape).transition(.opacity) }
                    shape.fill(.black.opacity(glass ? 0 : 1))
                        .shadow(color: .black.opacity(open && !glass ? 0.45 : 0), radius: open ? 14 : 0, y: open ? 5 : 0)
                }
            }
            .overlay {
                Backdrop(style: prefs.background, strength: prefs.backgroundStrength, tint: Color(nsColor: tint),
                         cover: media.track == nil ? nil : media.backdrop, coverID: media.coverID, header: metrics.header)
                    .opacity(open && !state.prompting ? 1 : 0)
                    .clipShape(shape)
                    .allowsHitTesting(false)
            }
            .overlay {
                Color.clear
                    .overlay(alignment: .top) {
                        if open, state.prompting {
                            PrompterView(prompter: hub.prompter, prefs: prefs, header: metrics.header, tint: Color(nsColor: tint))
                                .frame(width: panel.width, height: panel.height, alignment: .top)
                                .transition(.opacity)
                        } else if open, let window = state.arranging {
                            WindowPicker(windows: hub.windows, window: window, grid: metrics.picker(prefs), tint: Color(nsColor: tint), cascade: prefs.cascade && !reduceMotion, speed: prefs.speed)
                                .transition(.asymmetric(insertion: .identity, removal: .opacity.animation(.easeOut(duration: 0.1))))
                        } else if open {
                            Expanded(hub: hub, state: state, prefs: prefs, tint: tint, cascade: prefs.cascade && !reduceMotion)
                                .id(prefs.language)
                                .frame(width: panel.width, height: panel.height, alignment: .top)
                                .transition(.asymmetric(insertion: .identity,
                                                        removal: .opacity.animation(.easeOut(duration: 0.1))))
                        } else if !hidden {
                            CompactInfo(live: live, countdown: countdown, tint: Color(nsColor: tint),
                                        title: metrics.hasNotch ? nil : compactTitle(live, prefs), name: live.named && metrics.hasNotch ? eventName(live) : nil,
                                        file: live.arrival.flatMap { prefs.arriveIconOnly ? NSWorkspace.shared.icon(forFile: $0.url.path) : arrivals.thumbnails[$0.url] },
                                        showSymbol: [.notice, .call, .arrival].contains(live.top) || !live.music || !prefs.compactArtwork, gap: gap, wing: wing)
                                .frame(height: metrics.barHeight)
                                .transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.2).delay(0.14)),
                                                        removal: .opacity.animation(.easeOut(duration: 0.06))))
                        }
                    }
                    .clipShape(shape)
            }
            .overlay { if glass { GlassEdge(shape: shape).transition(.opacity) } }
            .overlay {
                if prefs.border {
                    shape.stroke(LinearGradient(colors: [.clear, Color(nsColor: tint).opacity(0.7)], startPoint: .top, endPoint: .bottom),
                                 lineWidth: 1)
                        .opacity(open ? 1 : 0).allowsHitTesting(false)
                }
            }
            .overlay(alignment: .topLeading) {
                if media.track != nil {
                    let side = open ? Expanded.artwork : metrics.compactCover
                    let start = live.wide ? (wing - side) / 2 : (wing - CGFloat(live.others) * (side + 4) - side) / 2
                    Button(action: media.openSource) { Artwork(image: media.artwork, id: media.coverID, side: side, shape: prefs.artworkShape) }
                        .buttonStyle(.plain).help(L("Abrir a app que está a tocar", "Open the app that is playing"))
                        .shadow(color: Color(nsColor: tint).opacity(onMusic && prefs.artworkGlow ? 0.75 : 0), radius: onMusic ? 14 : 0)
                        .offset(x: open ? Expanded.inset : start,
                                y: open ? top : hidden ? -metrics.barHeight : 6)
                        .opacity(onMusic || (compactMusic && prefs.compactArtwork && ![.notice, .call, .arrival].contains(live.top) && !(live.named && metrics.hasNotch)) ? 1 : 0)
                        .allowsHitTesting(onMusic)
                        .transition(.opacity)
                }
            }
            .overlay(alignment: .topLeading) {
                // The other apps that are playing, next to the cover.
                if compactMusic, prefs.compactArtwork, !live.wide {
                    let side = metrics.compactCover
                    HStack(spacing: 4) {
                        ForEach(hub.others(open: false)) { source in
                            Image(nsImage: source.app.icon ?? NSImage()).resizable().frame(width: side, height: side)
                                .transition(.opacity)
                        }
                    }
                    .offset(x: (wing - CGFloat(live.others) * (side + 4) - side) / 2 + side + 4, y: 6)
                    .allowsHitTesting(false)
                    .transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.2).delay(0.14)),
                                            removal: .opacity.animation(.easeOut(duration: 0.06))))
                }
            }
            .overlay(alignment: .topTrailing) {
                if let track = media.track {
                    let bars = CGSize(width: 18, height: 15)
                    Bars(playing: track.playing, color: tint, style: prefs.barStyle)
                        .frame(width: bars.width, height: bars.height)
                        .offset(x: open ? -Expanded.inset - (prefs.sideVolume ? SideVolume.width + Expanded.sideGap : 0) : -(wing - bars.width) / 2,
                                y: open ? top + (Expanded.artwork - bars.height) / 2
                                    : hidden ? -metrics.barHeight : (metrics.barHeight - bars.height) / 2)
                        .opacity(prefs.compactBars && (onMusic || (compactMusic && !live.wide)) ? 1 : 0)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .animation(motion(open: open, prefs), value: Phase(open: open, size: size, tab: state.tab, choosing: state.choosing != nil))
            .animation(.smooth(duration: Swap.duration), value: tint)
            .animation(.smooth(duration: Swap.duration), value: media.track == nil)
            .background(alignment: .top) {
                // Files dropped in one quick move arrive while the panel is still growing. macOS gives them to
                // whatever is behind where the window is fully clear, so this fills the area, barely visible.
                if state.catching {
                    let area = open ? panel : state.catchSize(live, prefs)
                    Color.black.opacity(0.02).frame(width: area.width, height: area.height)
                }
            }
            .onDrop(of: prefs.showShelf ? ["public.file-url"] : [], isTargeted: $state.filesOver) { providers in
                Shelf.read(providers) { hub.shelf.add($0); state.tab = .shelf; state.dragging = false }
                return true
            }
            .environment(\.colorScheme, .dark)
    }

    private func compactTitle(_ live: Live, _ p: Prefs) -> String? {
        if live.top == .call, let call = live.call {
            return call.muted ? L("Silenciado no Mac", "Muted on the Mac") : agenda.ongoing(at: Date()).map(agenda.title) ?? call.name
        }
        if let notice = live.notice { return notice.title }
        if let news = live.arrival { return news.count == 1 ? Arrivals.name(news.url) : L("Ficheiros novos", "New files") }
        if live.named || (live.event != nil && !live.music) { return eventName(live) }
        if live.music { return p.compactTitle ? media.track?.title : nil }
        return live.timer ? L("Temporizador", "Timer") : nil
    }

    private func eventName(_ live: Live) -> String? {
        live.event.map { $0.events.count > 1 ? L("\($0.events.count) eventos", "\($0.events.count) events") : agenda.title($0.events[0]) }
    }

    /// Opens with the chosen bounce; closes faster and with almost none.
    private func motion(open: Bool, _ p: Prefs) -> Animation {
        if reduceMotion { return .easeInOut(duration: 0.2) }
        return open ? .spring(response: 0.42 / p.speed, dampingFraction: 1 - p.bounce * 0.6)
            : .spring(response: 0.34 / p.speed, dampingFraction: 0.95)
    }
}

/// The change from one track or app to another.
enum Swap {
    static let duration = 0.5
    /// The new image fades in over the old one, which only leaves once covered: the background never shows through.
    static let cover = AnyTransition.asymmetric(insertion: .opacity,
                                                removal: .opacity.animation(.linear(duration: 0.05).delay(duration)))
}

/// Background of the open panel. The top strip stays black to blend with the notch.
struct Backdrop: View {
    var style: Prefs.Background
    var strength: Double
    var tint: Color
    var cover: NSImage?
    var coverID: Int
    var header: CGFloat

    var body: some View {
        GeometryReader { geo in
            ZStack {
                switch style {
                case .black: Color.clear
                case .glow, .glass:
                    // Solid color with the gradient as a mask, so that the color animates between tracks.
                    tint.mask {
                        ZStack {
                            RadialGradient(colors: [.black.opacity(0.7 * strength), .clear], center: .bottomLeading,
                                           startRadius: 0, endRadius: geo.size.width * 0.75)
                            RadialGradient(colors: [.black.opacity(0.35 * strength), .clear], center: .bottomTrailing,
                                           startRadius: 0, endRadius: geo.size.width * 0.5)
                        }
                    }
                case .cover:
                    ZStack {
                        if let cover {
                            Image(nsImage: cover).resizable().interpolation(.high).aspectRatio(contentMode: .fill)
                                .frame(width: geo.size.width, height: geo.size.height).clipped()
                                .id(coverID).zIndex(Double(coverID)).transition(Swap.cover)
                        }
                    }
                    .compositingGroup().opacity(0.65 * strength)
                    .animation(.smooth(duration: Swap.duration), value: coverID)
                case .color:
                    tint.mask(LinearGradient(colors: [.clear, .black.opacity(0.6 * strength)], startPoint: .top, endPoint: .bottom))
                }
                if style == .glass {
                    // Black next to the notch, and more and more see-through on the way down.
                    let end = min(header / max(geo.size.height, 1), 1)
                    LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: end * 0.9),
                                           .init(color: .black.opacity(1 - 0.6 * strength), location: min(end + 0.25, 0.9)),
                                           .init(color: .black.opacity(1 - 0.85 * strength), location: 1)], startPoint: .top, endPoint: .bottom).zIndex(-1)
                } else { LinearGradient(stops: [.init(color: .black, location: 0),
                                       .init(color: .black, location: min(header / max(geo.size.height, 1), 1) * 0.8),
                                       .init(color: .clear, location: 0.75)], startPoint: .top, endPoint: .bottom) }
            }
        }
    }
}

/// Title, countdown and notices of the closed notch.
struct CompactInfo: View {
    var live: Live
    @ObservedObject var countdown: Countdown
    var tint: Color
    var title: String?
    var name: String?
    var file: NSImage?
    var showSymbol: Bool
    var gap: CGFloat
    var wing: CGFloat

    private var symbol: String {
        switch live.top {
        case .call: live.call?.muted == true ? "mic.slash.fill" : "mic.fill"
        case .notice: live.notice?.symbol ?? ""
        case .event: "calendar"
        case .arrival: "doc.fill"
        default: "timer"
        }
    }

    var body: some View {
        let color: Color = switch live.top {
        case .call: live.call?.muted == true ? Microphone.red : tint
        case .notice: live.notice?.warning == true ? .orange : tint
        case .event: live.event?.urgent == true ? tint : .white.opacity(0.85) // gets its color in the last minute
        default: tint
        }
        HStack(spacing: 0) {
            Group {
                if let name, let event = live.event {
                    HStack(spacing: 5) {
                        Capsule().fill(Color(nsColor: event.events[0].color)).frame(width: 3, height: 14)
                        Text(name).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                    }
                    .padding(.horizontal, 10).frame(maxWidth: .infinity, alignment: .leading)
                } else if live.top == .arrival, let file {
                    Image(nsImage: file).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous)).frame(maxWidth: 34, maxHeight: 20)
                } else if live.wide, showSymbol {
                    Image(systemName: symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(color)
                } else { Color.clear }
            }
            .frame(width: wing)
            ZStack {
                Text(title ?? "").font(.system(size: 11, weight: .medium)).lineLimit(1).foregroundStyle(.white.opacity(0.9))
                    .id(title).transition(.opacity)
            }
            .frame(width: gap)
            .animation(.smooth(duration: Swap.duration), value: title)
            Group {
                if live.top == .call, let call = live.call {
                    TimelineView(.periodic(from: call.since, by: 1)) { _ in Text(Microphone.duration(call.since, Date())) }
                } else if let notice = live.notice {
                    Text(notice.value)
                } else if let news = live.arrival {
                    Text(news.count == 1 ? L("Novo", "New") : L("\(news.count) novos", "\(news.count) new"))
                } else if let event = live.event {
                    // Minutes change when the event's own do, not the clock's.
                    TimelineView(.periodic(from: event.start.addingTimeInterval(-86400), by: 60)) { Text(Agenda.countdown(event.start, max($0.date, Date()))) }
                } else if live.timer {
                    TimelineView(.periodic(from: .now, by: 0.5)) { Text(Countdown.text(countdown.remaining(at: $0.date))) }
                } else { Color.clear }
            }
            .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit()).foregroundStyle(color)
            .lineLimit(1).minimumScaleFactor(0.7).padding(.horizontal, name == nil ? 4 : 12).frame(width: wing, alignment: name == nil ? .center : .trailing)
        }
    }
}

/// Sequenced entrance: each row drops in slightly after the previous one.
struct Reveal: ViewModifier {
    var hidden: Bool
    func body(content: Content) -> some View {
        content.opacity(hidden ? 0 : 1).offset(y: hidden ? -10 : 0)
            .scaleEffect(hidden ? 0.94 : 1, anchor: .top)
    }
}

extension View {
    func reveal(_ order: Double, shown: Bool, speed: Double) -> some View {
        modifier(Reveal(hidden: !shown))
            .animation(.spring(response: 0.38 / speed, dampingFraction: 0.85).delay((0.09 + order * 0.055) / speed),
                       value: shown)
    }
}

struct Artwork: View {
    var image: NSImage?
    var id = 0
    var side: CGFloat
    var shape = Prefs.ArtworkShape.rounded
    var body: some View {
        ZStack {
            ZStack {
                if let image {
                    Image(nsImage: image).resizable().aspectRatio(contentMode: .fill).frame(width: side, height: side).clipped()
                } else {
                    Color(white: 0.12)
                    Image(systemName: "waveform").font(.system(size: side * 0.4)).foregroundStyle(.white.opacity(0.6))
                }
            }
            .id(id).zIndex(Double(id)).transition(Swap.cover)
        }
        .animation(.smooth(duration: Swap.duration), value: id)
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: side * (shape == .circle ? 0.5 : shape == .square ? 0.06 : 0.2),
                                    style: shape == .circle ? .circular : .continuous))
    }
}

/// Content of the open panel. The cover and the bars are drawn by NotchView.
struct Expanded: View {
    static let artwork: CGFloat = 60
    static let inset: CGFloat = 22
    static let sideGap: CGFloat = 10

    let hub: Hub
    @ObservedObject var state: NotchState
    @ObservedObject var media: Media
    @ObservedObject var mixer: Mixer
    @ObservedObject var microphone: Microphone
    @ObservedObject var arrivals: Arrivals
    var prefs: Prefs
    var tint: NSColor
    var cascade: Bool
    @LocalState private var appeared = false
    private var shown: Bool { appeared || !cascade }

    init(hub: Hub, state: NotchState, prefs: Prefs, tint: NSColor, cascade: Bool) {
        self.hub = hub
        self.state = state
        media = hub.media
        mixer = hub.mixer
        microphone = hub.microphone
        arrivals = hub.arrivals
        self.prefs = prefs
        self.tint = tint
        self.cascade = cascade
    }

    var body: some View {
        VStack(spacing: 8) {
            Header(state: state, battery: hub.battery, awake: hub.awake, shelf: hub.shelf, prefs: prefs,
                   tint: Color(nsColor: tint), openSettings: hub.openSettings)
                .frame(height: state.metrics.header)
                .reveal(0, shown: shown, speed: prefs.speed)
            if microphone.call != nil {
                CallBar(microphone: microphone, agenda: hub.agenda, tint: Color(nsColor: tint)).padding(.horizontal, 16)
                    .reveal(0, shown: shown, speed: prefs.speed).transition(.opacity)
            }
            Group {
                if let source = mixer.sources.first(where: { $0.id == state.choosing }) {
                    OutputPicker(source: source, mixer: mixer, tint: Color(nsColor: tint)) { state.choosing = nil }
                        .padding(.horizontal, 16).padding(.bottom, 14)
                } else { switch state.tab {
                case .music: content
                case .sources:
                    MixerPanel(mixer: hub.mixer, tint: Color(nsColor: tint)) { state.tab = .music }
                        .padding(.horizontal, 16).padding(.bottom, 14)
                        .reveal(1, shown: shown, speed: prefs.speed)
                case .calendar:
                    CalendarPanel(agenda: hub.agenda, state: state, prefs: prefs, tint: Color(nsColor: tint))
                        .padding(.horizontal, 16).padding(.bottom, 14)
                        .reveal(1, shown: shown, speed: prefs.speed)
                case .shelf:
                    VStack(spacing: 8) {
                        if !state.dragging { ArrivalsStrip(arrivals: hub.arrivals, shelf: hub.shelf, actions: hub.files, strip: hub.arrivals.strip(prefs), tint: Color(nsColor: tint)) }
                        ShelfPanel(shelf: hub.shelf, actions: hub.files, dragging: state.dragging, targeted: state.filesOver, tint: Color(nsColor: tint)) { state.dragging = false }
                    }
                        .overlay(alignment: .bottom) { FileStatus(actions: hub.files, shelf: hub.shelf, tint: Color(nsColor: tint)) }
                        .padding(.horizontal, 16).padding(.bottom, 16)
                        .reveal(1, shown: shown, speed: prefs.speed)
                case .tools:
                    ToolsPanel(countdown: hub.countdown, audio: hub.audio, awake: hub.awake, tint: Color(nsColor: tint), openPrompter: hub.prompter.openEditor)
                        .padding(.horizontal, 16).padding(.bottom, 16)
                        .reveal(1, shown: shown, speed: prefs.speed)
                } }
            }
            .environment(\.chooseOutput) { state.choosing = $0.id }
            .onChange(of: state.tab) { state.choosing = nil }
            .onChange(of: mixer.sources.map(\.id)) { // the app may have quit meanwhile
                if let id = state.choosing, !mixer.sources.contains(where: { $0.id == id }) { state.choosing = nil }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .transition(.opacity)
        }
        .onAppear { appeared = true }
        // The message is in the list of sources.
        .onReceive(mixer.$notFound.dropFirst()) { if $0 != nil, state.tab == .music { state.tab = .sources } }
    }

    @ViewBuilder private var content: some View {
        if let track = media.track {
            VStack(spacing: 10) {
                let current = mixer.current(bundle: track.bundle)
                HStack(spacing: Expanded.sideGap) {
                    VStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            ZStack(alignment: .leading) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(track.title).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                                    if prefs.showArtist, !track.artist.isEmpty {
                                        Text(track.artist).font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
                                    }
                                }
                                .lineLimit(1)
                                .id([track.title, track.artist]).transition(.blurReplace)
                            }
                            if let current { OutputStatus(source: current, mixer: mixer, tint: Color(nsColor: tint)) }
                        }
                        .animation(.smooth(duration: Swap.duration), value: [track.title, track.artist])
                        .frame(maxWidth: .infinity, minHeight: Expanded.artwork, maxHeight: Expanded.artwork, alignment: .leading)
                        .padding(.leading, Expanded.artwork + 14).padding(.trailing, prefs.compactBars ? 32 : 0)
                        .reveal(0, shown: shown, speed: prefs.speed)

                        if prefs.showProgress {
                            Progress(track: track, tint: Color(nsColor: tint), height: prefs.progressHeight, seek: media.seek)
                                .reveal(1, shown: shown, speed: prefs.speed)
                        }

                        HStack(spacing: prefs.sideVolume ? 11 : 18) {
                            let skip = prefs.skipSeconds
                            if prefs.showTrackButtons {
                                ControlButton(symbol: "backward.fill", label: L("Anterior", "Previous"), action: media.previous)
                            }
                            if prefs.showSkipButtons {
                                ControlButton(symbol: "gobackward.\(skip)", label: L("Recuar \(skip) segundos", "Back \(skip) seconds")) { media.skip(-Double(skip)) }
                            }
                            ControlButton(symbol: track.playing ? "pause.fill" : "play.fill",
                                          label: track.playing ? L("Pausa", "Pause") : L("Reproduzir", "Play"), size: 20, glass: true, action: media.toggle)
                            if prefs.showSkipButtons {
                                ControlButton(symbol: "goforward.\(skip)", label: L("Avançar \(skip) segundos", "Forward \(skip) seconds")) { media.skip(Double(skip)) }
                            }
                            if prefs.showTrackButtons {
                                ControlButton(symbol: "forward.fill", label: L("Seguinte", "Next"), action: media.next)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .overlay(alignment: .leading) { sources }
                        .reveal(2, shown: shown, speed: prefs.speed)
                    }
                    if prefs.sideVolume {
                        SideVolume(source: current, mixer: mixer, tint: Color(nsColor: tint))
                            .reveal(2, shown: shown, speed: prefs.speed)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)

                let others = hub.others(open: true)
                if !others.isEmpty {
                    VStack(spacing: 4) {
                        ForEach(others) { SourceRow(source: $0, mixer: mixer, tint: Color(nsColor: tint)).transition(.opacity) }
                    }
                    .padding(.horizontal, 16 - Expanded.inset)
                    .reveal(3, shown: shown, speed: prefs.speed)
                    .transition(.opacity)
                }
            }
            .padding(.horizontal, Expanded.inset)
        } else {
            VStack(spacing: 8) {
                Image(systemName: "music.note").font(.system(size: 24))
                Text(L("Nada a tocar", "Nothing playing")).font(.system(size: 13, weight: .medium))
            }
            .foregroundStyle(.white.opacity(0.5))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .bottomLeading) { sources.padding(.leading, Expanded.inset).padding(.bottom, 14) }
            .reveal(0, shown: shown, speed: prefs.speed)
        }
    }

    @ViewBuilder private var sources: some View {
        if prefs.showSources { SourcesButton(mixer: hub.mixer, tint: Color(nsColor: tint)) { state.tab = .sources } }
    }
}

/// Tabs to the left of the notch; battery and settings to the right.
private struct Header: View {
    @ObservedObject var state: NotchState
    @ObservedObject var battery: Battery
    @ObservedObject var awake: Awake
    @ObservedObject var shelf: Shelf
    var prefs: Prefs
    var tint: Color
    var openSettings: () -> Void

    var body: some View {
        let narrow = state.metrics.hasNotch && prefs.tabs.count > 3 // must end before the notch
        HStack(spacing: narrow ? 1 : 2) {
            if prefs.tabs.count > 1 {
                ForEach(prefs.tabs, id: \.self) { tab in
                    TabButton(tab: tab, selected: state.tab == tab || (tab == .music && state.tab == .sources), badge: tab == .shelf ? shelf.files.count : 0, tint: tint, width: narrow ? 22 : 27) {
                        state.tab = tab
                    }
                }
            }
            Spacer(minLength: 0)
            if awake.on {
                Image(systemName: "cup.and.saucer.fill").font(.system(size: 10)).foregroundStyle(tint).help(L("O ecrã não adormece", "The display stays awake"))
            }
            if prefs.showBattery, let status = battery.status {
                HStack(spacing: 2) {
                    if status.plugged { Image(systemName: "bolt.fill").font(.system(size: 8)) }
                    Text("\(status.percent)%")
                }
                .font(.system(size: 10, weight: .medium).monospacedDigit())
                .foregroundStyle(status.percent <= 20 && !status.plugged ? .orange : .white.opacity(0.55))
                .fixedSize()
            }
            ControlButton(symbol: "gearshape.fill", label: L("Definições", "Settings"), size: 12, side: 26, dim: true, action: openSettings)
        }
        .padding(.leading, narrow ? 10 : 12).padding(.trailing, 12)
    }
}

private struct TabButton: View {
    var tab: Tab
    var selected: Bool
    var badge: Int
    var tint: Color
    var width: CGFloat
    var action: () -> Void
    @LocalState private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: tab.symbol).font(.system(size: 11, weight: .semibold))
                .foregroundStyle(selected ? tint : .white.opacity(hover ? 0.9 : 0.5))
                .frame(width: width, height: 22)
                .background { if selected { Glass(Capsule()) } else { Plain(Capsule(), amount: hover ? 1 : 0) } }
                .overlay(alignment: .topTrailing) {
                    if badge > 0 {
                        Text("\(badge)").font(.system(size: 7, weight: .bold)).foregroundStyle(.black)
                            .frame(minWidth: 11, minHeight: 11).background(Capsule().fill(tint))
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hover = $0 }
        .help(tab.label).accessibilityLabel(tab.label).accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct ControlButton: View {
    var symbol: String
    var label: String
    var size: CGFloat = 15
    var side: CGFloat = 38
    var dim = false
    var glass = false // visible also without the pointer
    var action: () -> Void
    @LocalState private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: size, weight: .semibold)).foregroundStyle(.white.opacity(dim && !hover ? 0.5 : 1))
                .frame(width: side, height: side)
        }
        .buttonStyle(GlassPress(shape: Circle(), glass: glass, rest: glass ? 1 : 0, swell: 1.12))
        .onHover { hover = $0 }
        .help(label).accessibilityLabel(label)
    }
}

/// Draggable bar, used for progress and volume.
struct TrackBar: View {
    static let knob: CGFloat = 20
    var fraction: Double
    var tint: Color
    var height: CGFloat
    var item = ""                        // when this changes, the bar slides to its new value
    var live = false                     // applies while dragging instead of only at the end
    var knob = false                     // always there, and not only under the pointer
    var moved: (Double?) -> Void = { _ in }
    var set: (Double) -> Void
    @LocalState private var drag: Double?
    @LocalState private var hover = false

    var body: some View {
        GeometryReader { geo in
            let f = min(max(drag ?? fraction, 0), 1), held = knob || hover || drag != nil
            // With the knob there, the color ends under its middle.
            let place = held ? TrackBar.knob / 2 + (geo.size.width - TrackBar.knob) * f : geo.size.width * f
            ZStack(alignment: .leading) {
                Groove(shape: Capsule())
                Capsule().fill(LinearGradient(colors: [tint.opacity(0.75), tint], startPoint: .top, endPoint: .bottom)).frame(width: max(0, place))
                    .animation(.smooth(duration: Swap.duration), value: item)
            }
            .frame(height: height + (drag != nil ? 2 : hover ? 1 : 0))
            .frame(maxHeight: .infinity)
            .overlay(alignment: .leading) {
                if held {
                    let size = drag != nil ? CGSize(width: 30, height: 22) : CGSize(width: TrackBar.knob, height: knob ? 14 : 12)
                    GlassKnob(pressed: drag != nil).frame(width: size.width, height: size.height).offset(x: place - size.width / 2)
                        .animation(GlassKnob.spring, value: drag != nil).transition(.scale(scale: 0.4).combined(with: .opacity))
                }
            }
            .contentShape(Rectangle())
            .onHover { hover = $0 }
            .animation(.easeOut(duration: 0.15), value: hover)
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged {
                    let f = min(max(($0.location.x - TrackBar.knob / 2) / max(geo.size.width - TrackBar.knob, 1), 0), 1)
                    drag = f
                    moved(f)
                    if live { set(f) }
                }
                .onEnded { _ in
                    if let f = drag { set(f) }
                    drag = nil
                    moved(nil)
                })
        }
        .frame(height: 16)
    }
}

struct Progress: View {
    var track: Track
    var tint: Color
    var height: CGFloat
    var seek: (Double) -> Void
    @LocalState private var drag: Double?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { context in
            let position = drag.map { $0 * track.duration } ?? track.position(at: context.date)
            HStack(spacing: 8) {
                Text(clock(position)).frame(width: 46, alignment: .trailing)
                TrackBar(fraction: track.duration > 0 ? position / track.duration : 0, tint: tint, height: height, item: track.title,
                         moved: { drag = $0 }, set: { seek($0 * track.duration) })
                    .allowsHitTesting(track.duration > 0)
                Text(track.duration > 0 ? clock(track.duration) : L("direto", "live")).frame(width: 46, alignment: .leading)
            }
            .font(.system(size: 10, weight: .medium).monospacedDigit())
            .foregroundStyle(.white.opacity(0.55))
        }
    }

    private func clock(_ seconds: Double) -> String {
        let s = Int(seconds)
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
                         : String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// Bars animated by Core Animation, so the app itself uses no CPU.
struct Bars: NSViewRepresentable {
    var playing: Bool
    var color: NSColor
    var style = Prefs.BarStyle.bars
    func makeNSView(context: Context) -> BarsView { BarsView() }
    func updateNSView(_ view: BarsView, context: Context) { view.update(playing: playing, color: color, style: style) }
}

final class BarsView: NSView {
    private let bars = (0..<4).map { _ in CALayer() }
    private var playing = false
    private var style = Prefs.BarStyle.bars

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        bars.forEach { layer?.addSublayer($0) }
    }
    required init?(coder: NSCoder) { fatalError() }

    func update(playing: Bool, color: NSColor, style: Prefs.BarStyle) {
        let new = color.withAlphaComponent(playing ? 1 : 0.5).cgColor
        for bar in bars where bar.backgroundColor != new {
            if bar.backgroundColor != nil {
                let fade = CABasicAnimation(keyPath: "backgroundColor")
                fade.fromValue = bar.presentation()?.backgroundColor ?? bar.backgroundColor
                fade.duration = Swap.duration
                fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                bar.add(fade, forKey: "color")
            }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            bar.backgroundColor = new
            CATransaction.commit()
        }
        guard playing != self.playing || style != self.style else { return }
        self.playing = playing
        self.style = style
        needsLayout = true
        animate()
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let slot = bounds.width / CGFloat(bars.count)
        for (i, bar) in bars.enumerated() {
            // Dots: pulsing circles. Equalizer: bars resting on the bottom.
            let floor = style == .equalizer
            bar.anchorPoint = CGPoint(x: 0.5, y: floor ? 0 : 0.5)
            bar.bounds = CGRect(x: 0, y: 0, width: slot * (style == .dots ? 0.8 : 0.6),
                                height: style == .dots ? slot * 0.8 : bounds.height)
            bar.position = CGPoint(x: slot * (CGFloat(i) + 0.5), y: floor ? 0 : bounds.midY)
            bar.cornerRadius = slot * (style == .dots ? 0.4 : style == .equalizer ? 0.1 : 0.3)
        }
        CATransaction.commit()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { animate() }
    }

    private func animate() {
        let patterns: [[Double]] = [[0.3, 0.8, 0.45, 1, 0.3], [0.9, 0.35, 0.75, 0.5, 0.9],
                                    [0.5, 1, 0.3, 0.7, 0.5], [0.7, 0.4, 0.95, 0.3, 0.7]]
        for (i, bar) in bars.enumerated() {
            bar.removeAnimation(forKey: "bounce")
            let dots = style == .dots
            bar.transform = dots ? CATransform3DMakeScale(0.6, 0.6, 1) : CATransform3DMakeScale(1, 0.25, 1)
            guard playing, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { continue }
            let a = CAKeyframeAnimation(keyPath: dots ? "transform.scale" : "transform.scale.y")
            a.values = patterns[i]
            a.duration = 1.1 + Double(i) * 0.17
            a.repeatCount = .infinity
            a.calculationMode = .cubic
            bar.add(a, forKey: "bounce")
        }
    }
}
