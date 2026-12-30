import AppKit
import SwiftUI

// The look of the notch, for the windows: black, with the accent color rising from below, and the same bars and rounded cards.

private struct AccentKey: EnvironmentKey { static let defaultValue = Color(red: 0.45, green: 0.85, blue: 0.75) }
extension EnvironmentValues {
    var accent: Color {
        get { self[AccentKey.self] }
        set { self[AccentKey.self] = newValue }
    }
}

/// Wraps what is inside a window. The accent color follows the notch, even when it comes from the cover.
struct NotchStyled<Content: View>: View {
    @ObservedObject var media: Media
    @ObservedObject var settings: Settings
    var backdrop = true
    var content: Content

    init(media: Media, settings: Settings, @ViewBuilder content: () -> Content) {
        self.media = media
        self.settings = settings
        self.content = content()
    }

    /// Without the background, for what draws its own.
    static func plain(media: Media, settings: Settings, @ViewBuilder content: () -> Content) -> NotchStyled {
        var view = NotchStyled(media: media, settings: settings, content: content)
        view.backdrop = false
        return view
    }

    var body: some View {
        let tint = Color(nsColor: settings.prefs.artworkTint ? media.tint : settings.tint)
        content
            .environment(\.accent, tint)
            .tint(tint)
            .toggleStyle(NotchToggle())
            .buttonStyle(NotchButton())
            .background { if backdrop { WindowBackdrop(tint: tint, glass: settings.prefs.background == .glass, strength: settings.prefs.backgroundStrength).ignoresSafeArea() } }
            .environment(\.colorScheme, .dark)
            .animation(.smooth(duration: Swap.duration), value: tint)
    }
}

private struct WindowBackdrop: View {
    var tint: Color
    var glass: Bool
    var strength: Double
    var body: some View {
        GeometryReader { geo in
            ZStack {
                if glass, !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency { GlassBehind(shape: Rectangle()) }
                Color.black.opacity(glass && !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency ? 1 - 0.75 * strength : 1)
            }
            .overlay {
                tint.mask {
                    ZStack {
                        RadialGradient(colors: [.black.opacity(0.3), .clear], center: .bottomLeading, startRadius: 0, endRadius: geo.size.width * 0.7)
                        RadialGradient(colors: [.black.opacity(0.14), .clear], center: .bottomTrailing, startRadius: 0, endRadius: geo.size.width * 0.5)
                    }
                }
            }
        }
    }
}

extension NSWindow {
    /// Black up to the top edge, like the notch, whatever the appearance of the Mac.
    func styleLikeNotch() {
        styleMask.insert(.fullSizeContentView)
        titlebarAppearsTransparent = true
        titleVisibility = .hidden
        backgroundColor = .clear
        isOpaque = false
        appearance = NSAppearance(named: .darkAqua)
    }
}

// MARK: Cards

/// Column of cards that scrolls.
struct Page<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) { content }
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 22).padding(.bottom, 24)
        }
        .scrollIndicators(.never) // so that every page has the same width
    }
}

/// Group of rows, with a line between them.
struct Card<Content: View>: View {
    var title: String?
    var footer: String?
    var content: Content

    init(_ title: String? = nil, footer: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.footer = footer
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let title { Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.55)).padding(.leading, 4).accessibilityAddTraits(.isHeader) }
            _VariadicView.Tree(CardRows()) { content }
                .background(Plain(RoundedRectangle(cornerRadius: 16, style: .continuous)))
            if let footer {
                Text(footer).font(.system(size: 11)).foregroundStyle(.white.opacity(0.5)).lineSpacing(1.5)
                    .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)
            }
        }
    }
}

private struct CardRows: _VariadicView_MultiViewRoot {
    func body(children: _VariadicView.Children) -> some View {
        VStack(spacing: 0) {
            ForEach(children) { child in
                child.frame(maxWidth: .infinity, minHeight: 24, alignment: .leading).padding(.horizontal, 14).padding(.vertical, 8)
                if child.id != children.last?.id { Rectangle().fill(.white.opacity(0.07)).frame(height: 1).padding(.leading, 14) }
            }
        }
        .font(.system(size: 13))
    }
}

/// Name on the left, control on the right.
struct Row<Control: View>: View {
    var title: String
    var control: Control
    init(_ title: String, @ViewBuilder control: () -> Control) {
        self.title = title
        self.control = control()
    }
    var body: some View {
        HStack(spacing: 14) {
            Text(title).fixedSize(horizontal: false, vertical: true).layoutPriority(1)
            Spacer(minLength: 0)
            control
        }
    }
}

// MARK: Controls

struct NotchToggle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: { configuration.label }
            .buttonStyle(Switch(on: configuration.isOn))
            .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.switch) }
    }

    private struct Switch: ButtonStyle {
        var on: Bool
        @Environment(\.accent) private var accent
        @Environment(\.isEnabled) private var enabled

        func makeBody(configuration: Configuration) -> some View {
            let pressed = configuration.isPressed
            HStack(spacing: 14) {
                configuration.label
                Spacer(minLength: 0)
                Groove(shape: Capsule(), tint: on ? accent : nil).frame(width: 44, height: 23)
                    .overlay(alignment: on ? .trailing : .leading) {
                        GlassKnob(pressed: pressed).frame(width: pressed ? 34 : 25, height: pressed ? 27 : 18).padding(.horizontal, pressed ? -2 : 2.5)
                    }
                    .animation(GlassKnob.spring, value: on)
                    .animation(GlassKnob.spring, value: pressed)
            }
            .opacity(enabled ? 1 : 0.4)
            .contentShape(Rectangle())
        }
    }
}

/// The channel in which a knob slides: sunk into the glass.
struct Groove<S: InsettableShape>: View {
    var shape: S
    var tint: Color?
    var body: some View {
        ZStack {
            shape.fill(Color.white.opacity(0.13).shadow(.inner(color: .black.opacity(0.55), radius: 2, y: 1)))
            shape.fill((tint ?? .clear).shadow(.inner(color: .black.opacity(0.3), radius: 2, y: 1))).opacity(tint == nil ? 0 : 1)
            shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.06), .white.opacity(0.28)], startPoint: .top, endPoint: .bottom), lineWidth: 0.6)
        }
    }
}

struct NotchButton: ButtonStyle {
    var main = false // the one to press
    @Environment(\.accent) private var accent

    func makeBody(configuration: Configuration) -> some View {
        GlassPress(shape: Capsule(), tint: main ? accent : nil, glass: main).makeBody(configuration: configuration, label: configuration.label
            .font(.system(size: 12, weight: main ? .semibold : .medium)).foregroundStyle(main ? .black : .white.opacity(0.92)).lineLimit(1)
            .padding(.horizontal, 13).frame(minHeight: 27))
    }
}

extension ButtonStyle where Self == NotchButton {
    static var notch: NotchButton { NotchButton() }
    static var notchMain: NotchButton { NotchButton(main: true) }
}

/// One of a few options: side by side when they fit, in a menu when they do not.
struct Choice<Value: Hashable>: View {
    var title: String
    @Binding var selection: Value
    var options: [(value: Value, name: String)]
    @Namespace private var space
    @Environment(\.accent) private var accent
    @Environment(\.isEnabled) private var enabled

    init(_ title: String, _ selection: Binding<Value>, _ options: [(value: Value, name: String)]) {
        self.title = title
        _selection = selection
        self.options = options
    }

    var body: some View {
        Row(title) {
            ViewThatFits(in: .horizontal) {
                if options.count <= 4 { segments }
                menu
            }
        }
        .opacity(enabled ? 1 : 0.4)
        .accessibilityRepresentation {
            Picker(title, selection: $selection) { ForEach(options, id: \.value) { Text($0.name).tag($0.value) } }
        }
    }

    private var segments: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.value) { option in
                let on = option.value == selection
                Button { withAnimation(GlassKnob.spring) { selection = option.value } } label: {
                    Text(option.name).font(.system(size: 12, weight: on ? .semibold : .medium)).foregroundStyle(on ? .black : .white.opacity(0.75))
                        .fixedSize().padding(.horizontal, 11).frame(height: 23)
                        .background { if on { Glass(Capsule(), tint: accent).matchedGeometryEffect(id: "selected", in: space) } }.contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2).background(Groove(shape: Capsule()))
    }

    private var menu: some View {
        Menu {
            Picker(title, selection: $selection) { ForEach(options, id: \.value) { Text($0.name).tag($0.value) } }.pickerStyle(.inline).labelsHidden()
        } label: { MenuFace(text: options.first { $0.value == selection }?.name ?? "") }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
    }
}

struct MenuFace: View {
    var text: String
    var body: some View {
        HStack(spacing: 6) {
            Text(text).font(.system(size: 12, weight: .medium))
            Image(systemName: "chevron.up.chevron.down").font(.system(size: 8, weight: .bold)).foregroundStyle(.white.opacity(0.5))
        }
        .foregroundStyle(.white.opacity(0.92)).padding(.horizontal, 12).frame(height: 27)
        .background(Plain(Capsule(), amount: 1.5)).contentShape(Capsule())
    }
}

/// The bar of the notch, with its value next to it.
struct Dial: View {
    var title: String
    @Binding var value: Double
    var range: ClosedRange<Double>
    var step: Double
    var width: CGFloat = 170
    var room: CGFloat = 52
    var format: (Double) -> String
    @Environment(\.accent) private var accent
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        HStack(spacing: 12) {
            TrackBar(fraction: (value - range.lowerBound) / (range.upperBound - range.lowerBound), tint: accent, height: 6, live: true, knob: true) { fraction in
                let new = ((range.lowerBound + fraction * (range.upperBound - range.lowerBound)) / step).rounded() * step
                value = min(max(new, range.lowerBound), range.upperBound)
            }
            .frame(width: width)
            Text(format(value)).font(.system(size: 12, weight: .medium).monospacedDigit()).foregroundStyle(.white.opacity(0.6)).lineLimit(1).frame(width: room, alignment: .trailing)
        }
        .opacity(enabled ? 1 : 0.4)
        .accessibilityRepresentation { Slider(value: $value, in: range, step: step) { Text(title) }.accessibilityValue(format(value)) }
    }
}

/// Removes a line from a list.
struct RemoveButton: View {
    var help: String
    var label: String
    var action: () -> Void
    var body: some View {
        Button(action: action) { Image(systemName: "xmark.circle.fill").font(.system(size: 14)).foregroundStyle(.white.opacity(0.4)) }
            .buttonStyle(.plain).help(help).accessibilityLabel(label)
    }
}
