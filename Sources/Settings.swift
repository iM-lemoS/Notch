import AppKit
import ServiceManagement
import SwiftUI

struct Prefs: Codable, Equatable {
    enum Screens: String, Codable, CaseIterable { case all, builtIn, external }
    enum Trigger: String, Codable, CaseIterable { case hover, click }
    enum Swipe: String, Codable, CaseIterable { case tabs, tracks, off }
    enum Background: String, Codable, CaseIterable { case black, glow, cover, color }
    enum BarStyle: String, Codable, CaseIterable { case bars, equalizer, dots }
    enum ArtworkShape: String, Codable, CaseIterable { case rounded, square, circle }

    // General
    var language = Language.system
    var screens = Screens.all
    var menuBarIcon = true
    var hideInFullscreen = true
    var hideWhenPaused = false
    // Open and close
    var trigger = Trigger.hover
    var openDelay = 0.15
    var closeDelay = 0.25
    var speed = 1.0
    var bounce = 0.4
    var cascade = true
    var swipe = Swipe.tabs
    var haptics = true
    // Look
    var compactArtwork = true
    var compactBars = true
    var compactTitle = true
    var pillTitleWidth = 130.0
    var panelWidth = 400.0
    var cornerRadius = 28.0
    var artworkTint = true
    var tint = [0.45, 0.85, 0.75]
    var background = Background.glow
    var backgroundStrength = 0.6
    var barStyle = BarStyle.bars
    var artworkShape = ArtworkShape.rounded
    var artworkGlow = true
    var border = false
    var progressHeight = 5.0
    // Music
    var showArtist = true
    var showProgress = true
    var showTrackButtons = true
    var showSkipButtons = true
    var skipSeconds = 10
    var showVolume = true
    var showSources = true
    var showTogether = true
    var browserControl = false
    var rememberVolumes = true
    // Calendar
    var showCalendar = true
    var hiddenCalendars: [String] = []
    var eventMinutes = 10 // 0: no alerts
    var onlyCalls = false
    var weekStart = 0 // see MonthGrid
    var weekNumbers = false
    var hideEventNames = false
    // Calls
    var callMode = true
    var pauseOnCall = false
    var ignoredMicrophoneApps: [String] = []
    // Teleprompter
    var promptSpeed = 130.0 // words per minute
    var promptSize = 22.0
    var promptWidth = 380.0
    var promptCountdown = true
    // Files and tools
    var showShelf = true
    var openOnDrag = true
    var showTools = true
    var compactTimer = true
    var timerSound = true
    var showBattery = true
    var batteryNotices = true
    var volumeNotices = false

    var sideVolume: Bool { showVolume && Mixer.canSetVolume }
    var tabs: [Tab] { [.music] + (showCalendar ? [.calendar] : []) + (showShelf ? [.shelf] : []) + (showTools ? [.tools] : []) }

    /// Ready-made looks: they change appearance only, not behavior.
    static let themes: [(pt: String, en: String, apply: (inout Prefs) -> Void)] = [
        ("Brilho", "Glow", { $0.background = .glow; $0.backgroundStrength = 0.6; $0.artworkTint = true; $0.artworkShape = .rounded
            $0.artworkGlow = true; $0.border = false; $0.barStyle = .bars; $0.cornerRadius = 28; $0.progressHeight = 5 }),
        ("Capa", "Cover", { $0.background = .cover; $0.backgroundStrength = 0.9; $0.artworkTint = true; $0.artworkShape = .rounded
            $0.artworkGlow = false; $0.border = false; $0.barStyle = .equalizer; $0.cornerRadius = 32; $0.progressHeight = 7 }),
        ("Disco", "Disc", { $0.background = .glow; $0.backgroundStrength = 1; $0.artworkTint = true; $0.artworkShape = .circle
            $0.artworkGlow = true; $0.border = true; $0.barStyle = .dots; $0.cornerRadius = 40; $0.progressHeight = 4 }),
        ("Sóbrio", "Plain", { $0.background = .black; $0.artworkTint = false; $0.tint = [1, 1, 1]; $0.artworkShape = .square
            $0.artworkGlow = false; $0.border = false; $0.barStyle = .bars; $0.cornerRadius = 20; $0.progressHeight = 3 }),
    ]

    static let skipOptions = [5, 10, 15, 30]
    static let eventOptions = [0, 5, 10, 15, 30]

    /// Reads what was saved on top of the defaults, so that new options in a future
    /// version do not erase earlier choices.
    static func load(from data: Data?) -> Prefs {
        guard let data, let saved = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let base = try? JSONEncoder().encode(Prefs()),
              var merged = try? JSONSerialization.jsonObject(with: base) as? [String: Any] else { return Prefs() }
        merged.merge(saved) { $1 }
        guard let json = try? JSONSerialization.data(withJSONObject: merged),
              let prefs = try? JSONDecoder().decode(Prefs.self, from: json), prefs.tint.count == 3 else { return Prefs() }
        return prefs
    }
}

final class Settings: ObservableObject {
    private static let key = "prefs"
    private let defaults: UserDefaults

    @Published var prefs: Prefs {
        didSet {
            Language.current = prefs.language
            MonthGrid.weekStart = prefs.weekStart
            guard prefs != oldValue, let data = try? JSONEncoder().encode(prefs) else { return }
            defaults.set(data, forKey: Settings.key)
        }
    }

    let memory: AppMemory

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        memory = AppMemory(defaults: defaults)
        prefs = Prefs.load(from: defaults.data(forKey: Settings.key))
        Language.current = prefs.language
        MonthGrid.weekStart = prefs.weekStart
    }

    var tint: NSColor {
        get { NSColor(srgbRed: prefs.tint[0], green: prefs.tint[1], blue: prefs.tint[2], alpha: 1) }
        set {
            guard let c = newValue.usingColorSpace(.sRGB) else { return }
            prefs.tint = [c.redComponent, c.greenComponent, c.blueComponent]
        }
    }
}

struct SettingsView: View {
    @ObservedObject var settings: Settings
    var agenda: Agenda
    var preview: () -> Void
    @LocalState private var login = SMAppService.mainApp.status == .enabled
    @LocalState private var loginError: String?

    var body: some View {
        TabView {
            general.tabItem { Label(L("Geral", "General"), systemImage: "gearshape") }
            motion.tabItem { Label(L("Abrir e fechar", "Open and close"), systemImage: "arrow.up.and.down") }
            look.tabItem { Label(L("Aspeto", "Look"), systemImage: "paintbrush") }
            controls.tabItem { Label(L("Música", "Music"), systemImage: "music.note") }
            CalendarSettings(settings: settings, agenda: agenda).tabItem { Label(L("Calendário", "Calendar"), systemImage: "calendar") }
            CallSettings(settings: settings).tabItem { Label(L("Chamadas", "Calls"), systemImage: "mic") }
            tools.tabItem { Label(L("Ficheiros e ferramentas", "Files and tools"), systemImage: "tray.full") }
        }
        .padding(.top, 8)
        .frame(width: 600, height: 540)
    }

    private var general: some View {
        Form {
            Section {
                Toggle(L("Abrir ao iniciar sessão", "Open at login"), isOn: Binding(get: { login }, set: setLogin))
                if let loginError { Text(loginError).font(.caption).foregroundStyle(.red) }
                Toggle(L("Mostrar ícone na barra de menus", "Show menu bar icon"), isOn: $settings.prefs.menuBarIcon)
            } footer: {
                Text(L("Sem o ícone, chegas aqui pela roda dentada no notch ou abrindo o Notch outra vez.", "Without the icon, get here from the gear in the notch or by opening Notch again."))
            }
            Section {
                Picker(L("Idioma", "Language"), selection: $settings.prefs.language) {
                    Text(L("Do sistema", "System")).tag(Language.system)
                    Text("Português").tag(Language.pt)
                    Text("English").tag(Language.en)
                }
            }
            Section {
                Picker(L("Mostrar em", "Show on"), selection: $settings.prefs.screens) {
                    Text(L("Todos os ecrãs", "All displays")).tag(Prefs.Screens.all)
                    Text(L("Só no ecrã do Mac", "Mac display only")).tag(Prefs.Screens.builtIn)
                    Text(L("Só nos ecrãs externos", "External displays only")).tag(Prefs.Screens.external)
                }
                Toggle(L("Esconder a pílula em ecrã inteiro", "Hide the pill in full screen"), isOn: $settings.prefs.hideInFullscreen)
                Toggle(L("Esconder quando está em pausa", "Hide while paused"), isOn: $settings.prefs.hideWhenPaused)
            }
            Section {
                HStack {
                    Button(L("Repor predefinições", "Restore defaults")) { settings.prefs = Prefs() }
                    Spacer()
                    Button(L("Sair do Notch", "Quit Notch")) { NSApp.terminate(nil) }
                }
            }
        }
        .formStyle(.grouped)
    }

    private var motion: some View {
        Form {
            Section {
                Picker(L("Abrir", "Open"), selection: $settings.prefs.trigger) {
                    Text(L("Ao passar o rato", "On hover")).tag(Prefs.Trigger.hover)
                    Text(L("Ao clicar", "On click")).tag(Prefs.Trigger.click)
                }
                if settings.prefs.trigger == .hover {
                    slider(L("Espera para abrir", "Delay before opening"), $settings.prefs.openDelay, 0...1, step: 0.05, seconds)
                }
                slider(L("Espera para fechar", "Delay before closing"), $settings.prefs.closeDelay, 0...2, step: 0.05, seconds)
            }
            Section(L("Animação", "Animation")) {
                slider(L("Velocidade", "Speed"), $settings.prefs.speed, 0.5...2, step: 0.1) { String(format: "%.1f×", $0) }
                slider(L("Ressalto", "Bounce"), $settings.prefs.bounce, 0...1, step: 0.05, percent)
                Toggle(L("Conteúdo entra em sequência", "Reveal content in sequence"), isOn: $settings.prefs.cascade)
                Button(L("Experimentar", "Try it"), action: preview)
            }
            Section(L("Gestos", "Gestures")) {
                Picker(L("Deslizar com dois dedos no painel", "Two-finger swipe on the panel"), selection: $settings.prefs.swipe) {
                    Text(L("Muda de separador", "Switches tab")).tag(Prefs.Swipe.tabs)
                    Text(L("Muda de faixa", "Changes track")).tag(Prefs.Swipe.tracks)
                    Text(L("Não faz nada", "Does nothing")).tag(Prefs.Swipe.off)
                }
                Toggle(L("Vibração do trackpad ao abrir", "Trackpad haptics when opening"), isOn: $settings.prefs.haptics)
            }
        }
        .formStyle(.grouped)
    }

    private var look: some View {
        Form {
            Section(L("Temas", "Themes")) {
                HStack {
                    ForEach(Prefs.themes.indices, id: \.self) { i in
                        Button(L(Prefs.themes[i].pt, Prefs.themes[i].en)) { Prefs.themes[i].apply(&settings.prefs); preview() }.frame(maxWidth: .infinity)
                    }
                }
            }
            Section(L("Fundo e cor", "Background and color")) {
                Picker(L("Fundo", "Background"), selection: $settings.prefs.background) {
                    Text(L("Preto", "Black")).tag(Prefs.Background.black)
                    Text(L("Brilho", "Glow")).tag(Prefs.Background.glow)
                    Text(L("Capa desfocada", "Blurred cover")).tag(Prefs.Background.cover)
                    Text(L("Cor em degradê", "Color gradient")).tag(Prefs.Background.color)
                }
                if settings.prefs.background != .black {
                    slider(L("Intensidade", "Intensity"), $settings.prefs.backgroundStrength, 0.1...1, step: 0.05, percent)
                }
                Toggle(L("Usar a cor da capa", "Use the cover's color"), isOn: $settings.prefs.artworkTint)
                if !settings.prefs.artworkTint {
                    ColorPicker(L("Cor de destaque", "Accent color"), selection: Binding(
                        get: { Color(nsColor: settings.tint) },
                        set: { settings.tint = NSColor($0) }), supportsOpacity: false)
                }
                Toggle(L("Contorno colorido", "Colored outline"), isOn: $settings.prefs.border)
                Button(L("Experimentar", "Try it"), action: preview)
            }
            Section(L("Capa e barras", "Cover and bars")) {
                Picker(L("Forma da capa", "Cover shape"), selection: $settings.prefs.artworkShape) {
                    Text(L("Arredondada", "Rounded")).tag(Prefs.ArtworkShape.rounded)
                    Text(L("Quadrada", "Square")).tag(Prefs.ArtworkShape.square)
                    Text(L("Disco", "Disc")).tag(Prefs.ArtworkShape.circle)
                }
                Toggle(L("Brilho à volta da capa", "Glow around the cover"), isOn: $settings.prefs.artworkGlow)
                Picker(L("Barrinhas", "Bars"), selection: $settings.prefs.barStyle) {
                    Text(L("Onda", "Wave")).tag(Prefs.BarStyle.bars)
                    Text(L("Equalizador", "Equalizer")).tag(Prefs.BarStyle.equalizer)
                    Text(L("Pontos", "Dots")).tag(Prefs.BarStyle.dots)
                }
                slider(L("Espessura do progresso", "Progress bar thickness"), $settings.prefs.progressHeight, 2...10, step: 1, points)
            }
            Section(L("Fechado", "Closed")) {
                Toggle(L("Capa", "Cover"), isOn: $settings.prefs.compactArtwork)
                Toggle(L("Barrinhas animadas", "Animated bars"), isOn: $settings.prefs.compactBars)
                Toggle(L("Título, nos ecrãs sem notch", "Title, on displays without a notch"), isOn: $settings.prefs.compactTitle)
                if settings.prefs.compactTitle {
                    slider(L("Espaço para o título", "Title width"), $settings.prefs.pillTitleWidth, 80...260, step: 10, points)
                }
            }
            Section(L("Aberto", "Open")) {
                slider(L("Largura do painel", "Panel width"), $settings.prefs.panelWidth, 380...620, step: 10, points)
                slider(L("Cantos redondos", "Corner radius"), $settings.prefs.cornerRadius, 8...40, step: 2, points)
            }
        }
        .formStyle(.grouped)
    }

    private var controls: some View {
        Form {
            Section(L("Mostrar no painel aberto", "Show in the open panel")) {
                Toggle(L("Artista", "Artist"), isOn: $settings.prefs.showArtist)
                Toggle(L("Barra de progresso", "Progress bar"), isOn: $settings.prefs.showProgress)
                if Mixer.canSetVolume { Toggle(L("Volume da app", "App volume"), isOn: $settings.prefs.showVolume) }
                Toggle(L("Anterior e seguinte", "Previous and next"), isOn: $settings.prefs.showTrackButtons)
                Toggle(L("Recuar e avançar", "Skip back and forward"), isOn: $settings.prefs.showSkipButtons)
                if settings.prefs.showSkipButtons {
                    Picker(L("Saltar", "Skip"), selection: $settings.prefs.skipSeconds) {
                        ForEach(Prefs.skipOptions, id: \.self) { Text(L("\($0) segundos", "\($0) seconds")).tag($0) }
                    }
                }
            }
            Section {
                Toggle(L("Botão das fontes de som", "Sound sources button"), isOn: $settings.prefs.showSources)
                if settings.prefs.showSources {
                    Toggle(L("Mostrar logo todas as que estão a tocar", "Show all that are playing right away"), isOn: $settings.prefs.showTogether)
                }
            } footer: {
                Text(L("Mostra as apps que estão a tocar, cada uma com o seu volume. Mudar o volume de uma app precisa do macOS 14.2 e da autorização para gravar o áudio do sistema: o som passa pelo Notch e nada é guardado.",
                       "Shows the apps that are playing, each with its own volume. Changing an app's volume needs macOS 14.2 and permission to record system audio: the sound goes through Notch and nothing is saved."))
            }
            if settings.prefs.showSources, Mixer.canSetVolume {
                Section {
                    Toggle(L("Lembrar o volume e a saída de cada app", "Remember the volume and output of each app"), isOn: $settings.prefs.rememberVolumes)
                    if settings.prefs.rememberVolumes { SavedApps(memory: settings.memory) }
                } footer: {
                    Text(L("Cada app volta ao volume e ao sítio que lhe deste, mesmo depois de reiniciar o Mac. O silêncio não é guardado.",
                           "Each app goes back to the volume and output you gave it, even after restarting the Mac. Silence is not saved."))
                }
            }
            if settings.prefs.showSources {
                Section {
                    Toggle(L("Controlar vídeos no Chrome e no Brave", "Control videos in Chrome and Brave"), isOn: $settings.prefs.browserControl)
                } footer: {
                    Text(L("Pausa e retoma vídeos do browser mesmo com outra app a tocar. Liga-se sozinho quando usas o play/pausa do browser no notch pela primeira vez, com um guia para o que faltar.",
                           "Pauses and resumes browser videos even while another app is playing. It turns on by itself the first time you use the browser's play/pause in the notch, with a guide for whatever is missing."))
                }
            }
            Section { Button(L("Experimentar", "Try it"), action: preview) }
        }
        .formStyle(.grouped)
    }

    private var tools: some View {
        Form {
            Section(L("Ficheiros", "Files")) {
                Toggle(L("Separador de ficheiros", "Files tab"), isOn: $settings.prefs.showShelf)
                if settings.prefs.showShelf {
                    Toggle(L("Abrir ao arrastar ficheiros para o notch", "Open when dragging files to the notch"), isOn: $settings.prefs.openOnDrag)
                }
            }
            Section(L("Ferramentas", "Tools")) {
                Toggle(L("Separador de ferramentas", "Tools tab"), isOn: $settings.prefs.showTools)
                Toggle(L("Temporizador no notch fechado", "Timer in the closed notch"), isOn: $settings.prefs.compactTimer)
                Toggle(L("Som quando o temporizador acaba", "Sound when the timer ends"), isOn: $settings.prefs.timerSound)
            }
            Section {
                Toggle(L("Bateria no painel", "Battery in the panel"), isOn: $settings.prefs.showBattery)
                Toggle(L("Avisar ao ligar o carregador e com bateria fraca", "Notify on charger changes and low battery"), isOn: $settings.prefs.batteryNotices)
                Toggle(L("Mostrar o volume quando muda", "Show volume when it changes"), isOn: $settings.prefs.volumeNotices)
            } header: { Text(L("Avisos", "Notices")) } footer: { Text(L("O indicador de volume do macOS continua a aparecer.", "The macOS volume indicator still appears.")) }
        }
        .formStyle(.grouped)
    }

    private func slider(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, step: Double,
                        _ format: (Double) -> String) -> some View {
        LabeledContent(title) {
            HStack {
                // Rounds here instead of using `step:`, which draws a tick for every step.
                Slider(value: Binding(get: { value.wrappedValue },
                                      set: { value.wrappedValue = ($0 / step).rounded() * step }), in: range)
                    .frame(width: 170).labelsHidden().accessibilityLabel(title)
                Text(format(value.wrappedValue)).monospacedDigit().foregroundStyle(.secondary)
                    .frame(width: 52, alignment: .trailing)
            }
        }
    }

    private func seconds(_ v: Double) -> String { String(format: "%.2f s", v) }
    private func percent(_ v: Double) -> String { "\(Int((v * 100).rounded()))%" }
    private func points(_ v: Double) -> String { "\(Int(v)) pt" }

    private func setLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginError = nil
        } catch { loginError = error.localizedDescription }
        login = SMAppService.mainApp.status == .enabled
    }
}

/// Apps with a saved volume or output, each with a button to forget it.
struct SavedApps: View {
    @ObservedObject var memory: AppMemory
    /// At 100% nothing is saved, but the row stays while the window is open, so that it does not vanish mid-drag.
    @LocalState private var kept: Set<String> = []

    var body: some View {
        let apps = kept.union(memory.volumes.keys).union(memory.outputs.keys).map { (id: $0, app: SavedApps.find($0)) }
            .sorted { ($0.app.name.lowercased(), $0.id) < ($1.app.name.lowercased(), $1.id) }
        ForEach(apps, id: \.id) { item in
            HStack(spacing: 8) {
                Image(nsImage: item.app.icon).resizable().frame(width: 18, height: 18)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.app.name)
                    if let output = memory.outputs[item.id] { Text(output.name).font(.caption).foregroundStyle(.secondary) }
                }
                .lineLimit(1)
                Spacer()
                let volume = memory.volumes[item.id] ?? 1
                Slider(value: Binding(get: { volume }, set: {
                    kept.insert(item.id)
                    memory.set(($0 * 100).rounded() / 100, for: item.id)
                }), in: 0.01...1)
                    .frame(width: 130).labelsHidden().accessibilityLabel(L("Volume de \(item.app.name)", "\(item.app.name) volume"))
                Text("\(Int((volume * 100).rounded()))%").monospacedDigit().foregroundStyle(.secondary).frame(width: 42, alignment: .trailing)
                Button { kept.remove(item.id); memory.forget(item.id) } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                    .buttonStyle(.plain)
                    .help(L("Esquecer e voltar ao normal", "Forget and go back to normal"))
                    .accessibilityLabel(L("Esquecer \(item.app.name)", "Forget \(item.app.name)"))
            }
        }
    }

    static func find(_ bundle: String) -> (name: String, icon: NSImage) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else {
            return (bundle, NSWorkspace.shared.icon(for: .application)) // no longer installed
        }
        return (FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: ""), NSWorkspace.shared.icon(forFile: url.path))
    }
}
