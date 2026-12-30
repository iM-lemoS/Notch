import AppKit
import Combine
import SwiftUI

final class NotchPanel: NSPanel {
    static let high = Level(rawValue: Int(CGWindowLevelForKey(.draggingWindow)) - 1)
    static let belowMenus = Level(rawValue: Level.popUpMenu.rawValue - 1)

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        // As high as it can be and still receive files: macOS offers no drags to windows above this level,
        // it gives the files to whatever is behind them.
        level = NotchPanel.high
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        appearance = NSAppearance(named: .darkAqua) // for the menus it opens
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        ignoresMouseEvents = true
        animationBehavior = .none
        becomesKeyOnlyIfNeeded = true // does not take the keyboard from the app in use
    }
    override var canBecomeKey: Bool { true }
    // Without this, macOS pushes the window below the menu bar.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

final class FirstMouseHostingView<V: View>: NSHostingView<V> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// The notch on one display.
final class NotchController {
    /// A menu reaches outside the panel, which waits for it.
    static private(set) var menuOpen = false
    static func followMenus() {
        for (name, open) in [(NSMenu.didBeginTrackingNotification, true), (NSMenu.didEndTrackingNotification, false)] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { _ in
                menuOpen = open
                if open { return setLevel(NotchPanel.belowMenus) }
                // Not before the menu has faded out, or it would end behind the panel.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { if !menuOpen { setLevel(NotchPanel.high) } }
            }
        }
    }
    /// macOS shows menus below the level of the panel, which would cover them.
    private static func setLevel(_ level: NSWindow.Level) {
        for case let panel as NotchPanel in NSApp.windows where panel.level != level { panel.level = level }
    }
    var isOpen: Bool { state.expanded }

    let displayID: CGDirectDisplayID
    private let panel = NotchPanel()
    private let state: NotchState
    private let hub: Hub
    private var settings: Settings { hub.settings }
    private var frame: NSRect
    private var area: NSRect // without the menu bar and the Dock
    private var pendingOpen: DispatchWorkItem?
    private var watchTimer: Timer?
    private var outsideSince: Date?
    private var holdUntil = Date.distantPast
    private var openedByDrag = false
    private var swipe: CGFloat = 0

    init(screen: NSScreen, displayID: CGDirectDisplayID, hub: Hub) {
        self.displayID = displayID
        self.hub = hub
        frame = screen.frame
        area = screen.visibleFrame
        state = NotchState(metrics: NotchController.metrics(for: screen))
        let view = FirstMouseHostingView(rootView: NotchView(hub: hub, state: state))
        view.sizingOptions = []
        view.safeAreaRegions = []
        panel.contentView = view
        update(screen: screen)
        panel.orderFrontRegardless()
    }

    func update(screen: NSScreen) {
        frame = screen.frame
        area = screen.visibleFrame
        let metrics = NotchController.metrics(for: screen)
        if metrics != state.metrics { state.metrics = metrics }
        if !settings.prefs.tabs.contains(state.tab), state.tab != .sources || !settings.prefs.showSources { state.tab = .music }
        let size = metrics.canvas(settings.prefs)
        panel.setFrame(NSRect(x: frame.midX - size.width / 2, y: frame.maxY - size.height,
                              width: size.width, height: size.height), display: true)
    }

    func close() {
        if state.prompting { hub.prompter.stop() } // its display is gone
        pendingOpen?.cancel()
        watchTimer?.invalidate()
        panel.close()
    }

    private static func metrics(for screen: NSScreen) -> Metrics {
        let top = screen.safeAreaInsets.top, tall = screen.frame.height > screen.frame.width
        if top > 0, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            return Metrics(hasNotch: true, notchWidth: right.minX - left.maxX, barHeight: top, tall: tall)
        }
        let menuBar = screen.frame.maxY - screen.visibleFrame.maxY
        return Metrics(hasNotch: false, notchWidth: 0, barHeight: (20...40).contains(menuBar) ? menuBar : 26, tall: tall)
    }

    /// Area that opens (or keeps open) the panel.
    private func hotRect() -> NSRect {
        let prefs = settings.prefs
        var size = state.expanded ? state.expandedSize(hub.live, prefs)
            : state.compactSize(hub.live, prefs)
        if state.expanded { size.width += 16; size.height += 10 }
        // Hidden: touching the top center with the pointer is enough.
        if size.width == 0 { size = CGSize(width: 220, height: 2) }
        // +1: a pointer against the top edge sits exactly at maxY.
        return NSRect(x: frame.midX - size.width / 2, y: frame.maxY - size.height, width: size.width, height: size.height + 1)
    }

    func mouseMoved(to point: NSPoint) {
        guard !state.expanded else { return }
        guard hotRect().contains(point), NSEvent.pressedMouseButtons == 0 else {
            pendingOpen?.cancel()
            pendingOpen = nil
            return
        }
        if overMicrophone(point), panel.ignoresMouseEvents { panel.ignoresMouseEvents = false; watch() }
        if settings.prefs.trigger == .click {
            // Accept clicks while the pointer is over the notch; see `clicked`.
            if panel.ignoresMouseEvents { panel.ignoresMouseEvents = false; watch() }
            return
        }
        guard pendingOpen == nil else { return }
        // Short wait, so it does not open when the pointer is just passing by.
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingOpen = nil
            if self.hotRect().contains(NSEvent.mouseLocation) { self.open() }
        }
        pendingOpen = work
        DispatchQueue.main.asyncAfter(deadline: .now() + settings.prefs.openDelay, execute: work)
    }

    /// Over the microphone in the closed notch, which mutes with one click.
    private func overMicrophone(_ point: NSPoint) -> Bool {
        let live = hub.live
        guard !state.expanded, live.top == .call, live.call?.canMute == true, hotRect().contains(point) else { return false }
        return point.x < frame.midX - state.metrics.gap(settings.prefs, live) / 2
    }

    /// Click on the closed notch. Returns true if the click was meant to open it.
    func clicked(in window: NSWindow?) -> Bool {
        guard window === panel, !state.expanded, hotRect().contains(NSEvent.mouseLocation) else { return false }
        if overMicrophone(NSEvent.mouseLocation) {
            pendingOpen?.cancel()
            pendingOpen = nil
            hub.microphone.toggle()
        } else { open() }
        return true
    }

    /// Opens for a moment, to try out the settings.
    func preview() {
        guard !state.prompting else { return }
        holdUntil = Date().addingTimeInterval(1.6)
        state.expanded ? watch() : open()
    }

    /// Files are being dragged. Gets ready to receive them at once, because macOS takes a moment to notice
    /// that the window accepts the mouse; near the notch, opens the area to drop them.
    func filesDragged(at point: NSPoint) {
        guard settings.prefs.showShelf, settings.prefs.openOnDrag, !state.prompting else { return }
        if !state.catching { state.catching = true }
        if panel.ignoresMouseEvents { panel.ignoresMouseEvents = false }
        if !state.expanded {
            let size = state.catchSize(hub.live, settings.prefs)
            guard abs(point.x - frame.midX) <= size.width / 2, point.y >= frame.maxY - size.height, frame.insetBy(dx: 0, dy: -1).contains(point)
            else { return }
            open()
            openedByDrag = true
        }
        guard hotRect().contains(point), !state.dragging else { return }
        state.tab = .shelf
        state.dragging = true
    }

    func dragEnded() {
        openedByDrag = false
        guard state.catching else { return }
        // Gives the drop time to arrive before the zones disappear.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self else { return }
            self.state.dragging = false
            self.state.catching = false
            if !self.state.expanded { self.panel.ignoresMouseEvents = true }
        }
    }

    /// Close enough to the notch for a window being dragged to matter.
    func isNear(_ point: NSPoint) -> Bool { frame.insetBy(dx: 0, dy: -1).contains(point) && point.y > frame.maxY - 160 }

    /// A window of another app is being dragged. In the menu bar, by the notch, opens the layouts; the zone under the pointer is where it goes.
    func windowDragged(_ window: OtherWindow, at point: NSPoint) {
        guard !state.prompting else { return }
        if state.arranging == nil {
            let width = max(state.compactSize(hub.live, settings.prefs).width, 200) + 120
            // Not below the menu bar: that is where windows at the top of the display are moved around.
            guard frame.insetBy(dx: 0, dy: -1).contains(point), abs(point.x - frame.midX) <= width / 2, point.y >= frame.maxY - state.metrics.barHeight - 3 else { return }
            pendingOpen?.cancel()
            pendingOpen = nil
            watchTimer?.invalidate()
            watchTimer = nil
            panel.ignoresMouseEvents = true
            if settings.prefs.haptics { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
            state.arranging = window
            state.expanded = true
        } else if !hotRect().insetBy(dx: -24, dy: -24).contains(point) { return stopArranging() }
        let grid = state.metrics.picker(settings.prefs), corner = CGPoint(x: frame.midX - grid.size.width / 2, y: frame.maxY)
        let target = grid.zone(at: CGPoint(x: point.x - corner.x, y: corner.y - point.y)).map {
            Windows.Target(layout: $0.layout, index: $0.index, tall: state.metrics.tall, area: area.flipped, gap: settings.prefs.windowGap)
        }
        if let target, target != hub.windows.target, settings.prefs.haptics { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
        hub.windows.aim(target)
    }

    /// `dropped`: the window goes to the zone, which stays lit until it gets there.
    func stopArranging(dropped: Bool = false) {
        guard state.arranging != nil else { return }
        if !dropped { hub.windows.aim(nil) }
        state.expanded = false
        state.arranging = nil
    }

    /// Horizontal two-finger swipe: switches tab or track, once per gesture.
    func scrolled(_ event: NSEvent) {
        guard event.window === panel, state.expanded else { return }
        if state.prompting {
            let line = Prompter.lineHeight(settings.prefs.promptSize)
            return hub.prompter.move(by: -event.scrollingDeltaY / (event.hasPreciseScrollingDeltas ? line : 1))
        }
        if event.phase == .began { swipe = 0 }
        guard event.phase == .changed, swipe.isFinite, abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) else { return }
        swipe += event.scrollingDeltaX
        guard abs(swipe) > 45 else { return }
        swiped(forward: swipe < 0)
        swipe = .infinity // already counted; wait for the next gesture
    }

    func swiped(forward: Bool) {
        if state.tab == .calendar, state.overMonth {
            state.month = MonthGrid(month: state.month).moved(by: forward ? 1 : -1)
            return
        }
        switch settings.prefs.swipe {
        case .off: break
        case .tracks: forward ? hub.media.next() : hub.media.previous()
        case .tabs:
            if state.tab == .sources, !forward { state.tab = .music; return }
            let tabs = settings.prefs.tabs
            let i = (tabs.firstIndex(of: state.tab) ?? 0) + (forward ? 1 : -1)
            if tabs.indices.contains(i) { state.tab = tabs[i] }
        }
    }

    private func open() {
        let news = hub.live.top == .arrival
        if hub.media.track != nil { state.tab = .music }
        state.choosing = nil
        state.showToday()
        hub.agenda.updateAccess()
        // What the closed notch was showing: the event that is starting, with the button to join.
        if hub.agenda.alert?.urgent == true { state.tab = .calendar }
        if news { state.tab = .shelf }
        hub.arrivals.opened()
        hub.files.opened()
        if settings.prefs.haptics { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
        state.expanded = true
        panel.ignoresMouseEvents = false
        watch()
    }

    /// Watches the pointer while the panel accepts clicks, to know when it leaves.
    private func watch() {
        outsideSince = nil
        watchTimer?.invalidate()
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in self?.checkMouse() }
        RunLoop.main.add(timer, forMode: .common)
        watchTimer = timer
    }

    var hasNotch: Bool { state.metrics.hasNotch }

    /// Stays open until the user closes it, and shows nothing else meanwhile.
    func prompt(_ on: Bool) {
        guard on != state.prompting else { return }
        pendingOpen?.cancel()
        pendingOpen = nil
        // Hides it from some screen sharing apps. macOS lets others see it anyway, so the window with the text warns about it.
        panel.sharingType = on ? .none : .readOnly
        panel.ignoresMouseEvents = !on
        state.prompting = on
        state.expanded = on
        if on { watch() } else {
            watchTimer?.invalidate()
            watchTimer = nil
        }
    }

    private func checkMouse() {
        if state.prompting { return hub.prompter.hold(hotRect().contains(NSEvent.mouseLocation)) }
        if hotRect().contains(NSEvent.mouseLocation) || Date() < max(holdUntil, hub.files.stayUntil) || NotchController.menuOpen
            || (state.expanded && !openedByDrag && NSEvent.pressedMouseButtons != 0) {
            outsideSince = nil
            return
        }
        let since = outsideSince ?? Date()
        outsideSince = since
        guard !state.expanded || Date().timeIntervalSince(since) >= settings.prefs.closeDelay else { return }
        watchTimer?.invalidate()
        watchTimer = nil
        panel.ignoresMouseEvents = true
        state.expanded = false
        state.dragging = false
        openedByDrag = false
    }

    func updateFullscreen(windows: [CGRect]) {
        let display = CGDisplayBounds(displayID)
        let full = windows.contains { $0 == display }
        if full != state.fullscreen { state.fullscreen = full }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let hub = Hub()
    private var settings: Settings { hub.settings }
    private var dragCount = 0
    private var settingsWindow: NSWindow?
    private var guideWindow: GuideWindow?
    private var prompterWindow: PrompterWindow?
    private var overlays: WindowOverlays?
    private var settingsObserver: AnyCancellable?
    private var notches: [CGDirectDisplayID: NotchController] = [:]
    private var monitors: [Any] = []
    private var statusItem: NSStatusItem!

    func applicationDidFinishLaunching(_ notification: Notification) {
        signal(SIGPIPE, SIG_IGN)
        setupMenu()
        hub.openSettings = { [weak self] in self?.openSettings() }
        NotchController.followMenus()
        hub.files.isOpen = { [weak self] in self?.notches.values.contains { $0.isOpen } ?? false }
        connectNotices()
        syncScreens()
        hub.media.start()
        hub.battery.start()
        hub.audio.start()
        hub.mixer.start()
        hub.agenda.start()
        hub.arrivals.start()
        guideWindow = GuideWindow(guide: hub.guide, media: hub.media, settings: settings)
        overlays = WindowOverlays(windows: hub.windows, media: hub.media, settings: settings)
        let editor = PrompterWindow(prompter: hub.prompter, settings: settings, media: hub.media)
        prompterWindow = editor
        hub.prompter.began = { [weak self, weak editor] in
            guard let self else { return }
            // Where the camera is; without a notch, the display where the text was written.
            let here = (editor?.screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
            let notch = self.notches.values.first(where: \.hasNotch) ?? here.flatMap { self.notches[$0] } ?? self.notches.values.first
            editor?.hide()
            notch?.prompt(true)
        }
        hub.prompter.ended = { [weak self] in self?.notches.values.forEach { $0.prompt(false) } }
        settingsObserver = settings.$prefs.dropFirst().removeDuplicates().receive(on: DispatchQueue.main)
            .sink { [weak self] prefs in
                self?.statusItem.isVisible = prefs.menuBarIcon
                self?.buildMenus()
                self?.syncScreens()
            }

        NotificationCenter.default.addObserver(self, selector: #selector(syncScreens),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification] {
            workspace.addObserver(self, selector: #selector(scheduleFullscreenCheck), name: name, object: nil)
        }
        workspace.addObserver(self, selector: #selector(spaceChanged), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)

        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseUp]
        if let m = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] _ in self?.mouseMoved() }) {
            monitors.append(m)
        }
        if let m = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] e in self?.mouseMoved(); return e }) {
            monitors.append(m)
        }
        // Drag in another app: the drag pasteboard changes when a real drag starts.
        let drags: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseDragged, .leftMouseUp]
        if let m = NSEvent.addGlobalMonitorForEvents(matching: drags, handler: { [weak self] e in self?.dragEvent(e.type) }) {
            monitors.append(m)
        }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel, handler: { [weak self] e in
            self?.notches.values.forEach { $0.scrolled(e) }
            return e
        }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown, handler: { [weak self] e in
            let opened = self?.notches.values.contains { $0.clicked(in: e.window) } ?? false
            return opened ? nil : e
        }) { monitors.append(m) }
    }

    /// Opening the app again (Finder, Spotlight) shows the settings.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        openSettings()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        hub.mixer.restoreMutes(all: true)
        hub.microphone.stop()
        hub.media.stop()
        hub.arrivals.stop()
    }

    private func dragEvent(_ type: NSEvent.EventType) {
        let pasteboard = NSPasteboard(name: .drag)
        switch type {
        case .leftMouseDown:
            dragCount = pasteboard.changeCount
            notches.values.forEach { $0.stopArranging() }
            hub.windows.pressed(at: NSEvent.mouseLocation.flipped)
        case .leftMouseUp:
            notches.values.forEach { $0.dragEnded(); $0.stopArranging(dropped: true) }
            hub.windows.released()
        default:
            let mouse = NSEvent.mouseLocation
            if let window = hub.windows.dragged(to: mouse.flipped, near: notches.values.contains { $0.isNear(mouse) }) {
                return notches.values.forEach { $0.windowDragged(window, at: mouse) }
            }
            guard pasteboard.changeCount != dragCount, pasteboard.types?.contains(.fileURL) == true else { return }
            let point = NSEvent.mouseLocation
            notches.values.forEach { $0.filesDragged(at: point) }
        }
    }

    private func connectNotices() {
        hub.countdown.finished = { [hub] in
            if hub.settings.prefs.timerSound { NSSound(named: "Glass")?.play() }
            hub.notices.show(Notice(symbol: "timer", title: L("O tempo acabou", "Time's up"), value: L("Fim", "Done")), for: 8)
        }
        hub.battery.changed = { [hub] old, new in
            guard hub.settings.prefs.batteryNotices else { return }
            if new.plugged != old.plugged {
                hub.notices.show(Notice(symbol: new.plugged ? "bolt.fill" : "battery.75percent",
                                        title: new.plugged ? L("Carregador ligado", "Charger connected") : L("Na bateria", "On battery"), value: "\(new.percent)%"), for: 3)
            } else if !new.plugged, let limit = [20, 10, 5].first(where: { old.percent > $0 && new.percent <= $0 }) {
                hub.notices.show(Notice(symbol: "battery.25percent", title: L("Bateria fraca", "Low battery"), value: "\(min(limit, new.percent))%",
                                        warning: true), for: 6)
            }
        }
        hub.audio.volumeChanged = { [hub] volume in
            guard hub.settings.prefs.volumeNotices else { return }
            hub.notices.show(Notice(symbol: Audio.symbol(volume), title: "Volume", value: "\(Int((volume * 100).rounded()))%"), for: 1.5)
        }
    }

    private func mouseMoved() {
        let point = NSEvent.mouseLocation
        notches.values.forEach { $0.mouseMoved(to: point) }
    }

    @objc private func spaceChanged() { hub.windows.dismiss() }

    @objc private func syncScreens() {
        var current: Set<CGDirectDisplayID> = []
        for screen in NSScreen.screens {
            guard let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
            else { continue }
            switch settings.prefs.screens {
            case .all: break
            case .builtIn: if CGDisplayIsBuiltin(id) == 0 { continue }
            case .external: if CGDisplayIsBuiltin(id) != 0 { continue }
            }
            current.insert(id)
            if let notch = notches[id] { notch.update(screen: screen) }
            else { notches[id] = NotchController(screen: screen, displayID: id, hub: hub) }
        }
        for (id, notch) in notches where !current.contains(id) {
            notch.close()
            notches[id] = nil
        }
        scheduleFullscreenCheck()
    }

    @objc private func scheduleFullscreenCheck() {
        for delay in [0.1, 1.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.checkFullscreen() }
        }
    }

    private func checkFullscreen() {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        let windows = list.compactMap { info -> CGRect? in
            guard info[kCGWindowLayer as String] as? Int == 0,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary else { return nil }
            return CGRect(dictionaryRepresentation: bounds)
        }
        notches.values.forEach { $0.updateFullscreen(windows: windows) }
    }

    // MARK: Menu and settings

    private func setupMenu() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "music.note", accessibilityDescription: "Notch")
        statusItem.isVisible = settings.prefs.menuBarIcon
        buildMenus()
    }

    private var menuLanguage: Bool?

    /// Rebuilds the menus when the language changes.
    private func buildMenus() {
        guard menuLanguage != Language.isPortuguese else { return }
        menuLanguage = Language.isPortuguese
        settingsWindow?.title = L("Definições do Notch", "Notch Settings")
        func items() -> [NSMenuItem] {
            let prefs = NSMenuItem(title: L("Definições…", "Settings…"), action: #selector(openSettings), keyEquivalent: ",")
            prefs.target = self
            return [prefs, .separator(), NSMenuItem(title: L("Sair do Notch", "Quit Notch"),
                                                    action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")]
        }
        let menu = NSMenu()
        items().forEach(menu.addItem)
        menu.appearance = NSAppearance(named: .darkAqua)
        statusItem.menu = menu

        // Main menu: only so the shortcuts (⌘W, ⌘Q) work in the settings window.
        let main = NSMenu(), appItem = NSMenuItem(), appMenu = NSMenu()
        items().forEach(appMenu.addItem)
        appMenu.addItem(NSMenuItem(title: L("Fechar", "Close"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
        appItem.submenu = appMenu
        main.addItem(appItem)
        // Without these, pasting with the keyboard does not work in the teleprompter's text.
        let editItem = NSMenuItem(), edit = NSMenu(title: L("Editar", "Edit"))
        for (title, action, key) in [(L("Anular", "Undo"), Selector(("undo:")), "z"), (L("Refazer", "Redo"), Selector(("redo:")), "Z"),
                                     (L("Cortar", "Cut"), #selector(NSText.cut(_:)), "x"), (L("Copiar", "Copy"), #selector(NSText.copy(_:)), "c"),
                                     (L("Colar", "Paste"), #selector(NSText.paste(_:)), "v"), (L("Selecionar tudo", "Select All"), #selector(NSText.selectAll(_:)), "a")] {
            edit.addItem(NSMenuItem(title: title, action: action, keyEquivalent: key))
        }
        editItem.submenu = edit
        main.addItem(editItem)
        NSApp.mainMenu = main
    }

    @objc private func openSettings() {
        if settingsWindow == nil {
            let view = NotchStyled(media: hub.media, settings: settings) { [settings, hub] in
                SettingsView(settings: settings, agenda: hub.agenda, windows: hub.windows) { [weak self] in self?.notches.values.forEach { $0.preview() } }
            }
            let window = NSWindow(contentViewController: NSHostingController(rootView: view))
            window.title = L("Definições do Notch", "Notch Settings")
            window.styleMask = [.titled, .closable]
            window.styleLikeNotch()
            window.setContentSize(SettingsView.size)
            window.isReleasedWhenClosed = false
            window.center()
            settingsWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
