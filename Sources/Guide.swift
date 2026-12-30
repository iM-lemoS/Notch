import AppKit
import Combine
import SwiftUI

/// Walks the user through what macOS or a browser needs, at the moment they try to use it.
/// It notices by itself when each step is done.
final class Guide: ObservableObject {
    enum Need: Equatable {
        case capture                   // volume of one app
        case automation(AudioSource)   // Spotify and Music
        case browser(AudioSource)      // Chrome and Brave
        case calendar                  // events
        case folders([URL])            // files that have just arrived
        case windows                   // moving the windows of other apps
    }

    @Published private(set) var need: Need?
    /// Step the user is on; equal to `count` when everything is done.
    @Published private(set) var step = 0
    /// macOS said no before, and does not ask twice: it has to be changed in System Settings.
    @Published private(set) var refused = false

    var done: (Need) -> Void = { _ in }

    private let settings: Settings
    private var timer: Timer?
    private var checking = false

    init(settings: Settings) { self.settings = settings }

    var count: Int { if case .browser = need { 2 } else { 1 } }
    var finished: Bool { need != nil && step >= count }

    /// `outcome`: what the browser answered, if it was already tried.
    func start(_ new: Need, after outcome: Browser.Outcome? = nil) {
        guard need != new else { return }
        need = new
        step = outcome == .scriptingOff ? 1 : 0
        refused = outcome == .notAllowed
        if case .browser = new { if outcome != nil { watch() } } else { refused = true; watch() }
    }

    func close() {
        timer?.invalidate()
        timer = nil
        need = nil
    }

    /// First step of the browser: turns the option on, and macOS asks for permission.
    func allowBrowser() {
        settings.prefs.browserControl = true
        check()
        watch()
    }

    func openPrivacySettings() {
        let pane = switch need {
        case .capture: "Privacy_AudioCapture"
        case .calendar: "Privacy_Calendars"
        case .folders: "Privacy_FilesAndFolders"
        case .windows: "Privacy_Accessibility"
        default: "Privacy_Automation"
        }
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
    }

    private func watch() {
        timer?.invalidate()
        let timer = Timer(timeInterval: 1.5, repeats: true) { [weak self] _ in self?.check() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func check() {
        guard let need, !finished, !checking else { return }
        switch need {
        case .capture:
            if CapturePermission.status == .granted { finish() }
        case .calendar:
            if Agenda.systemAccess == .allowed { finish() }
        case .windows:
            if WindowSystem.system.allowed() { finish() }
        case .folders(let urls):
            checking = true
            DispatchQueue.global(qos: .utility).async { [weak self] in
                let open = urls.allSatisfy { FolderWatcher.list($0).0 != .denied }
                DispatchQueue.main.async {
                    self?.checking = false
                    if open, self?.need == need { self?.finish() }
                }
            }
        case .automation(let source):
            guard !source.app.isTerminated, let id = source.app.bundleIdentifier else { return close() }
            checking = true
            Media.tell(id, "get player state") { [weak self] result in
                self?.checking = false
                if result.ok, self?.need == need { self?.finish() }
            }
        case .browser(let source):
            guard !source.app.isTerminated else { return close() }
            checking = true
            Browser.probe(process: source.id) { [weak self] outcome in
                self?.checking = false
                if self?.need == need { self?.received(outcome) }
            }
        }
    }

    func received(_ outcome: Browser.Outcome) {
        refused = outcome == .notAllowed
        switch outcome {
        case .done: finish()
        case .notAllowed: step = 0
        case .scriptingOff, .notFound: step = 1
        }
    }

    private func finish() {
        refused = false
        step = count
        timer?.invalidate()
        timer = nil
        let done = need
        if let need { self.done(need) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            if let self, self.finished, self.need == done { self.close() }
        }
    }
}

/// Small window that stays on top while the user goes to the browser or to System Settings.
final class GuideWindow {
    private let guide: Guide
    private var panel: NSPanel?
    private var observer: AnyCancellable?
    private var closed: NSObjectProtocol?

    private let media: Media, settings: Settings

    init(guide: Guide, media: Media, settings: Settings) {
        self.guide = guide
        self.media = media
        self.settings = settings
        observer = guide.$need.removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] need in
            need == nil ? self?.panel?.orderOut(nil) : self?.show()
        }
    }

    private func show() {
        let panel = self.panel ?? make()
        self.panel = panel
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        if let area = screen?.visibleFrame {
            panel.layoutIfNeeded()
            // To the right: the browser's menus open on the left.
            panel.setFrameTopLeftPoint(NSPoint(x: area.maxX - panel.frame.width - 24, y: area.maxY - 24))
        }
        panel.orderFrontRegardless()
    }

    private func make() -> NSPanel {
        let panel = NSPanel(contentViewController: NSHostingController(rootView: NotchStyled(media: media, settings: settings) { [guide] in GuideView(guide: guide) }))
        panel.styleMask = [.titled, .closable, .nonactivatingPanel, .fullSizeContentView]
        panel.styleLikeNotch()
        panel.title = "Notch"
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isMovableByWindowBackground = true
        closed = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: panel, queue: .main) { [weak self] _ in
            self?.guide.close()
        }
        return panel
    }
}

struct GuideView: View {
    @ObservedObject var guide: Guide
    @Environment(\.accent) private var accent

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let need = guide.need {
                header(need)
                if guide.finished { done(need) } else {
                    switch need {
                    case .capture:
                        row(0, L("Liga o Notch na lista", "Turn Notch on in the list")) {
                            text(L("Nas Definições do Sistema, procura **Notch** e liga o interruptor.", "In System Settings, find **Notch** and turn on its switch."))
                            settingsButton
                        }
                        note(L("O som passa pelo Notch só para mudar o volume. Nada é gravado nem guardado.", "The sound goes through Notch only to change the volume. Nothing is recorded or saved."))
                    case .calendar:
                        row(0, L("Dá acesso ao Notch", "Give Notch access")) {
                            text(L("Nas Definições do Sistema, procura **Notch** e escolhe **Acesso total**.", "In System Settings, find **Notch** and choose **Full Access**."))
                            settingsButton
                        }
                        note(L("O macOS chama-lhe acesso total porque não tem uma opção só de leitura. O Notch só lê os eventos: não cria nem altera nada.", "macOS calls it full access because it has no read-only option. Notch only reads the events: it does not create or change anything."))
                    case .folders(let urls):
                        row(0, L("Dá acesso ao Notch", "Give Notch access")) {
                            let names = urls.map(Arrivals.name).formatted(.list(type: .and).locale(Locale(identifier: Language.isPortuguese ? "pt_PT" : "en_US")))
                            text(L("Nas Definições do Sistema, procura **Notch** e liga: **\(names)**.", "In System Settings, find **Notch** and turn on: **\(names)**."))
                            settingsButton
                        }
                        note(L("O Notch só vê que ficheiros chegam. Não os copia, move nem envia.", "Notch only sees which files arrive. It does not copy, move or send them."))
                    case .windows:
                        row(0, L("Liga o Notch na lista", "Turn Notch on in the list")) {
                            text(L("Nas Definições do Sistema, em Acessibilidade, procura **Notch** e liga o interruptor.", "In System Settings, under Accessibility, find **Notch** and turn on its switch."))
                            settingsButton
                        }
                        note(L("O macOS usa a mesma autorização para mover janelas e para controlar o Mac. O Notch só a usa para saber os nomes das janelas e para as pôr no sítio que escolhes.", "macOS uses the same permission for moving windows and for controlling the Mac. Notch only uses it to read the names of the windows and to put them where you choose."))
                    case .automation(let source):
                        row(0, L("Liga \(source.name) na lista", "Turn \(source.name) on in the list")) {
                            text(L("Nas Definições do Sistema, procura **Notch** e liga **\(source.name)**.", "In System Settings, find **Notch** and turn on **\(source.name)**."))
                            settingsButton
                        }
                    case .browser(let source): browser(source)
                    }
                }
            }
        }
        .padding(.horizontal, 22).padding(.top, 30).padding(.bottom, 20)
        .frame(width: 400, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .animation(.smooth(duration: 0.3), value: guide.step)
        .animation(.smooth(duration: 0.3), value: guide.refused)
    }

    // MARK: Parts

    private func header(_ need: Guide.Need) -> some View {
        HStack(spacing: 12) {
            Image(nsImage: icon(need)).resizable().frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(title(need)).font(.system(size: 15, weight: .semibold))
                if !guide.finished {
                    Text(guide.count == 1 ? L("Só falta um passo.", "Just one step.") : L("São dois passos e só se faz uma vez.", "Two steps, and you only do it once."))
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func icon(_ need: Guide.Need) -> NSImage {
        switch need {
        case .capture, .calendar, .folders, .windows: NSApp.applicationIconImage
        case .automation(let source), .browser(let source): source.app.icon ?? NSApp.applicationIconImage
        }
    }

    private func title(_ need: Guide.Need) -> String {
        switch need {
        case .capture: L("Mudar o volume de cada app", "Change the volume of each app")
        case .calendar: L("Mostrar os teus eventos", "Show your events")
        case .folders: L("Mostrar os ficheiros novos", "Show new files")
        case .windows: L("Arrumar as janelas", "Arrange your windows")
        case .automation(let source), .browser(let source): L("Controlar \(source.name) no notch", "Control \(source.name) from the notch")
        }
    }

    @ViewBuilder private func browser(_ source: AudioSource) -> some View {
        let menu = Browser.menu(for: source.app)
        row(0, L("Autorizar o Notch", "Allow Notch")) {
            if guide.refused {
                text(L("O macOS está a bloquear. Nas Definições do Sistema, procura **Notch** e liga **\(source.name)**.",
                       "macOS is blocking it. In System Settings, find **Notch** and turn on **\(source.name)**."))
                settingsButton
            } else {
                text(L("O macOS vai perguntar se o Notch pode controlar o \(source.name). Escolhe **Permitir**.", "macOS will ask if Notch can control \(source.name). Choose **Allow**."))
                Button(L("Ativar", "Turn on"), action: guide.allowBrowser).buttonStyle(.notchMain)
            }
        }
        row(1, L("Ligar a opção no \(source.name)", "Turn on the option in \(source.name)")) {
            Button(L("Ir para o \(source.name)", "Go to \(source.name)")) { source.show() }.buttonStyle(.notchMain)
            text(L("Depois, na barra de menus **no topo do ecrã**, ao lado do símbolo da Apple:", "Then, in the menu bar **at the top of the screen**, next to the Apple symbol:"))
            VStack(alignment: .leading, spacing: 6) {
                choice(L("Clica em", "Click"), menu[0], "chevron.down")
                choice(L("Passa o rato por", "Point to"), menu[1], "chevron.right")
                choice(L("Clica em", "Click"), menu[2], "checkmark")
            }
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text(L("À espera… avanço sozinho assim que ligares.", "Waiting… this moves on by itself once it is on.")).font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
        note(L("Com esta opção ligada, qualquer app que autorizes a controlar o \(source.name) pode ler e alterar as páginas onde tens sessão iniciada. O Notch só mexe no vídeo e no áudio. Podes desligá-la no mesmo menu.",
               "With this option on, any app you allow to control \(source.name) can read and change pages where you are signed in. Notch only touches video and audio. You can turn it off in the same menu."))
    }

    private func done(_ need: Guide.Need) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 24)).foregroundStyle(accent)
            VStack(alignment: .leading, spacing: 2) {
                Text(L("Tudo pronto!", "All set!")).font(.system(size: 13, weight: .semibold))
                switch need {
                case .capture: text(L("Já podes mudar o volume de cada app no notch.", "You can now change the volume of each app from the notch."))
                case .calendar: text(L("Os teus eventos já aparecem no notch.", "Your events now show in the notch."))
                case .windows: text(L("Já podes arrastar janelas para o notch.", "You can now drag windows to the notch."))
                case .folders: text(L("Os ficheiros novos já aparecem no notch.", "New files now show in the notch."))
                case .automation(let source), .browser(let source):
                    text(L("Já podes pôr \(source.name) a tocar ou em pausa no notch.", "You can now play and pause \(source.name) from the notch."))
                }
            }
        }
        .transition(.opacity)
    }

    /// Only the current step shows its details.
    private func row<C: View>(_ index: Int, _ title: String, @ViewBuilder _ details: () -> C) -> some View {
        HStack(alignment: .top, spacing: 10) {
            ZStack {
                if guide.step > index {
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 20)).foregroundStyle(accent)
                } else {
                    Circle().fill(guide.step == index ? accent : Color.white.opacity(0.15))
                    Text("\(index + 1)").font(.system(size: 11, weight: .bold)).foregroundStyle(guide.step == index ? .black : .white.opacity(0.6))
                }
            }
            .frame(width: 20, height: 20)
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(guide.step == index ? .primary : .secondary).frame(minHeight: 20)
                if guide.step == index { details() }
            }
        }
    }

    private func choice(_ action: String, _ item: String, _ symbol: String) -> some View {
        HStack(spacing: 6) {
            Text(action).font(.system(size: 12)).foregroundStyle(.secondary)
            HStack(spacing: 5) {
                Text(item).font(.system(size: 12, weight: .semibold))
                Image(systemName: symbol).font(.system(size: 8, weight: .bold)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.white.opacity(0.12)))
        }
    }

    private var settingsButton: some View {
        Button(L("Abrir Definições do Sistema", "Open System Settings"), action: guide.openPrivacySettings).buttonStyle(.notchMain)
    }

    private func text(_ markdown: String) -> some View {
        Text(LocalizedStringKey(markdown)).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
    }

    private func note(_ string: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "info.circle")
            Text(string).fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: 11)).foregroundStyle(.secondary)
    }
}
