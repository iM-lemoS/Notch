import AppKit
import SwiftUI

// Glass: light caught by the edges, a lens that swells under the finger, and what is behind showing through.
// Behind the panel and inside the lens it is the glass of macOS 26; before that, the closest macOS has.

/// Surface of glass. On macOS 26 it is Apple's, which bends what is under it; the light on the rim is added on top.
struct Glass<S: InsettableShape>: View {
    var shape: S
    var tint: Color?
    var amount = 1.0 // 0: nothing there

    init(_ shape: S, tint: Color? = nil, amount: Double = 1) {
        self.shape = shape
        self.tint = tint
        self.amount = amount
    }

    var body: some View {
        ZStack {
            if #available(macOS 26.0, *), amount > 0 { Color.clear.glassEffect(.clear, in: shape) }
            if let tint {
                // Solid enough for the black text on it.
                shape.fill(tint.opacity(0.86))
                shape.fill(LinearGradient(colors: [.white.opacity(0.4), .white.opacity(0.03), .black.opacity(0.14)], startPoint: .top, endPoint: .bottom))
            } else {
                shape.fill(LinearGradient(colors: [.white.opacity(0.11), .white.opacity(0.035)], startPoint: .top, endPoint: .bottom))
            }
            shape.inset(by: 1).stroke(LinearGradient(colors: [.white.opacity(tint == nil ? 0.22 : 0.5), .clear, .white.opacity(0.1)], startPoint: .top, endPoint: .bottom), lineWidth: 2)
                .blur(radius: 1.6).clipShape(shape)
            shape.strokeBorder(LinearGradient(stops: [.init(color: .white.opacity(tint == nil ? 0.4 : 0.55), location: 0), .init(color: .white.opacity(0.1), location: 0.35),
                                                      .init(color: .white.opacity(0.05), location: 0.65), .init(color: .white.opacity(0.26), location: 1)],
                                              startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.7)
        }
        .opacity(min(amount, 1))
        .brightness(amount > 1 ? (amount - 1) * 0.12 : 0)
        .allowsHitTesting(false)
    }
}

/// Quiet surface for what is read: cards, lists and secondary buttons. Glass everywhere would be tiring.
struct Plain<S: Shape>: View {
    var shape: S
    var amount = 1.0
    init(_ shape: S, amount: Double = 1) {
        self.shape = shape
        self.amount = amount
    }
    var body: some View { shape.fill(.white.opacity(0.085 * amount)).allowsHitTesting(false) }
}

/// The part of a slider or a switch that is held: solid at rest, a lens while it is pressed.
struct GlassKnob: View {
    var pressed: Bool
    var body: some View {
        ZStack {
            if pressed {
                Glass(Capsule()).transition(.opacity)
            }
            Capsule().fill(LinearGradient(colors: [.white, Color(white: 0.86)], startPoint: .top, endPoint: .bottom)).opacity(pressed ? 0 : 1)
        }
        .shadow(color: .black.opacity(0.35), radius: pressed ? 4 : 1.5, y: 1)
    }
    static let spring = Animation.spring(response: 0.32, dampingFraction: 0.58)
}

/// What is behind the window, seen through glass.
struct GlassBehind<S: Shape>: View {
    var shape: S
    var body: some View {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency { shape.fill(.black) } else if #available(macOS 26.0, *) {
            Color.clear.glassEffect(.clear, in: shape)
        } else {
            BlurBehind(material: .hudWindow).clipShape(shape)
        }
    }
}

struct BlurBehind: NSViewRepresentable {
    var material: NSVisualEffectView.Material
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = .behindWindow
        view.state = .active // also while another app is in front
        view.appearance = NSAppearance(named: .darkAqua)
        return view
    }
    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

/// The light that runs along the lower edge of the panel.
struct GlassEdge: View {
    var shape: NotchShape
    var body: some View {
        shape.stroke(LinearGradient(stops: [.init(color: .white.opacity(0.75), location: 0), .init(color: .white.opacity(0.18), location: 0.3),
                                            .init(color: .white.opacity(0.1), location: 0.65), .init(color: .white.opacity(0.55), location: 1)], startPoint: .leading, endPoint: .trailing), lineWidth: 1.6)
            .overlay { shape.stroke(.white.opacity(0.22), lineWidth: 5).blur(radius: 4) }
            .clipShape(shape)
            .mask(LinearGradient(stops: [.init(color: .clear, location: 0.2), .init(color: .black, location: 0.9)], startPoint: .top, endPoint: .bottom))
            .allowsHitTesting(false)
    }
}

/// Glass that lights up where the pointer is and swells when pressed.
struct GlassPress<S: InsettableShape>: ButtonStyle {
    var shape: S
    var tint: Color?
    var glass = true // or a quiet surface
    var rest = 1.0 // how visible it is without the pointer
    var swell = 1.05

    func makeBody(configuration: Configuration) -> some View { makeBody(configuration: configuration, label: configuration.label) }
    func makeBody<L: View>(configuration: Configuration, label: L) -> some View { Face(label: label, pressed: configuration.isPressed, style: self) }

    private struct Face<L: View>: View {
        var label: L
        var pressed: Bool
        var style: GlassPress
        @Environment(\.accessibilityReduceMotion) private var still
        @Environment(\.isEnabled) private var enabled
        @LocalState private var pointer: CGPoint?

        var body: some View {
            label
                .background {
                    let amount = pressed ? 1.8 : pointer != nil ? 1.4 : style.rest
                    Group { if style.glass { Glass(style.shape, tint: style.tint, amount: amount) } else { Plain(style.shape, amount: amount * 1.5) } }
                        .overlay {
                            if let pointer, style.glass {
                                GeometryReader { geo in
                                    RadialGradient(colors: [.white.opacity(0.28), .clear], center: UnitPoint(x: pointer.x / max(geo.size.width, 1), y: pointer.y / max(geo.size.height, 1)),
                                                   startRadius: 0, endRadius: max(geo.size.height, 24))
                                }
                                .clipShape(style.shape).allowsHitTesting(false).transition(.opacity)
                            }
                        }
                }
                .contentShape(style.shape)
                .scaleEffect(pressed && !still ? style.swell : 1)
                .opacity(enabled ? 1 : 0.4)
                .onContinuousHover { phase in
                    if case .active(let place) = phase { pointer = place } else { pointer = nil }
                }
                .animation(.easeOut(duration: 0.18), value: pointer == nil)
                .animation(GlassKnob.spring, value: pressed)
        }
    }
}
