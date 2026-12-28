import AppKit
import Combine
import ServiceManagement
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
    private var frame: NSRect
    private var pendingOpen: DispatchWorkItem?
    private var closeTimer: Timer?
    private var outsideSince: Date?

    init(screen: NSScreen, displayID: CGDirectDisplayID, media: Media) {
        self.displayID = displayID
        self.media = media
        frame = screen.frame
        state = NotchState(metrics: NotchController.metrics(for: screen))
        let view = FirstMouseHostingView(rootView: NotchView(state: state, media: media))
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
        let size = Metrics.canvas
        panel.setFrame(NSRect(x: frame.midX - size.width / 2, y: frame.maxY - size.height,
                              width: size.width, height: size.height), display: true)
    }

    func close() {
        pendingOpen?.cancel()
        closeTimer?.invalidate()
        panel.close()
    }

    private static func metrics(for screen: NSScreen) -> Metrics {
        let top = screen.safeAreaInsets.top
        if top > 0, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            return Metrics(hasNotch: true, gap: right.minX - left.maxX, barHeight: top)
        }
        let menuBar = screen.frame.maxY - screen.visibleFrame.maxY
        return Metrics(hasNotch: false, gap: 130, barHeight: (20...40).contains(menuBar) ? menuBar : 26)
    }

    /// Zona que abre (ou mantém aberto) o painel.
    private func hotRect() -> NSRect {
        var size = state.expanded ? state.metrics.expandedSize : state.compactSize(hasTrack: media.track != nil)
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
        guard pendingOpen == nil else { return }
        // Pequena espera para não abrir quando o rato só está de passagem.
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingOpen = nil
            if self.hotRect().contains(NSEvent.mouseLocation) { self.open() }
        }
        pendingOpen = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
    }

    private func open() {
        state.expanded = true
        panel.ignoresMouseEvents = false
        outsideSince = nil
        closeTimer?.invalidate()
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in self?.checkClose() }
        RunLoop.main.add(timer, forMode: .common)
        closeTimer = timer
    }

    private func checkClose() {
        if hotRect().contains(NSEvent.mouseLocation) || NSEvent.pressedMouseButtons != 0 {
            outsideSince = nil
            return
        }
        let since = outsideSince ?? Date()
        outsideSince = since
        guard Date().timeIntervalSince(since) >= 0.25 else { return }
        closeTimer?.invalidate()
        closeTimer = nil
        panel.ignoresMouseEvents = true
        state.expanded = false
    }

    func updateFullscreen(windows: [CGRect]) {
        let display = CGDisplayBounds(displayID)
        let full = windows.contains { $0 == display }
        if full != state.fullscreen { state.fullscreen = full }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let media = Media()
    private var notches: [CGDirectDisplayID: NotchController] = [:]
    private var monitors: [Any] = []
    private var statusItem: NSStatusItem!
    private let loginItem = NSMenuItem(title: "Abrir ao iniciar sessão", action: #selector(toggleLogin), keyEquivalent: "")

    func applicationDidFinishLaunching(_ notification: Notification) {
        signal(SIGPIPE, SIG_IGN)
        setupMenu()
        syncScreens()
        media.start()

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
            current.insert(id)
            if let notch = notches[id] { notch.update(screen: screen) }
            else { notches[id] = NotchController(screen: screen, displayID: id, media: media) }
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

    // MARK: Menu

    private func setupMenu() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "music.note", accessibilityDescription: "Toca")
        let menu = NSMenu()
        menu.delegate = self
        loginItem.target = self
        menu.addItem(loginItem)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Sair do Toca", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        statusItem.menu = menu
    }

    func menuWillOpen(_ menu: NSMenu) {
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
        } catch {
            NSApp.activate()
            NSAlert(error: error).runModal()
        }
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
