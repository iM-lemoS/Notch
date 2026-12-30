import AppKit
import ApplicationServices

// Arranges the windows of other apps. Coordinates here are those of the window system: from the top left of the main display.

/// One way to divide a display. Zones are fractions of it, from the top left.
struct WindowLayout: Equatable, Identifiable {
    let id: String // saved in the settings
    let zones: [CGRect]

    static let all: [WindowLayout] = {
        func columns(_ widths: [CGFloat]) -> [CGRect] {
            var x: CGFloat = 0
            return widths.map { defer { x += $0 }; return CGRect(x: x, y: 0, width: $0, height: 1) }
        }
        let third: CGFloat = 1 / 3
        func corner(_ x: CGFloat, _ y: CGFloat) -> CGRect { CGRect(x: x, y: y, width: 0.5, height: 0.5) }
        return [
            WindowLayout(id: "full", zones: columns([1])),
            WindowLayout(id: "halves", zones: columns([0.5, 0.5])),
            WindowLayout(id: "wideLeft", zones: columns([2 * third, third])),
            WindowLayout(id: "wideRight", zones: columns([third, 2 * third])),
            WindowLayout(id: "thirds", zones: columns([third, third, third])),
            WindowLayout(id: "center", zones: columns([0.25, 0.5, 0.25])),
            WindowLayout(id: "stack", zones: [CGRect(x: 0, y: 0, width: 0.5, height: 1), corner(0.5, 0), corner(0.5, 0.5)]),
            WindowLayout(id: "corners", zones: [corner(0, 0), corner(0.5, 0), corner(0, 0.5), corner(0.5, 0.5)]),
        ]
    }()

    static func shown(_ prefs: Prefs) -> [WindowLayout] {
        let shown = all.filter { !prefs.hiddenLayouts.contains($0.id) }
        return shown.isEmpty ? all : shown
    }

    /// On a display that is taller than wide, columns become rows.
    func zones(tall: Bool) -> [CGRect] {
        tall ? zones.map { CGRect(x: $0.minY, y: $0.minX, width: $0.height, height: $0.width) } : zones
    }

    /// The zone on a display, with space between windows but not at the edges: one that fills the display fills all of it.
    static func frame(_ zone: CGRect, in area: CGRect, gap: CGFloat) -> CGRect {
        let width = area.width + gap, height = area.height + gap
        let left = (area.minX + zone.minX * width).rounded(), top = (area.minY + zone.minY * height).rounded()
        let right = (area.minX + zone.maxX * width - gap).rounded(), bottom = (area.minY + zone.maxY * height - gap).rounded()
        return CGRect(x: left, y: top, width: right - left, height: bottom - top)
    }

    static func name(_ zone: CGRect) -> String {
        func same(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) < 0.01 }
        let wide = same(zone.width, 1), high = same(zone.height, 1)
        if wide, high { return L("Ecrã todo", "Whole screen") }
        if !wide, !high {
            return zone.minY < 0.25 ? (zone.minX < 0.25 ? L("Canto superior esquerdo", "Top left corner") : L("Canto superior direito", "Top right corner"))
                : (zone.minX < 0.25 ? L("Canto inferior esquerdo", "Bottom left corner") : L("Canto inferior direito", "Bottom right corner"))
        }
        let part = high ? zone.width : zone.height, start = high ? zone.minX : zone.minY
        let amount = same(part, 0.5) ? L("Metade", "Half") : same(part, 0.25) ? L("Um quarto", "One quarter")
            : part > 0.5 ? L("Dois terços", "Two thirds") : L("Um terço", "One third")
        let place = same(start, 0) ? (high ? L("à esquerda", "on the left") : L("em cima", "at the top"))
            : same(start + part, 1) ? (high ? L("à direita", "on the right") : L("em baixo", "at the bottom")) : L("ao centro", "in the center")
        return "\(amount) \(place)"
    }
}

/// A window of another app.
struct OtherWindow: Equatable, Identifiable {
    let id: CGWindowID
    let pid: pid_t
    var frame: CGRect
    var title = ""
    var app: NSRunningApplication? { NSRunningApplication(processIdentifier: pid) }
    var name: String { app?.localizedName ?? "" }
}

/// Moving a window needs the Accessibility permission; knowing where the windows are does not.
struct WindowSystem {
    var allowed: () -> Bool
    var askAccess: () -> Void
    /// Windows on screen, from front to back.
    var list: () -> [OtherWindow]
    var find: (CGWindowID) -> OtherWindow?
    /// Puts a window in a frame, staying inside the area. Returns the frame it had, or nil if it could not be moved.
    var place: (OtherWindow, _ frame: CGRect, _ area: CGRect) -> CGRect?
    /// Gives a window being dragged its size back, keeping it under the pointer.
    var resize: (OtherWindow, _ size: CGSize, _ pointer: CGPoint) -> Void
    /// Only the ordinary windows, with their titles.
    var describe: ([OtherWindow]) -> [OtherWindow]
    var bringForward: (OtherWindow) -> Void

    static let system = WindowSystem(
        allowed: { AXIsProcessTrusted() },
        askAccess: { _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary) },
        list: {
            let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
            return list.compactMap(read)
        },
        find: { id in (CGWindowListCopyWindowInfo([.optionIncludingWindow], id) as? [[String: Any]])?.first.flatMap(read) },
        place: { window, frame, area in
            guard let element = AccessibleWindow(window) else { return nil }
            return element.place(frame, in: area)
        },
        resize: { window, size, pointer in AccessibleWindow(window)?.resize(to: size, under: pointer) },
        describe: { windows in
            var known: [pid_t: [AccessibleWindow]] = [:]
            return windows.compactMap { window in
                if known[window.pid] == nil { known[window.pid] = AccessibleWindow.all(of: window.pid, patience: 0.3) }
                guard let element = AccessibleWindow.match(window, in: known[window.pid] ?? []), element.ordinary else { return nil }
                var window = window
                window.title = element.title
                return window
            }
        },
        bringForward: { AccessibleWindow($0)?.bringForward() })

    private static func read(_ info: [String: Any]) -> OtherWindow? {
        guard info[kCGWindowLayer as String] as? Int == 0, (info[kCGWindowAlpha as String] as? Double ?? 1) > 0,
              let id = info[kCGWindowNumber as String] as? CGWindowID, let pid = info[kCGWindowOwnerPID as String] as? pid_t, pid != getpid(),
              let bounds = info[kCGWindowBounds as String] as? NSDictionary, let frame = CGRect(dictionaryRepresentation: bounds),
              frame.width >= 100, frame.height >= 60 else { return nil }
        return OtherWindow(id: id, pid: pid, frame: frame)
    }
}

/// A window as the Accessibility permission lets it be handled. Each call waits for the app that owns it, so never on the main thread.
struct AccessibleWindow {
    private let app: AXUIElement
    private let element: AXUIElement
    private let id: CGWindowID?

    init?(_ window: OtherWindow) {
        guard let found = AccessibleWindow.match(window, in: AccessibleWindow.all(of: window.pid)) else { return nil }
        self = found
    }

    private init(app: AXUIElement, element: AXUIElement) {
        self.app = app
        self.element = element
        id = AccessibleWindow.number(of: element)
    }

    static func all(of pid: pid_t, patience: Float = 1) -> [AccessibleWindow] {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, patience) // apps that do not answer
        let windows: [AXUIElement] = read(app, kAXWindowsAttribute) ?? []
        return windows.map {
            AXUIElementSetMessagingTimeout($0, patience)
            return AccessibleWindow(app: app, element: $0)
        }
    }

    /// By number; if macOS does not tell it, by position.
    static func match(_ window: OtherWindow, in all: [AccessibleWindow]) -> AccessibleWindow? {
        all.first { $0.id == window.id } ?? all.first { candidate in
            guard candidate.id == nil, let frame = candidate.frame else { return false }
            return abs(frame.minX - window.frame.minX) < 3 && abs(frame.minY - window.frame.minY) < 3
                && abs(frame.width - window.frame.width) < 3 && abs(frame.height - window.frame.height) < 3
        }
    }

    var title: String { AccessibleWindow.read(element, kAXTitleAttribute) ?? "" }
    var ordinary: Bool { AccessibleWindow.read(element, kAXSubroleAttribute) == kAXStandardWindowSubrole }
    var frame: CGRect? {
        var origin = CGPoint.zero, size = CGSize.zero
        guard let place: AXValue = AccessibleWindow.value(element, kAXPositionAttribute), AXValueGetValue(place, .cgPoint, &origin),
              let extent: AXValue = AccessibleWindow.value(element, kAXSizeAttribute), AXValueGetValue(extent, .cgSize, &size) else { return nil }
        return CGRect(origin: origin, size: size)
    }

    func place(_ target: CGRect, in area: CGRect) -> CGRect? {
        guard let before = frame else { return nil }
        withoutAnimation {
            // Twice: macOS shortens a window that would not fit where it still is.
            set(target.size)
            set(target.origin)
            set(target.size)
            // Some windows have a smallest or a fixed size.
            if let now = frame { set(AccessibleWindow.settle(now.size, in: target, area: area)) }
        }
        guard let after = frame else { return nil }
        // Did not move at all, and should have.
        return after.origin == before.origin && after.size == before.size && !after.insetBy(dx: -30, dy: -30).contains(target) ? nil : before
    }

    /// Where a window goes when it does not take exactly the size of the zone: in the middle if smaller, never off the display if bigger.
    static func settle(_ size: CGSize, in target: CGRect, area: CGRect) -> CGPoint {
        func line(_ start: CGFloat, _ room: CGFloat, _ length: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat {
            if room - length > 40 { return (start + (room - length) / 2).rounded() } // terminals are a few points short: those stay at the edge
            return max(min(start, high - length), low)
        }
        return CGPoint(x: line(target.minX, target.width, size.width, area.minX, area.maxX),
                       y: line(target.minY, target.height, size.height, area.minY, area.maxY))
    }

    func resize(to size: CGSize, under pointer: CGPoint) {
        guard let now = frame else { return }
        withoutAnimation {
            set(size)
            // Narrower: without this, the pointer would be left holding nothing.
            if pointer.x > now.minX + size.width - 20 {
                let share = (pointer.x - now.minX) / max(now.width, 1)
                set(CGPoint(x: pointer.x - size.width * share, y: now.minY))
            }
        }
    }

    func bringForward() {
        AXUIElementPerformAction(element, kAXRaiseAction as CFString)
        AXUIElementSetAttributeValue(app, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
    }

    /// With this on, some apps slide to the new place and report wrong sizes on the way.
    private func withoutAnimation(_ change: () -> Void) {
        let key = "AXEnhancedUserInterface"
        let on: Bool = AccessibleWindow.read(app, key) ?? false
        if on { AXUIElementSetAttributeValue(app, key as CFString, kCFBooleanFalse) }
        change()
        if on { AXUIElementSetAttributeValue(app, key as CFString, kCFBooleanTrue) }
    }

    private func set(_ size: CGSize) {
        var size = size
        if let value = AXValueCreate(.cgSize, &size) { AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, value) }
    }
    private func set(_ origin: CGPoint) {
        var origin = origin
        if let value = AXValueCreate(.cgPoint, &origin) { AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, value) }
    }

    private static func read<T>(_ element: AXUIElement, _ key: String) -> T? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }
        return value as? T
    }
    private static func value(_ element: AXUIElement, _ key: String) -> AXValue? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success, let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        return (value as! AXValue)
    }

    /// Not public, but it is the only sure way to tell two windows of the same app apart.
    private static let getNumber: (@convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError)? = {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "_AXUIElementGetWindow") else { return nil }
        return unsafeBitCast(symbol, to: (@convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError).self)
    }()
    private static func number(of element: AXUIElement) -> CGWindowID? {
        var id: CGWindowID = 0
        return getNumber?(element, &id) == .success && id != 0 ? id : nil
    }
}

/// Follows a window while it is dragged, and puts it where it is dropped.
final class Windows: ObservableObject {
    /// Zone under the pointer, on the display where it is.
    struct Target: Equatable {
        var layout: WindowLayout
        var index: Int
        var tall: Bool
        var area: CGRect // the display without the menu bar and the Dock
        var gap: CGFloat
        var frames: [CGRect] { layout.zones(tall: tall).map { WindowLayout.frame($0, in: area, gap: gap) } }
        var frame: CGRect { frames[index] }
    }

    /// Zones left to fill, and the windows that could go there.
    struct Offer: Equatable {
        var frame: CGRect
        var windows: [OtherWindow]
    }

    @Published private(set) var target: Target?
    @Published private(set) var offer: Offer?
    var needsAccess: () -> Void = {}
    var allowed: Bool { system.allowed() }

    private let settings: Settings
    private let system: WindowSystem
    private let queue = DispatchQueue(label: "notch.windows", qos: .userInitiated)

    private var start: CGPoint? // where the button is being held down
    private var held: OtherWindow?
    private var moving = false
    private var lastCheck = Date.distantPast
    /// Size before being placed, to give back when the window is dragged out.
    private var placed: [CGWindowID: (size: CGSize, before: CGSize)] = [:]
    private var waiting: (window: OtherWindow, target: Target)? // for the permission
    private var rest: (frames: [CGRect], area: CGRect)?
    private var round = 0

    init(settings: Settings, system: WindowSystem = .system) {
        self.settings = settings
        self.system = system
    }

    // MARK: Dragging

    func pressed(at point: CGPoint) {
        dismiss()
        start = point
        moving = false
        // Now, and not when it starts to move: in a quick pull, the window would no longer be under this point.
        held = settings.prefs.windows ? system.list().first { $0.frame.contains(point) } : nil
    }

    /// The window being dragged, if it is one. `near`: close to where it can be dropped; elsewhere there is no hurry to know.
    func dragged(to point: CGPoint, near: Bool) -> OtherWindow? {
        guard settings.prefs.windows, let held else { return nil }
        if moving { return held }
        guard near || placed[held.id] != nil, Date().timeIntervalSince(lastCheck) > 0.03 else { return nil }
        lastCheck = Date()
        // Moved, and not stretched or something inside it being dragged.
        guard let now = system.find(held.id), abs(now.frame.width - held.frame.width) < 1, abs(now.frame.height - held.frame.height) < 1,
              hypot(now.frame.minX - held.frame.minX, now.frame.minY - held.frame.minY) > 8 else { return nil }
        moving = true
        giveSizeBack(now, pointer: point)
        return held
    }

    private func giveSizeBack(_ window: OtherWindow, pointer: CGPoint) {
        guard let last = placed.removeValue(forKey: window.id), allowed,
              abs(last.size.width - window.frame.width) < 3, abs(last.size.height - window.frame.height) < 3 else { return } // resized by hand meanwhile
        queue.async { [system] in system.resize(window, last.before, pointer) }
    }

    func aim(_ new: Target?) {
        if new != target { target = new }
    }

    /// The button was released.
    func released() {
        defer { start = nil; held = nil; moving = false }
        guard let held, moving, let target else { return aim(nil) }
        guard allowed else {
            aim(nil)
            waiting = (held, target)
            return requestAccess()
        }
        // The app lets go of the window only after the button is up.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { [weak self] in self?.place(held, target) }
    }

    func requestAccess() {
        system.askAccess() // also puts Notch in the list of System Settings
        needsAccess()
    }

    /// Does what was left waiting for the permission.
    func accessGranted() {
        guard let waiting, allowed else { return }
        self.waiting = nil
        guard let window = system.find(waiting.window.id) else { return }
        place(window, waiting.target)
    }

    // MARK: Placing

    private func place(_ window: OtherWindow, _ target: Target) {
        round += 1
        let round = round, frame = target.frame
        queue.async { [weak self, system] in
            let before = system.place(window, frame, target.area)
            if before != nil {
                // Some apps still finish the drag after this and take the window back.
                Thread.sleep(forTimeInterval: 0.12)
                if let now = system.find(window.id), hypot(now.frame.minX - frame.minX, now.frame.minY - frame.minY) > 60 { _ = system.place(window, frame, target.area) }
            }
            let after = system.find(window.id)
            DispatchQueue.main.async {
                guard let self else { return }
                if self.target == target { self.aim(nil) }
                guard let before else { return NSSound.beep() } // the app does not let its window be moved
                self.remember(window.id, before: before.size, after: after?.frame.size ?? frame.size)
                if self.round == round, self.settings.prefs.fillRest { self.offerRest(of: target, after: window) }
            }
        }
    }

    private func remember(_ id: CGWindowID, before: CGSize, after: CGSize) {
        // From one zone to another: what counts is the size it had on its own.
        placed[id] = (after, placed[id]?.before ?? before)
        if placed.count > 200 { placed = placed.filter { system.find($0.key) != nil } }
    }

    // MARK: Filling the rest

    private func offerRest(of target: Target, after window: OtherWindow) {
        guard target.layout.zones.count > 1 else { return }
        let round = round
        queue.async { [weak self, system] in
            let all = system.list()
            var frames = target.frames
            frames.remove(at: target.index)
            // Zones that already have a window keep it.
            var others = all.filter { $0.id != window.id }
            frames.removeAll { zone in
                guard let i = others.firstIndex(where: { Windows.fills($0.frame, zone) }) else { return false }
                others.remove(at: i)
                return true
            }
            guard !frames.isEmpty else { return }
            let windows = system.describe(others)
            DispatchQueue.main.async {
                guard let self, self.round == round, self.start == nil, !windows.isEmpty else { return }
                self.rest = (Array(frames.dropFirst()), target.area)
                self.offer = Offer(frame: frames[0], windows: windows)
            }
        }
    }

    static func fills(_ window: CGRect, _ zone: CGRect) -> Bool {
        abs(window.minX - zone.minX) < 24 && abs(window.minY - zone.minY) < 24 && abs(window.maxX - zone.maxX) < 24 && abs(window.maxY - zone.maxY) < 24
    }

    func choose(_ window: OtherWindow) {
        guard let offer, let rest else { return }
        let left = offer.windows.filter { $0.id != window.id }
        if let next = rest.frames.first, !left.isEmpty {
            self.rest = (Array(rest.frames.dropFirst()), rest.area)
            self.offer = Offer(frame: next, windows: left)
        } else { dismiss() }
        queue.async { [weak self, system] in
            guard let before = system.place(window, offer.frame, rest.area) else { return DispatchQueue.main.async { NSSound.beep() } }
            system.bringForward(window)
            let after = system.find(window.id)
            DispatchQueue.main.async { self?.remember(window.id, before: before.size, after: after?.frame.size ?? offer.frame.size) }
        }
    }

    func dismiss() {
        round += 1
        rest = nil
        if offer != nil { offer = nil }
    }
}
