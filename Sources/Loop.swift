import AppKit
import SwiftUI

/// Repeating the song or the list, in the apps that let others change it.
final class Loop: ObservableObject {
    enum Mode: String, CaseIterable {
        case off, all, one
        var name: String {
            switch self {
            case .off: L("Não repetir", "Do not repeat")
            case .all: L("Repetir a lista", "Repeat the list")
            case .one: L("Repetir esta faixa", "Repeat this track")
            }
        }
    }
    enum Answer: Equatable { case mode(Mode, [Mode]), unknown([Mode]), notAllowed, scriptingOff, unsupported }

    /// `mode` is unknown until macOS lets Notch ask the app, which only happens when the user presses the button.
    struct State: Equatable { var bundle: String; var mode: Mode?; var options: [Mode] }
    @Published private(set) var state: State?

    /// Reads the mode, or changes it. Injectable for the tests.
    typealias Ask = (_ track: Track, _ process: pid_t?, _ change: Mode?, _ done: @escaping (Answer) -> Void) -> Void
    var process: (String) -> pid_t? = { _ in nil }
    var refused: (_ bundle: String, _ answer: Answer) -> Void = { _, _ in }
    private let media: Media
    private let ask: Ask
    private var turn = 0

    init(media: Media, ask: @escaping Ask) {
        self.media = media
        self.ask = ask
    }

    /// What to show for what is playing now.
    func current(_ track: Track?) -> State? { state?.bundle == track?.bundle ? state : nil }

    func refresh() { send(nil) }

    func set(_ mode: Mode) {
        if state?.mode != nil { state?.mode = mode } // at once; the app's answer corrects it
        send(mode)
    }

    func advance() {
        guard let state, !state.options.isEmpty else { return }
        guard let mode = state.mode, let i = state.options.firstIndex(of: mode) else { return set(state.options.first { $0 != .off } ?? .off) }
        set(state.options[(i + 1) % state.options.count])
    }

    private func send(_ change: Mode?) {
        turn += 1
        guard let track = media.track, let bundle = track.bundle else { state = nil; return }
        let mine = turn
        ask(track, process(bundle), change) { [weak self] answer in
            guard let self, mine == self.turn else { return }
            switch answer {
            case .mode(let mode, let options): self.update(State(bundle: bundle, mode: mode, options: options))
            case .unknown(let options): self.update(State(bundle: bundle, mode: nil, options: options))
            case .notAllowed, .scriptingOff:
                if change != nil {
                    if self.state?.mode != nil { self.state?.mode = nil }
                    self.refused(bundle, answer)
                }
            case .unsupported: self.update(nil)
            }
        }
    }

    private func update(_ new: State?) { if new != state { state = new } }

    // MARK: Apps

    static func system(_ settings: Settings) -> Ask {
        { track, process, change, done in
            guard let bundle = track.bundle else { return done(.unsupported) }
            if let app = scripts[bundle] {
                let run = { Script.run(app.source(change)) { done(answer($0, app.options)) } }
                if change != nil { return run() }
                // Asking makes macOS show its question. Until the user presses the button, only ask if it was already answered.
                DispatchQueue.global(qos: .userInitiated).async {
                    let allowed = permission(bundle)
                    DispatchQueue.main.async { allowed ? run() : done(.unknown(app.options)) }
                }
            } else if Browser.supported.contains(bundle), let process {
                guard settings.prefs.browserControl else { return done(change == nil ? .unknown([.off, .one]) : .scriptingOff) }
                Browser.loop(change?.rawValue, process: process, title: track.title) { done(answer($0)) }
            } else { done(.unsupported) }
        }
    }

    private struct App { var options: [Mode]; var source: (Mode?) -> String }
    private static let scripts: [String: App] = [
        // Spotify only lets others turn repeat on and off.
        "com.spotify.client": App(options: [.off, .all]) { mode in
            let change = mode.map { "set repeating to \($0 != .off)\n" } ?? ""
            return "tell application id \"com.spotify.client\"\nif not (repeating enabled) then return \"no\"\n\(change)if repeating then return \"all\"\nreturn \"off\"\nend tell"
        },
        "com.apple.Music": App(options: [.off, .all, .one]) { mode in
            let change = mode.map { "set song repeat to \($0.rawValue)\n" } ?? ""
            return "tell application id \"com.apple.Music\"\n\(change)return song repeat as text\nend tell"
        }
    ]

    static func answer(_ r: Script.Result, _ options: [Mode]) -> Answer {
        if r.notAllowed { return .notAllowed }
        guard r.ok, let mode = Mode(rawValue: r.output) else { return .unsupported }
        return .mode(mode, options)
    }

    /// The page answers with the mode and, before it, whether it can also repeat a list.
    static func answer(_ r: Script.Result) -> Answer {
        switch Browser.outcome(r) {
        case .scriptingOff: return .scriptingOff
        case .notAllowed: return .notAllowed
        case .done, .notFound:
            let parts = r.output.split(separator: " ")
            guard r.ok, parts.count == 2, let mode = Mode(rawValue: String(parts[1])) else { return .unsupported }
            return .mode(mode, parts[0] == "list" ? [.off, .all, .one] : [.off, .one])
        }
    }

    /// Whether the user has already let Notch control this app. Never makes macOS ask.
    private static func permission(_ bundle: String) -> Bool {
        let target = NSAppleEventDescriptor(bundleIdentifier: bundle)
        return AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, false) == noErr
    }
}

struct LoopButton: View {
    @ObservedObject var loop: Loop
    @ObservedObject var media: Media
    var tint: Color

    var body: some View {
        ZStack {
            if let state = loop.current(media.track) {
                let on = state.mode == .all || state.mode == .one
                ControlButton(symbol: state.mode == .one ? "repeat.1" : "repeat", label: state.mode?.name ?? L("Repetir", "Repeat"), size: 13, side: 30, dim: !on, tint: on ? tint : nil, action: loop.advance)
                    .contextMenu {
                        ForEach(state.options, id: \.self) { mode in
                            Toggle(mode.name, isOn: Binding(get: { state.mode == mode }, set: { _ in loop.set(mode) }))
                        }
                    }
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: loop.state)
        .onAppear(perform: loop.refresh)
        .onChange(of: [media.track?.bundle, media.track?.title]) { loop.refresh() }
    }
}
