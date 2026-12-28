import AppKit
import Combine
import SwiftUI

final class NotchPanel: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .init(rawValue: NSWindow.Level.screenSaver.rawValue)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        ignoresMouseEvents = true
        animationBehavior = .none
        becomesKeyOnlyIfNeeded = true // não rouba o teclado à app em uso
    }
    override var canBecomeKey: Bool { true }
    // Sem isto o macOS empurra a janela para baixo da barra de menus.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

final class FirstMouseHostingView<V: View>: NSHostingView<V> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Um notch num ecrã.
final class NotchController {
    let displayID: CGDirectDisplayID
    private let panel = NotchPanel()
    private let state: NotchState
    private let media: Media
    private let settings: Settings
    private var frame: NSRect
    private var pendingOpen: DispatchWorkItem?
    private var watchTimer: Timer?
    private var outsideSince: Date?
    private var holdUntil = Date.distantPast

    init(screen: NSScreen, displayID: CGDirectDisplayID, media: Media, settings: Settings,
         openSettings: @escaping () -> Void) {
        self.displayID = displayID
        self.media = media
        self.settings = settings
        frame = screen.frame
        state = NotchState(metrics: NotchController.metrics(for: screen))
        let view = FirstMouseHostingView(rootView: NotchView(state: state, media: media, settings: settings,
                                                            openSettings: openSettings))
        view.sizingOptions = []
        view.safeAreaRegions = []
        panel.contentView = view
        update(screen: screen)
        panel.orderFrontRegardless()
    }

    func update(screen: NSScreen) {
        frame = screen.frame
        let metrics = NotchController.metrics(for: screen)
        if metrics != state.metrics { state.metrics = metrics }
        let size = metrics.canvas(settings.prefs)
        panel.setFrame(NSRect(x: frame.midX - size.width / 2, y: frame.maxY - size.height,
                              width: size.width, height: size.height), display: true)
    }

    func close() {
        pendingOpen?.cancel()
        watchTimer?.invalidate()
        panel.close()
    }

    private static func metrics(for screen: NSScreen) -> Metrics {
        let top = screen.safeAreaInsets.top
        if top > 0, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            return Metrics(hasNotch: true, notchWidth: right.minX - left.maxX, barHeight: top)
        }
        let menuBar = screen.frame.maxY - screen.visibleFrame.maxY
        return Metrics(hasNotch: false, notchWidth: 0, barHeight: (20...40).contains(menuBar) ? menuBar : 26)
    }

    /// Zona que abre (ou mantém aberto) o painel.
    private func hotRect() -> NSRect {
        let prefs = settings.prefs
        var size = state.expanded ? state.metrics.expandedSize(prefs)
            : state.compactSize(active: NotchState.isActive(media.track, prefs), prefs)
        if state.expanded { size.width += 16; size.height += 10 }
        // Escondido: basta encostar o rato ao topo, ao centro.
        if size.width == 0 { size = CGSize(width: 220, height: 2) }
        // +1: o rato encostado ao topo fica exatamente em maxY.
        return NSRect(x: frame.midX - size.width / 2, y: frame.maxY - size.height, width: size.width, height: size.height + 1)
    }

    func mouseMoved(to point: NSPoint) {
        guard !state.expanded else { return }
        guard hotRect().contains(point), NSEvent.pressedMouseButtons == 0 else {
            pendingOpen?.cancel()
            pendingOpen = nil
            return
        }
        if settings.prefs.trigger == .click {
            // Passa a receber cliques enquanto o rato estiver em cima; ver `clicked`.
            if panel.ignoresMouseEvents { panel.ignoresMouseEvents = false; watch() }
            return
        }
        guard pendingOpen == nil else { return }
        // Pequena espera para não abrir quando o rato só está de passagem.
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingOpen = nil
            if self.hotRect().contains(NSEvent.mouseLocation) { self.open() }
        }
        pendingOpen = work
        DispatchQueue.main.asyncAfter(deadline: .now() + settings.prefs.openDelay, execute: work)
    }

    /// Clique no notch fechado. Devolve true se o clique era para abrir.
    func clicked(in window: NSWindow?) -> Bool {
        guard window === panel, !state.expanded, hotRect().contains(NSEvent.mouseLocation) else { return false }
        open()
        return true
    }

    /// Abre durante uns instantes, para experimentar as definições.
    func preview() {
        holdUntil = Date().addingTimeInterval(1.6)
        state.expanded ? watch() : open()
    }

    private func open() {
        state.expanded = true
        panel.ignoresMouseEvents = false
        watch()
    }

    /// Vigia o rato enquanto o painel aceita cliques, para saber quando ele sai.
    private func watch() {
        outsideSince = nil
        watchTimer?.invalidate()
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in self?.checkMouse() }
        RunLoop.main.add(timer, forMode: .common)
        watchTimer = timer
    }

    private func checkMouse() {
        if hotRect().contains(NSEvent.mouseLocation) || Date() < holdUntil
            || (state.expanded && NSEvent.pressedMouseButtons != 0) {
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
    }

    func updateFullscreen(windows: [CGRect]) {
        let display = CGDisplayBounds(displayID)
        let full = windows.contains { $0 == display }
        if full != state.fullscreen { state.fullscreen = full }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let media = Media()
    private let settings = Settings()
    private var settingsWindow: NSWindow?
    private var settingsObserver: AnyCancellable?
    private var notches: [CGDirectDisplayID: NotchController] = [:]
    private var monitors: [Any] = []
    private var statusItem: NSStatusItem!

    func applicationDidFinishLaunching(_ notification: Notification) {
        signal(SIGPIPE, SIG_IGN)
        setupMenu()
        syncScreens()
        media.start()
        settingsObserver = settings.$prefs.dropFirst().removeDuplicates().receive(on: DispatchQueue.main)
            .sink { [weak self] prefs in
                self?.statusItem.isVisible = prefs.menuBarIcon
                self?.syncScreens()
            }

        NotificationCenter.default.addObserver(self, selector: #selector(syncScreens),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification] {
            workspace.addObserver(self, selector: #selector(scheduleFullscreenCheck), name: name, object: nil)
        }

        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseUp]
        if let m = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] _ in self?.mouseMoved() }) {
            monitors.append(m)
        }
        if let m = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] e in self?.mouseMoved(); return e }) {
            monitors.append(m)
        }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown, handler: { [weak self] e in
            let opened = self?.notches.values.contains { $0.clicked(in: e.window) } ?? false
            return opened ? nil : e
        }) { monitors.append(m) }
    }

    /// Abrir a app outra vez (Finder, Spotlight) mostra as definições.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        openSettings()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) { media.stop() }

    private func mouseMoved() {
        let point = NSEvent.mouseLocation
        notches.values.forEach { $0.mouseMoved(to: point) }
    }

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
            else { notches[id] = NotchController(screen: screen, displayID: id, media: media, settings: settings,
                                                 openSettings: { [weak self] in self?.openSettings() }) }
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

    // MARK: Menu e definições

    private func setupMenu() {
        func items() -> [NSMenuItem] {
            let prefs = NSMenuItem(title: "Definições…", action: #selector(openSettings), keyEquivalent: ",")
            prefs.target = self
            return [prefs, .separator(),
                    NSMenuItem(title: "Sair do Toca", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")]
        }
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "music.note", accessibilityDescription: "Toca")
        statusItem.isVisible = settings.prefs.menuBarIcon
        let menu = NSMenu()
        items().forEach(menu.addItem)
        statusItem.menu = menu

        // Menu principal: só para os atalhos (⌘W, ⌘Q) funcionarem na janela das definições.
        let main = NSMenu(), appItem = NSMenuItem(), appMenu = NSMenu()
        items().forEach(appMenu.addItem)
        appMenu.addItem(NSMenuItem(title: "Fechar", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
        appItem.submenu = appMenu
        main.addItem(appItem)
        NSApp.mainMenu = main
    }

    @objc private func openSettings() {
        if settingsWindow == nil {
            let view = SettingsView(settings: settings) { [weak self] in self?.notches.values.forEach { $0.preview() } }
            let window = NSWindow(contentViewController: NSHostingController(rootView: view))
            window.title = "Definições do Toca"
            window.styleMask = [.titled, .closable]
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
