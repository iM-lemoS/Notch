import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers

/// Text that rolls up right under the camera, to read while looking at it.
final class Prompter: ObservableObject {
    enum Phase { case idle, counting, running, finished }

    @Published var text: String { didSet { if text != oldValue { defaults.set(text, forKey: Prompter.key) } } }
    @Published private(set) var phase = Phase.idle
    /// The pointer is over the text: it waits, and can be moved by hand.
    @Published private(set) var held = false
    @Published private(set) var lines: [String] = []
    private(set) var countEnd = Date.distantPast
    var began: () -> Void = {}
    var ended: () -> Void = {}
    var openEditor: () -> Void = {}

    private let settings: Settings
    private let defaults: UserDefaults
    private let now: () -> Date
    /// Where the text was at a given moment, from 0 to 1; the rest follows from the speed.
    private var anchor = (progress: 0.0, date: Date())
    private var duration = 1.0
    private var timer: Timer?
    private var observer: AnyCancellable?
    private static let key = "prompt"

    init(settings: Settings, defaults: UserDefaults, now: @escaping () -> Date = Date.init) {
        self.settings = settings
        self.defaults = defaults
        self.now = now
        text = defaults.string(forKey: Prompter.key) ?? ""
        observer = settings.$prefs.map { [$0.promptSpeed, $0.promptSize, $0.promptWidth, $0.promptManual ? 1 : 0] }.removeDuplicates().dropFirst()
            .receive(on: DispatchQueue.main).sink { [weak self] _ in self?.changedOptions() }
    }

    // MARK: Time

    static func words(_ text: String) -> Int { text.split { $0.isWhitespace }.filter { $0.contains { $0.isLetter || $0.isNumber } }.count }
    static func duration(_ text: String, speed: Double) -> Double { max(Double(words(text)) / max(speed, 1) * 60, 1) }

    /// The user moves the text, with two fingers over it.
    @Published private(set) var manual = false
    var moving: Bool { phase == .running && !held && !manual }

    func progress(at date: Date) -> Double {
        moving ? min(anchor.progress + max(date.timeIntervalSince(anchor.date), 0) / duration, 1) : anchor.progress
    }
    func remaining(at date: Date) -> Double { (1 - progress(at: date)) * duration }

    /// Runs `change` without making the text jump.
    private func keepingPlace(_ change: () -> Void) {
        let date = now(), place = progress(at: date)
        change()
        anchor = (place, date)
        schedule()
    }

    private func schedule() {
        timer?.invalidate()
        timer = nil
        let wait: Double
        switch phase {
        case .counting: wait = countEnd.timeIntervalSince(now())
        case .running where moving: wait = remaining(at: now())
        default: return
        }
        let timer = Timer(timeInterval: max(wait, 0.01), repeats: false) { [weak self] _ in self?.arrived() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func arrived() {
        if phase == .counting {
            anchor = (0, now())
            phase = .running
            schedule()
        } else {
            anchor = (1, now())
            phase = .finished
        }
    }

    // MARK: Commands

    var canStart: Bool { Prompter.words(text) > 0 }

    func start() {
        guard canStart else { return }
        layout()
        duration = Prompter.duration(text, speed: settings.prefs.promptSpeed)
        anchor = (0, now())
        held = false
        manual = settings.prefs.promptManual
        let wait = manual ? 0 : settings.prefs.promptCountdown ? 3.0 : 0.6 // time to look up
        countEnd = now().addingTimeInterval(wait)
        let first = phase == .idle
        phase = manual ? .running : .counting
        schedule()
        if first { began() }
    }

    func stop() {
        guard phase != .idle else { return }
        timer?.invalidate()
        timer = nil
        phase = .idle
        held = false
        ended()
    }

    func hold(_ on: Bool) {
        guard on != held, phase != .idle else { return }
        keepingPlace { held = on }
    }

    /// By hand, in lines. Going back from the end carries on from there.
    func move(by count: Double) {
        guard phase == .running || phase == .finished, lines.count > 1 else { return }
        let date = now()
        anchor = (min(max(progress(at: date) + count / Double(lines.count - 1), 0), 1), date)
        if phase == .finished, manual || anchor.progress < 1 { phase = .running }
        objectWillChange.send()
        schedule()
    }

    private func changedOptions() {
        guard phase != .idle else { return }
        layout()
        keepingPlace {
            duration = Prompter.duration(text, speed: settings.prefs.promptSpeed)
            manual = settings.prefs.promptManual
        }
    }

    // MARK: Lines

    static let margin: CGFloat = 22, visible = 4.3
    static func font(_ size: Double) -> NSFont { .systemFont(ofSize: size, weight: .semibold) }
    static func lineHeight(_ size: Double) -> CGFloat { (size * 1.34).rounded() }

    private func layout() {
        let new = Prompter.lines(text, font: Prompter.font(settings.prefs.promptSize), width: settings.prefs.promptWidth - Prompter.margin * 2)
        if new != lines { lines = new }
    }

    /// Broken here, so that only the few lines on screen are ever drawn, however long the text is.
    static func lines(_ text: String, font: NSFont, width: CGFloat) -> [String] {
        var result: [String] = []
        text.enumerateSubstrings(in: text.startIndex..., options: .byParagraphs) { paragraph, _, _, _ in
            let paragraph = (paragraph ?? "").trimmingCharacters(in: .whitespaces)
            guard !paragraph.isEmpty else {
                if result.last?.isEmpty == false { result.append("") } // one empty line is enough
                return
            }
            let all = NSString(string: paragraph)
            var start = 0
            while start < all.length {
                // In pieces: finding where to break gets slow in very long paragraphs.
                var end = min(start + 1500, all.length)
                if end < all.length { end = max(all.rangeOfComposedCharacterSequence(at: end).location, start + 1) }
                let piece = NSString(string: all.substring(with: NSRange(location: start, length: end - start)))
                let setter = CTTypesetterCreateWithAttributedString(NSAttributedString(string: piece as String, attributes: [.font: font]))
                var place = 0
                while place < piece.length {
                    let count = max(CTTypesetterSuggestLineBreak(setter, place, Double(width)), 1)
                    if end < all.length, place > 0, place + count >= piece.length { break } // this line goes on in the next piece
                    result.append(piece.substring(with: NSRange(location: place, length: count)).trimmingCharacters(in: .whitespaces))
                    place += count
                }
                start += place
            }
        }
        while result.last?.isEmpty == true { result.removeLast() }
        return result
    }

    // MARK: Files

    static let types = [UTType.plainText, UTType("net.daringfireball.markdown") ?? .plainText]
    static func accepts(_ url: URL) -> Bool { ["txt", "md", "markdown", "text"].contains(url.pathExtension.lowercased()) }

    @discardableResult func load(_ url: URL) -> Bool {
        guard Prompter.accepts(url), let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size < 2_000_000 else { return false }
        var encoding = String.Encoding.utf8
        guard let found = (try? String(contentsOf: url, encoding: .utf8)) ?? (try? String(contentsOf: url, usedEncoding: &encoding))
            ?? (try? String(contentsOf: url, encoding: .isoLatin1)) else { return false }
        text = url.pathExtension.lowercased().hasPrefix("m") ? Prompter.plain(found) : found
        return true
    }

    /// Markdown signs are not to be read out loud.
    static func plain(_ markdown: String) -> String {
        [(#"(?m)^\s{0,3}#{1,6}\s+"#, ""), (#"(?m)^\s*>\s?"#, ""), (#"(?m)^(\s*)[-*+]\s+"#, "$1"), (#"!?\[([^\]]*)\]\([^)]*\)"#, "$1"),
         (#"(?m)^\s*([-*_]\s*){3,}$"#, ""), (#"(\*\*|__|~~|`)"#, ""), (#"(?<![\w*])\*(?=\S)([^*\n]+)\*(?!\w)"#, "$1")]
            .reduce(markdown) { $0.replacingOccurrences(of: $1.0, with: $1.1, options: .regularExpression) }
    }
}

// MARK: In the notch

struct PrompterView: View {
    @ObservedObject var prompter: Prompter
    var prefs: Prefs
    var header: CGFloat
    var tint: Color

    var body: some View {
        let line = Prompter.lineHeight(prefs.promptSize)
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                if prompter.held || prompter.phase == .finished {
                    ControlButton(symbol: "xmark", label: L("Fechar o teleponto", "Close the teleprompter"), size: 10, side: 22, action: prompter.stop)
                    ControlButton(symbol: "backward.end.fill", label: L("Do princípio", "From the start"), size: 10, side: 22, action: prompter.start)
                    ControlButton(symbol: "pencil", label: L("Mudar o texto", "Edit the text"), size: 10, side: 22, action: prompter.openEditor)
                }
                Spacer(minLength: 0)
                TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                    HStack(spacing: 4) {
                        if prompter.held, !prompter.manual { Image(systemName: "pause.fill").font(.system(size: 8)) }
                        Text(prompter.manual ? "\(Int((prompter.progress(at: Date()) * 100).rounded()))%" : Countdown.text(prompter.remaining(at: Date())))
                    }
                }
                .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit()).foregroundStyle(prompter.held && !prompter.manual ? tint : .white.opacity(0.6))
                .accessibilityLabel(prompter.manual ? L("Texto já lido", "Text read so far") : L("Tempo que falta", "Time left"))
            }
            .padding(.horizontal, 12).frame(height: header)
            ZStack(alignment: .top) {
                if prompter.phase == .counting, prefs.promptCountdown {
                    TimelineView(.periodic(from: prompter.countEnd.addingTimeInterval(-3), by: 1)) { _ in
                        let left = max(1, min(3, Int(prompter.countEnd.timeIntervalSinceNow.rounded(.up))))
                        Text("\(left)").font(.system(size: 60, weight: .bold, design: .rounded)).foregroundStyle(tint)
                            .contentTransition(.numericText(countsDown: true)).animation(.smooth(duration: 0.3), value: left)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity).transition(.opacity)
                } else {
                    TimelineView(.animation(minimumInterval: 1 / 60, paused: !prompter.moving)) { context in text(at: prompter.progress(at: context.date), line: line) }
                        .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.25), value: prompter.phase == .counting)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .padding(.top, 8)
            .clipped()
        }
    }

    private func text(at progress: Double, line: CGFloat) -> some View {
        let lines = prompter.lines, place = progress * Double(max(lines.count - 1, 0))
        let shown = max(0, Int(place) - 1)..<min(lines.count, Int(place) + Int(Prompter.visible.rounded(.up)) + 1)
        return ZStack(alignment: .top) {
            Color.clear
            ForEach(shown, id: \.self) { i in
                Text(lines[i]).font(Font(Prompter.font(prefs.promptSize) as CTFont)).lineLimit(1).fixedSize()
                    .foregroundStyle(.white.opacity(PrompterView.brightness(Double(i) - place)))
                    .frame(maxWidth: .infinity).frame(height: line)
                    .offset(y: (Double(i) - place) * line)
            }
        }
    }

    /// The line next to the camera is the bright one; the ones already read fade as they leave.
    static func brightness(_ distance: Double) -> Double {
        if distance < 0 { return max(0, 1 + distance * 1.4) }
        return distance < 0.4 ? 1 : max(0.38, 1 - (distance - 0.4) * 0.75)
    }
}

// MARK: Window to write the text

final class PrompterWindow: NSObject, NSWindowDelegate {
    private let prompter: Prompter
    private let settings: Settings
    private var window: NSWindow?

    private let media: Media

    init(prompter: Prompter, settings: Settings, media: Media) {
        self.media = media
        self.prompter = prompter
        self.settings = settings
        super.init()
        prompter.openEditor = { [weak self] in self?.show() }
    }

    var screen: NSScreen? { window?.screen }

    private func show() {
        prompter.stop()
        if window == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: NotchStyled(media: media, settings: settings) { [prompter, settings] in PrompterEditor(prompter: prompter, settings: settings) }))
            window.styleMask = [.titled, .closable, .resizable]
            window.styleLikeNotch()
            window.setContentSize(NSSize(width: 540, height: 640))
            window.contentMinSize = NSSize(width: 500, height: 520)
            window.isReleasedWhenClosed = false
            window.center()
            self.window = window
        }
        window?.title = L("Teleponto", "Teleprompter")
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func hide() { window?.orderOut(nil) }
}

private struct PrompterEditor: View {
    @ObservedObject var prompter: Prompter
    @ObservedObject var settings: Settings
    @LocalState private var refused = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("Teleponto", "Teleprompter")).font(.system(size: 20, weight: .bold)).foregroundStyle(.white).padding(.leading, 4)
            PromptText(text: $prompter.text, load: load)
                .overlay(alignment: .topLeading) {
                    if prompter.text.isEmpty {
                        Text(L("Cola aqui o texto, ou arrasta um ficheiro .txt ou .md.", "Paste the text here, or drag in a .txt or .md file."))
                            .foregroundStyle(.tertiary).padding(.horizontal, 13).padding(.vertical, 10).allowsHitTesting(false)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.white.opacity(0.08)))
            HStack {
                Button(L("Abrir ficheiro…", "Open file…"), action: pick)
                Button(L("Apagar texto", "Clear text")) { prompter.text = "" }.disabled(prompter.text.isEmpty)
                Spacer()
                if refused { Text(L("Só ficheiros .txt e .md", "Only .txt and .md files")).foregroundStyle(.orange) } else if prompter.canStart {
                    let words = Prompter.words(prompter.text)
                    Text((words == 1 ? L("1 palavra", "1 word") : L("\(words) palavras", "\(words) words")) + (settings.prefs.promptManual ? "" : " · " + Countdown.text(Prompter.duration(prompter.text, speed: settings.prefs.promptSpeed))))
                        .foregroundStyle(.secondary).monospacedDigit()
                }
            }
            Card {
                Choice(L("Andamento", "Scrolling"), $settings.prefs.promptManual, [(false, L("Automático", "Automatic")), (true, L("Faço eu scroll", "I scroll myself"))])
                row(L("Velocidade", "Speed"), $settings.prefs.promptSpeed, 60...240, 5) { L("\($0) palavras/min", "\($0) words/min") }.disabled(settings.prefs.promptManual)
                row(L("Tamanho da letra", "Text size"), $settings.prefs.promptSize, 16...36, 1) { "\($0) pt" }
                row(L("Largura", "Width"), $settings.prefs.promptWidth, 340...600, 10) { "\($0) pt" }
                Toggle(L("Contagem 3, 2, 1 antes de começar", "Count 3, 2, 1 before starting"), isOn: $settings.prefs.promptCountdown).disabled(settings.prefs.promptManual)
            }
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text(L("Se partilhares o ecrã inteiro, os outros podem ver o texto. Partilha só uma janela.",
                       "If you share your whole screen, others may see the text. Share just one window."))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.system(size: 11)).foregroundStyle(.secondary)
            HStack {
                Text(settings.prefs.promptManual
                     ? L("Com o rato por cima do texto, faz scroll para o fazer andar.", "With the pointer over the text, scroll to move it.")
                     : L("Passa o rato por cima para fazer pausa; com dois dedos, anda para trás ou para a frente.", "Hover over it to pause; swipe with two fingers to go back or forward."))
                    .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button(L("Começar", "Start"), action: prompter.start).buttonStyle(.notchMain).keyboardShortcut(.return, modifiers: .command).disabled(!prompter.canStart)
            }
        }
        .padding(.horizontal, 20).padding(.top, 40).padding(.bottom, 18)
        .frame(minWidth: 500, minHeight: 520)
        .ignoresSafeArea()
    }

    private func row(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, _ step: Double, _ text: @escaping (Int) -> String) -> some View {
        Row(title) { Dial(title: title, value: value, range: range, step: step, width: 180, room: 104) { text(Int($0)) } }
    }

    private func load(_ url: URL) { refused = !prompter.load(url) }

    private func pick() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = Prompter.types
        if panel.runModal() == .OK, let url = panel.url { load(url) }
    }
}

/// Plain text; a file dropped on it is opened, where a normal text view would write its path.
private struct PromptText: NSViewRepresentable {
    @Binding var text: String
    var load: (URL) -> Void

    final class TextView: NSTextView {
        var load: (URL) -> Void = { _ in }

        private func file(_ info: NSDraggingInfo) -> URL? {
            (info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL])?.first
        }
        override func draggingEntered(_ info: NSDraggingInfo) -> NSDragOperation { file(info) == nil ? super.draggingEntered(info) : .copy }
        override func draggingUpdated(_ info: NSDraggingInfo) -> NSDragOperation { file(info) == nil ? super.draggingUpdated(info) : .copy }
        override func prepareForDragOperation(_ info: NSDraggingInfo) -> Bool { file(info) != nil || super.prepareForDragOperation(info) }
        override func performDragOperation(_ info: NSDraggingInfo) -> Bool {
            guard let url = file(info) else { return super.performDragOperation(info) }
            load(url)
            return true
        }
        override func concludeDragOperation(_ info: NSDraggingInfo?) { if info.flatMap(file) == nil { super.concludeDragOperation(info) } }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: PromptText
        init(_ parent: PromptText) { self.parent = parent }
        func textDidChange(_ notification: Notification) { (notification.object as? NSTextView).map { parent.text = $0.string } }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let view = TextView(frame: .zero)
        view.isRichText = false
        view.drawsBackground = false
        view.textColor = .white
        view.insertionPointColor = .white
        view.appearance = NSAppearance(named: .darkAqua)
        view.allowsUndo = true
        view.font = .systemFont(ofSize: 14)
        view.textContainerInset = NSSize(width: 8, height: 10)
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isVerticallyResizable = true
        view.autoresizingMask = .width
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        view.textContainer?.widthTracksTextView = true
        view.registerForDraggedTypes([.fileURL, .string])
        view.delegate = context.coordinator
        view.string = text
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.documentView = view
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let view = scroll.documentView as? TextView else { return }
        view.load = load
        if view.string != text { view.string = text }
    }
}
