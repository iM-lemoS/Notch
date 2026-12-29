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
    var content: Content

    init(media: Media, settings: Settings, @ViewBuilder content: () -> Content) {
        self.media = media
        self.settings = settings
        self.content = content()
    }

    var body: some View {
        let tint = Color(nsColor: settings.prefs.artworkTint ? media.tint : settings.tint)
        content
            .environment(\.accent, tint)
            .tint(tint)
            .toggleStyle(NotchToggle())
            .buttonStyle(NotchButton())
            .background { WindowGlow(tint: tint).ignoresSafeArea() }
            .environment(\.colorScheme, .dark)
            .animation(.smooth(duration: Swap.duration), value: tint)
    }
}

private struct WindowGlow: View {
    var tint: Color
    var body: some View {
        GeometryReader { geo in
            Color.black.overlay {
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
        backgroundColor = .black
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
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.white.opacity(0.08)))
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
    @Environment(\.accent) private var accent
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 14) {
                configuration.label
                Spacer(minLength: 0)
                Capsule().fill(configuration.isOn ? accent : .white.opacity(0.18)).frame(width: 36, height: 21)
                    .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                        Circle().fill(configuration.isOn ? .black.opacity(0.85) : .white.opacity(0.9)).padding(3)
                    }
                    .animation(.spring(response: 0.25, dampingFraction: 0.8), value: configuration.isOn)
            }
            .opacity(enabled ? 1 : 0.4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.switch) }
    }
}

struct NotchButton: ButtonStyle {
    var main = false // the one to press
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, main: main) }

    private struct Face: View {
        let configuration: Configuration
        var main: Bool
        @Environment(\.accent) private var accent
        @Environment(\.isEnabled) private var enabled
        @LocalState private var hover = false

        var body: some View {
            configuration.label
                .font(.system(size: 12, weight: main ? .semibold : .medium)).foregroundStyle(main ? .black : .white.opacity(0.92)).lineLimit(1)
                .padding(.horizontal, 13).frame(minHeight: 27)
                .background(Capsule().fill(main ? accent : .white.opacity(hover ? 0.2 : 0.12)))
                .brightness(main && hover ? 0.08 : 0)
                .opacity(enabled ? configuration.isPressed ? 0.7 : 1 : 0.4)
                .contentShape(Capsule())
                .onHover { hover = $0 }
        }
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
                Button { selection = option.value } label: {
                    Text(option.name).font(.system(size: 12, weight: on ? .semibold : .medium)).foregroundStyle(on ? .black : .white.opacity(0.75))
                        .fixedSize().padding(.horizontal, 11).frame(height: 23)
                        .background(Capsule().fill(on ? accent : .clear)).contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2).background(Capsule().fill(.white.opacity(0.1)))
        .animation(.easeOut(duration: 0.15), value: selection)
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
        .background(Capsule().fill(.white.opacity(0.12))).contentShape(Capsule())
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
            TrackBar(fraction: (value - range.lowerBound) / (range.upperBound - range.lowerBound), tint: accent, height: 6, live: true) { fraction in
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
