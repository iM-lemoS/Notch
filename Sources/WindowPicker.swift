import AppKit
import Combine
import SwiftUI

/// Where each layout is in the open notch. The pointer is holding a window of another app, so nothing here
/// receives the mouse: the zone under it is worked out from these measures.
struct PickerGrid {
    static let columns = 4, tile = CGSize(width: 106, height: 66), space: CGFloat = 12, side: CGFloat = 20, caption: CGFloat = 34
    var layouts: [WindowLayout]
    var metrics: Metrics

    var size: CGSize {
        let columns = CGFloat(PickerGrid.columns), rows = ((CGFloat(layouts.count) / columns).rounded(.up))
        return CGSize(width: columns * PickerGrid.tile.width + (columns - 1) * PickerGrid.space + 2 * PickerGrid.side,
                      height: metrics.contentTop + 4 + rows * (PickerGrid.tile.height + PickerGrid.space) - PickerGrid.space + PickerGrid.caption)
    }

    /// The picture of the display, with its proportions.
    func tile(_ i: Int) -> CGRect {
        let size = PickerGrid.tile, row = i / PickerGrid.columns
        let inRow = min(layouts.count - row * PickerGrid.columns, PickerGrid.columns) // a shorter last row is centered
        let short = CGFloat(PickerGrid.columns - inRow) * (size.width + PickerGrid.space) / 2
        let cell = CGRect(x: PickerGrid.side + short + CGFloat(i % PickerGrid.columns) * (size.width + PickerGrid.space),
                          y: metrics.contentTop + 4 + CGFloat(row) * (size.height + PickerGrid.space), width: size.width, height: size.height)
        return metrics.tall ? cell.insetBy(dx: (size.width - size.height * 0.68) / 2, dy: 0) : cell
    }

    /// The zone under a point of the panel. Between two layouts it is the nearest, so that the choice does not flicker.
    func zone(at point: CGPoint) -> (layout: WindowLayout, index: Int)? {
        for (i, layout) in layouts.enumerated() {
            let tile = tile(i)
            guard tile.insetBy(dx: -PickerGrid.space / 2, dy: -PickerGrid.space / 2).contains(point) else { continue }
            let place = CGPoint(x: min(max((point.x - tile.minX) / tile.width, 0.001), 0.999), y: min(max((point.y - tile.minY) / tile.height, 0.001), 0.999))
            guard let index = layout.zones(tall: metrics.tall).firstIndex(where: { $0.contains(place) }) else { return nil }
            return (layout, index)
        }
        return nil
    }
}

/// The layouts, while a window is over the notch.
struct WindowPicker: View {
    @ObservedObject var windows: Windows
    var window: OtherWindow
    var grid: PickerGrid
    var tint: Color
    var cascade: Bool
    var speed: Double
    @LocalState private var appeared = false

    var body: some View {
        let target = windows.target
        ZStack(alignment: .topLeading) {
            HStack(spacing: 6) {
                if let icon = window.app?.icon { Image(nsImage: icon).resizable().frame(width: 18, height: 18) }
                Text(window.name).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.85)).lineLimit(1)
            }
            .frame(width: (grid.size.width - grid.metrics.notchWidth) / 2 - PickerGrid.side - 6, height: grid.metrics.header, alignment: .leading)
            .padding(.leading, PickerGrid.side)
            ForEach(Array(grid.layouts.enumerated()), id: \.element.id) { i, layout in
                let tile = grid.tile(i)
                LayoutPicture(zones: layout.zones(tall: grid.metrics.tall), lit: target?.layout == layout ? target?.index : nil, tint: tint)
                    .frame(width: tile.width, height: tile.height)
                    .scaleEffect(target?.layout == layout ? 1.06 : 1)
                    .reveal(Double(i % PickerGrid.columns) * 0.5 + Double(i / PickerGrid.columns), shown: appeared || !cascade, speed: speed)
                    .offset(x: tile.minX, y: tile.minY)
            }
            Text(target.map { WindowLayout.name($0.layout.zones(tall: $0.tall)[$0.index]) } ?? L("Larga a janela onde a queres", "Drop the window where you want it"))
                .font(.system(size: 12, weight: target == nil ? .medium : .semibold)).foregroundStyle(target == nil ? .white.opacity(0.6) : .white)
                .frame(width: grid.size.width, height: PickerGrid.caption).offset(y: grid.size.height - PickerGrid.caption)
        }
        .frame(width: grid.size.width, height: grid.size.height, alignment: .topLeading)
        .animation(GlassKnob.spring, value: target)
        .onAppear { appeared = true }
        .allowsHitTesting(false)
    }
}

/// A small display, divided.
struct LayoutPicture: View {
    var zones: [CGRect]
    var lit: Int?
    var tint: Color
    var body: some View {
        GeometryReader { geo in
            let gap: CGFloat = 4
            ForEach(Array(zones.enumerated()), id: \.offset) { i, zone in
                let frame = CGRect(x: zone.minX * (geo.size.width + gap), y: zone.minY * (geo.size.height + gap),
                                   width: zone.width * (geo.size.width + gap) - gap, height: zone.height * (geo.size.height + gap) - gap)
                let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
                ZStack {
                    Plain(shape, amount: 1.7)
                    shape.strokeBorder(.white.opacity(0.14), lineWidth: 0.7)
                    if i == lit { Glass(shape, tint: tint).transition(.opacity) }
                }
                .frame(width: frame.width, height: frame.height).offset(x: frame.minX, y: frame.minY)
            }
        }
    }
}

// MARK: On the display

/// The two windows that appear over the display: where the window will go, and what could fill the rest.
final class WindowOverlays {
    private let windows: Windows
    private let media: Media, settings: Settings
    private var preview: NSPanel?
    private var chooser: NSPanel?
    private var observers: [AnyCancellable] = []

    init(windows: Windows, media: Media, settings: Settings) {
        self.windows = windows
        self.media = media
        self.settings = settings
        windows.$target.receive(on: DispatchQueue.main).sink { [weak self] in self?.show($0) }.store(in: &observers)
        windows.$offer.receive(on: DispatchQueue.main).sink { [weak self] in self?.show($0) }.store(in: &observers)
    }

    private func show(_ target: Windows.Target?) {
        guard let target else {
            // After the zone has faded out, unless another one appeared meanwhile.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                if self?.windows.target == nil { self?.preview?.orderOut(nil) }
            }
            return
        }
        let panel = preview ?? make(NotchStyled.plain(media: media, settings: settings) { [windows] in ZonePreview(windows: windows) }, clicks: false)
        preview = panel
        let frame = target.area.flipped
        if panel.frame != frame { panel.setFrame(frame, display: true) }
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    private func show(_ offer: Windows.Offer?) {
        guard let offer else { chooser?.orderOut(nil); return }
        let panel = chooser ?? make(NotchStyled.plain(media: media, settings: settings) { [windows] in WindowChooser(windows: windows) }, clicks: true)
        chooser = panel
        panel.setFrame(offer.frame.flipped, display: true)
        panel.orderFrontRegardless()
        panel.makeKey() // for Esc
    }

    private func make<V: View>(_ view: V, clicks: Bool) -> NSPanel {
        let panel = OverlayPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.escape = { [weak self] in self?.windows.dismiss() }
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.ignoresMouseEvents = !clicks
        panel.animationBehavior = .none
        let host = FirstMouseHostingView(rootView: view)
        host.sizingOptions = []
        host.safeAreaRegions = []
        panel.contentView = host
        return panel
    }

    private final class OverlayPanel: NSPanel {
        var escape: () -> Void = {}
        override var canBecomeKey: Bool { !ignoresMouseEvents }
        override func cancelOperation(_ sender: Any?) { escape() }
        override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    }
}

extension CGRect {
    /// Between the coordinates of the window system (from the top) and those of AppKit (from the bottom).
    var flipped: CGRect {
        CGRect(x: minX, y: (NSScreen.screens.first?.frame.maxY ?? 0) - maxY, width: width, height: height)
    }
}
extension CGPoint {
    var flipped: CGPoint { CGPoint(x: x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - y) }
}

/// Glass over the zone where the window will go, with the rest of the layout in outline.
private struct ZonePreview: View {
    @ObservedObject var windows: Windows
    @Environment(\.accent) private var accent
    @Environment(\.accessibilityReduceMotion) private var still
    @LocalState private var last: Windows.Target? // still drawn while it fades out

    var body: some View {
        let shown = windows.target ?? last
        ZStack(alignment: .topLeading) {
            if let shown {
                let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
                ForEach(Array(shown.frames.enumerated()), id: \.offset) { _, frame in
                    shape.strokeBorder(.white.opacity(0.35), style: StrokeStyle(lineWidth: 1.5, dash: [7, 6]))
                        .frame(width: frame.width, height: frame.height)
                        .offset(x: frame.minX - shown.area.minX, y: frame.minY - shown.area.minY)
                }
                .id(shown.layout.id).transition(.opacity)
                ZStack {
                    GlassBehind(shape: shape)
                    shape.fill(accent.opacity(0.2))
                    shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.8), accent.opacity(0.6), .white.opacity(0.45)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 2)
                }
                .frame(width: shown.frame.width, height: shown.frame.height)
                .offset(x: shown.frame.minX - shown.area.minX, y: shown.frame.minY - shown.area.minY)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .opacity(windows.target == nil ? 0 : 1)
        .animation(still ? nil : .spring(response: 0.34, dampingFraction: 0.82), value: shown)
        .animation(.easeOut(duration: 0.22), value: windows.target == nil)
        .onChange(of: windows.target) { _, new in if let new { last = new } }
        .allowsHitTesting(false)
    }
}

/// The other windows, to choose which one goes in the next free zone.
struct WindowChooser: View {
    @ObservedObject var windows: Windows

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        ZStack {
            if let offer = windows.offer {
                VStack(spacing: 12) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(L("O que fica aqui?", "What goes here?")).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                        Spacer(minLength: 0)
                        Button(action: windows.dismiss) { Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).frame(width: 14, height: 14) }
                            .help(L("Deixar vazio (Esc)", "Leave empty (Esc)")).accessibilityLabel(L("Deixar vazio", "Leave empty"))
                    }
                    ScrollView {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 128, maximum: 190), spacing: 10)], spacing: 10) {
                            ForEach(offer.windows) { window in Tile(window: window) { windows.choose(window) } }
                        }
                        .padding(2)
                    }
                    .scrollIndicators(.never)
                }
                .padding(18)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background {
            ZStack {
                GlassBehind(shape: shape)
                shape.fill(.black.opacity(0.55))
                shape.strokeBorder(.white.opacity(0.22), lineWidth: 1)
            }
        }
        .clipShape(shape)
    }

    private struct Tile: View {
        var window: OtherWindow
        var action: () -> Void
        var body: some View {
            Button(action: action) {
                VStack(spacing: 7) {
                    Image(nsImage: window.app?.icon ?? NSImage()).resizable().frame(width: 44, height: 44)
                    VStack(spacing: 1) {
                        Text(window.title.isEmpty ? window.name : window.title).font(.system(size: 12, weight: .medium)).foregroundStyle(.white).lineLimit(1).truncationMode(.middle)
                        if !window.title.isEmpty, window.title != window.name { Text(window.name).font(.system(size: 10)).foregroundStyle(.white.opacity(0.55)).lineLimit(1) }
                    }
                }
                .padding(.horizontal, 10).frame(maxWidth: .infinity).frame(height: 104)
            }
            .buttonStyle(GlassPress(shape: RoundedRectangle(cornerRadius: 14, style: .continuous), glass: false, rest: 0.8, swell: 1.03))
        }
    }
}

// MARK: Settings

struct WindowSettings: View {
    @ObservedObject var settings: Settings
    var windows: Windows
    @Environment(\.accent) private var accent
    @LocalState private var allowed = true

    var body: some View {
        Page {
            Card(footer: L("Arrasta uma janela até ao notch e larga-a na divisão que quiseres. Se a arrastares para fora, volta ao tamanho que tinha.",
                           "Drag a window to the notch and drop it in the zone you want. Drag it out and it goes back to its size.")) {
                Toggle(L("Arrumar janelas no notch", "Arrange windows from the notch"), isOn: $settings.prefs.windows)
                if settings.prefs.windows, !allowed {
                    Row(L("Falta autorizar o Notch a mover janelas", "Notch still needs permission to move windows")) {
                        Button(L("Autorizar", "Allow")) { windows.requestAccess() }.buttonStyle(.notchMain)
                    }
                }
            }
            if settings.prefs.windows {
                Card(L("Divisões", "Layouts"), footer: L("Clica para mostrar ou esconder.", "Click to show or hide.")) {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: 4), spacing: 14) {
                        ForEach(WindowLayout.all) { layout in
                            let on = !settings.prefs.hiddenLayouts.contains(layout.id)
                            Button { toggle(layout) } label: {
                                LayoutPicture(zones: layout.zones, lit: nil, tint: accent).frame(height: 62).opacity(on ? 1 : 0.35)
                                    .overlay(alignment: .bottomTrailing) {
                                        if on { Image(systemName: "checkmark.circle.fill").font(.system(size: 15)).foregroundStyle(.black, accent).offset(x: 4, y: 4) }
                                    }
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(layout.zones.map(WindowLayout.name).joined(separator: ", ")).accessibilityAddTraits(on ? .isSelected : [])
                        }
                    }
                    .padding(.vertical, 6)
                }
                Card(footer: L("O macOS também pode encher o ecrã com uma janela arrastada para o topo. Para ficar só o Notch, desliga \u{201C}Arrastar janelas para a barra de menus para que preencham o ecrã\u{201D} em Definições do Sistema → Secretária e Dock.",
                               "macOS can also fill the screen with a window dragged to the top. To leave only Notch, turn off \u{201C}Drag windows to menu bar to fill screen\u{201D} in System Settings → Desktop & Dock.")) {
                    Row(L("Espaço entre janelas", "Space between windows")) {
                        Dial(title: L("Espaço entre janelas", "Space between windows"), value: $settings.prefs.windowGap, range: 0...24, step: 2) { "\(Int($0)) pt" }
                    }
                    Toggle(L("Sugerir janelas para o resto do ecrã", "Suggest windows for the rest of the screen"), isOn: $settings.prefs.fillRest)
                }
            }
        }
        .onAppear { allowed = windows.allowed }
        .onReceive(Timer.publish(every: 1.5, on: .main, in: .common).autoconnect()) { _ in allowed = windows.allowed }
    }

    /// At least one stays.
    private func toggle(_ layout: WindowLayout) {
        if let i = settings.prefs.hiddenLayouts.firstIndex(of: layout.id) { settings.prefs.hiddenLayouts.remove(at: i) }
        else if WindowLayout.shown(settings.prefs).count > 1 { settings.prefs.hiddenLayouts.append(layout.id) } else { NSSound.beep() }
    }
}
