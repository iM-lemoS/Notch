import AppKit
import SwiftUI

// No SDK 27 `@State` é um macro que só vem com o Xcode completo; o alias usa o
// property wrapper diretamente e deixa compilar só com as Command Line Tools.
typealias LocalState = SwiftUI.State

/// Medidas de um ecrã: com notch físico, ou com uma "pílula" simulada.
struct Metrics: Equatable {
    var hasNotch: Bool
    var gap: CGFloat       // largura do notch físico (ou do título, sem notch)
    var barHeight: CGFloat

    static let expanded = CGSize(width: 400, height: 168)
    static let canvas = CGSize(width: 460, height: 230)

    var wing: CGFloat { barHeight + 6 }
    var contentTop: CGFloat { (hasNotch ? barHeight : 10) + 8 }
    var expandedSize: CGSize {
        CGSize(width: max(Metrics.expanded.width, gap + 120),
               height: Metrics.expanded.height + (hasNotch ? barHeight : 10))
    }
}

final class NotchState: ObservableObject {
    @Published var expanded = false
    @Published var fullscreen = false
    @Published var metrics: Metrics
    init(metrics: Metrics) { self.metrics = metrics }

    func compactSize(hasTrack: Bool) -> CGSize {
        if metrics.hasNotch {
            return CGSize(width: metrics.gap + (hasTrack ? metrics.wing * 2 : 0), height: metrics.barHeight)
        }
        guard hasTrack, !fullscreen else { return .zero }
        return CGSize(width: metrics.gap + metrics.wing * 2, height: metrics.barHeight)
    }
}

struct NotchShape: Shape {
    var ear: CGFloat
    var radius: CGFloat
    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(ear, radius) }
        set { ear = newValue.first; radius = newValue.second }
    }

    // As "orelhas" côncavas saem para fora do retângulo, encostadas ao topo do ecrã.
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

/// Uma só hierarquia para os dois estados: a capa e as barrinhas viajam entre o notch e o
/// painel, e o resto do conteúdo tem tamanho fixo e é revelado pela forma a crescer.
struct NotchView: View {
    @ObservedObject var state: NotchState
    @ObservedObject var media: Media
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Phase: Equatable { var open: Bool; var size: CGSize }

    var body: some View {
        let open = state.expanded
        let metrics = state.metrics
        let compact = state.compactSize(hasTrack: media.track != nil)
        let hidden = !open && compact.width == 0
        // Escondida, a pílula mantém a largura e recolhe para cima do ecrã.
        let size = open ? metrics.expandedSize
            : hidden ? CGSize(width: metrics.gap + metrics.wing * 2, height: 0) : compact
        let shape = NotchShape(ear: open ? 10 : 5, radius: open ? 28 : 10)
        let top = metrics.contentTop

        // Fundo e conteúdo são camadas sobre um retângulo com o tamanho exato, para que
        // nada lá dentro o impeça de encolher até desaparecer.
        Color.clear
            .frame(width: size.width, height: size.height)
            .background {
                shape.fill(.black)
                    .shadow(color: .black.opacity(open ? 0.45 : 0), radius: open ? 14 : 0, y: open ? 5 : 0)
            }
            .overlay {
                Color.clear
                    .overlay(alignment: .top) {
                        if open {
                            Expanded(media: media, reduceMotion: reduceMotion)
                                .padding(.top, top)
                                .frame(width: metrics.expandedSize.width, height: metrics.expandedSize.height, alignment: .top)
                                .transition(.asymmetric(insertion: .identity,
                                                        removal: .opacity.animation(.easeOut(duration: 0.1))))
                        } else if let track = media.track, !metrics.hasNotch, !hidden {
                            Text(track.title).font(.system(size: 11, weight: .medium)).lineLimit(1)
                                .foregroundStyle(.white.opacity(0.9))
                                .frame(width: metrics.gap, height: metrics.barHeight)
                                .transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.2).delay(0.14)),
                                                        removal: .opacity.animation(.easeOut(duration: 0.06))))
                        }
                    }
                    .clipShape(shape)
            }
            .overlay(alignment: .topLeading) {
                if media.track != nil {
                    let side = open ? Expanded.artwork : metrics.barHeight - 12
                    Button(action: media.openSource) { Artwork(image: media.artwork, side: side) }
                        .buttonStyle(.plain).help("Abrir a app que está a tocar")
                        .offset(x: open ? Expanded.inset : (metrics.wing - side) / 2,
                                y: open ? top : hidden ? -metrics.barHeight : 6)
                        .opacity(hidden ? 0 : 1)
                        .transition(.opacity)
                }
            }
            .overlay(alignment: .topTrailing) {
                if let track = media.track {
                    let bars = CGSize(width: 18, height: 15)
                    Bars(playing: track.playing, color: media.tint)
                        .frame(width: bars.width, height: bars.height)
                        .offset(x: open ? -Expanded.inset : -(metrics.wing - bars.width) / 2,
                                y: open ? top + (Expanded.artwork - bars.height) / 2
                                    : hidden ? -metrics.barHeight : (metrics.barHeight - bars.height) / 2)
                        .opacity(hidden ? 0 : 1)
                        .transition(.opacity)
                }
            }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(motion(open: open), value: Phase(open: open, size: size))
        .environment(\.colorScheme, .dark)
    }

    /// Abre com um ligeiro ressalto; fecha mais depressa e sem ressalto.
    private func motion(open: Bool) -> Animation {
        if reduceMotion { return .easeInOut(duration: 0.2) }
        return open ? .spring(response: 0.42, dampingFraction: 0.76) : .spring(response: 0.34, dampingFraction: 0.95)
    }
}

/// Entrada em sequência: cada linha desce e aparece um pouco depois da anterior.
private struct Reveal: ViewModifier {
    var hidden: Bool
    func body(content: Content) -> some View {
        content.opacity(hidden ? 0 : 1).offset(y: hidden ? -10 : 0)
            .scaleEffect(hidden ? 0.94 : 1, anchor: .top)
    }
}

private extension View {
    func reveal(_ order: Double, shown: Bool, reduceMotion: Bool) -> some View {
        modifier(Reveal(hidden: !shown && !reduceMotion))
            .animation(.spring(response: 0.38, dampingFraction: 0.85).delay(0.09 + order * 0.055), value: shown)
    }
}

struct Artwork: View {
    var image: NSImage?
    var side: CGFloat
    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                Color.white.opacity(0.12)
                Image(systemName: "waveform").font(.system(size: side * 0.4)).foregroundStyle(.white.opacity(0.6))
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: side * 0.2, style: .continuous))
    }
}

/// Conteúdo do painel aberto. A capa e as barrinhas são desenhadas pela NotchView.
struct Expanded: View {
    static let artwork: CGFloat = 60
    static let inset: CGFloat = 22

    @ObservedObject var media: Media
    var reduceMotion: Bool
    @LocalState private var shown = false

    var body: some View {
        content.onAppear { shown = true }
    }

    @ViewBuilder private var content: some View {
        if let track = media.track {
            VStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(track.title).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                    if !track.artist.isEmpty {
                        Text(track.artist).font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
                    }
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: Expanded.artwork, maxHeight: Expanded.artwork, alignment: .leading)
                .padding(.leading, Expanded.artwork + 14).padding(.trailing, 32)
                .reveal(0, shown: shown, reduceMotion: reduceMotion)

                Progress(track: track, tint: Color(nsColor: media.tint), seek: media.seek)
                    .reveal(1, shown: shown, reduceMotion: reduceMotion)

                HStack(spacing: 18) {
                    ControlButton(symbol: "backward.fill", label: "Anterior", action: media.previous)
                    ControlButton(symbol: "gobackward.10", label: "Recuar 10 segundos") { media.skip(-10) }
                    ControlButton(symbol: track.playing ? "pause.fill" : "play.fill",
                                  label: track.playing ? "Pausa" : "Reproduzir", size: 22, action: media.toggle)
                    ControlButton(symbol: "goforward.10", label: "Avançar 10 segundos") { media.skip(10) }
                    ControlButton(symbol: "forward.fill", label: "Seguinte", action: media.next)
                }
                .reveal(2, shown: shown, reduceMotion: reduceMotion)
            }
            .padding(.horizontal, Expanded.inset)
        } else {
            VStack(spacing: 8) {
                Image(systemName: "music.note").font(.system(size: 24))
                Text("Nada a tocar").font(.system(size: 13, weight: .medium))
            }
            .foregroundStyle(.white.opacity(0.5))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .reveal(0, shown: shown, reduceMotion: reduceMotion)
        }
    }
}

struct ControlButton: View {
    var symbol: String
    var label: String
    var size: CGFloat = 15
    var action: () -> Void
    @LocalState private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: size, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 38, height: 38)
                .background(Circle().fill(.white.opacity(hover ? 0.16 : 0)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(label).accessibilityLabel(label)
    }
}

struct Progress: View {
    var track: Track
    var tint: Color
    var seek: (Double) -> Void
    @LocalState private var drag: Double?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { context in
            let position = drag.map { $0 * track.duration } ?? track.position(at: context.date)
            let fraction = track.duration > 0 ? position / track.duration : 0
            HStack(spacing: 8) {
                Text(clock(position)).frame(width: 46, alignment: .trailing)
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.18))
                        Capsule().fill(tint).frame(width: max(0, geo.size.width * fraction))
                    }
                    .frame(height: drag == nil ? 5 : 8)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { drag = min(max($0.location.x / geo.size.width, 0), 1) }
                        .onEnded { _ in
                            if let d = drag { seek(d * track.duration) }
                            drag = nil
                        })
                    .allowsHitTesting(track.duration > 0)
                }
                .frame(height: 16)
                Text(track.duration > 0 ? clock(track.duration) : "direto").frame(width: 46, alignment: .leading)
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

/// Barrinhas animadas pelo Core Animation, para não gastar CPU na app.
struct Bars: NSViewRepresentable {
    var playing: Bool
    var color: NSColor
    func makeNSView(context: Context) -> BarsView { BarsView() }
    func updateNSView(_ view: BarsView, context: Context) { view.update(playing: playing, color: color) }
}

final class BarsView: NSView {
    private let bars = (0..<4).map { _ in CALayer() }
    private var playing = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        bars.forEach { layer?.addSublayer($0) }
    }
    required init?(coder: NSCoder) { fatalError() }

    func update(playing: Bool, color: NSColor) {
        bars.forEach { $0.backgroundColor = color.withAlphaComponent(playing ? 1 : 0.5).cgColor }
        guard playing != self.playing else { return }
        self.playing = playing
        animate()
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let slot = bounds.width / CGFloat(bars.count)
        for (i, bar) in bars.enumerated() {
            bar.bounds = CGRect(x: 0, y: 0, width: slot * 0.6, height: bounds.height)
            bar.position = CGPoint(x: slot * (CGFloat(i) + 0.5), y: bounds.midY)
            bar.cornerRadius = slot * 0.3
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
            bar.transform = CATransform3DMakeScale(1, 0.25, 1)
            guard playing, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { continue }
            let a = CAKeyframeAnimation(keyPath: "transform.scale.y")
            a.values = patterns[i]
            a.duration = 1.1 + Double(i) * 0.17
            a.repeatCount = .infinity
            a.calculationMode = .cubic
            bar.add(a, forKey: "bounce")
        }
    }
}
