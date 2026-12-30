import AppKit
import ServiceManagement
import SwiftUI

struct Prefs: Codable, Equatable {
    enum Screens: String, Codable, CaseIterable { case all, builtIn, external }
    enum Trigger: String, Codable, CaseIterable { case hover, click }
    enum Swipe: String, Codable, CaseIterable { case tabs, tracks, off }
    enum Background: String, Codable, CaseIterable { case glass, black, glow, cover, color }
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
    var background = Background.glass
    var backgroundStrength = 0.6
    var glassOffered = true // whoever had the previous default moves to glass, once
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
    var promptManual = false // moved by hand, with two fingers
    // Windows
    var windows = true
    var hiddenLayouts: [String] = []
    var windowGap = 8.0
    var fillRest = true
    // Files and tools
    var showShelf = true
    var reduceQuality = FileTools.Quality.medium
    var resultsInDownloads = false
    var openOnDrag = true
    var arrivals = false // off until the user says so: it needs access to folders
    var arrivalsInvite = true
    var arriveScreenshots = true
    var arriveDownloads = true
    var arriveFolder = ""
    var arriveIconOnly = false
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
        ("Vidro", "Glass", { $0.background = .glass; $0.backgroundStrength = 0.6; $0.artworkTint = true; $0.artworkShape = .rounded
            $0.artworkGlow = true; $0.border = false; $0.barStyle = .bars; $0.cornerRadius = 28; $0.progressHeight = 5 }),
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
        if saved["glassOffered"] == nil, saved["background"] as? String == Background.glow.rawValue { merged["background"] = Background.glass.rawValue }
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
    static let size = NSSize(width: 760, height: 580)
    @ObservedObject var settings: Settings
    var agenda: Agenda
    var windows: Windows
    var preview: () -> Void
    @LocalState private var login = SMAppService.mainApp.status == .enabled
    @LocalState private var loginError: String?
    @LocalState var section = Section.general

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            VStack(alignment: .leading, spacing: 14) {
                Text(section.name).font(.system(size: 20, weight: .bold)).foregroundStyle(.white).padding(.horizontal, 26).padding(.top, 26).accessibilityAddTraits(.isHeader)
                Group {
                    switch section {
                    case .general: general
                    case .motion: motion
                    case .look: look
                    case .music: controls
                    case .calendar: CalendarSettings(settings: settings, agenda: agenda)
                    case .calls: CallSettings(settings: settings)
                    case .windows: WindowSettings(settings: settings, windows: windows)
                    case .tools: tools
                    }
                }
                .id(section) // each one starts at the top
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
    }

    enum Section: CaseIterable {
        case general, motion, look, music, calendar, calls, windows, tools
        var name: String {
            switch self {
            case .general: L("Geral", "General")
            case .motion: L("Abrir e fechar", "Open and close")
            case .look: L("Aspeto", "Look")
            case .music: L("Música", "Music")
            case .calendar: L("Calendário", "Calendar")
            case .calls: L("Chamadas", "Calls")
            case .windows: L("Janelas", "Windows")
            case .tools: L("Ficheiros e ferramentas", "Files and tools")
            }
        }
        var symbol: String {
            switch self {
            case .general: "gearshape.fill"
            case .motion: "arrow.up.and.down"
            case .look: "paintbrush.fill"
            case .music: "music.note"
            case .calendar: "calendar"
            case .calls: "mic.fill"
            case .windows: "rectangle.split.2x1.fill"
            case .tools: "tray.full.fill"
            }
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(Section.allCases, id: \.self) { item in SidebarItem(item: item, selected: item == section) { section = item } }
            Spacer()
            HStack(spacing: 8) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 26, height: 26)
                Text("Notch \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")").font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.5))
            }
            .padding(.leading, 8)
        }
        .padding(.top, 52).padding(.bottom, 18).padding(.horizontal, 12)
        .frame(width: 208)
        .background(.white.opacity(0.045))
        .overlay(alignment: .trailing) { Rectangle().fill(.white.opacity(0.07)).frame(width: 1) }
    }

    private var general: some View {
        Page {
            Card(footer: L("Sem o ícone, chegas aqui pela roda dentada no notch ou abrindo o Notch outra vez.", "Without the icon, get here from the gear in the notch or by opening Notch again.")) {
                Toggle(L("Abrir ao iniciar sessão", "Open at login"), isOn: Binding(get: { login }, set: setLogin))
                if let loginError { Text(loginError).font(.caption).foregroundStyle(.red) }
                Toggle(L("Mostrar ícone na barra de menus", "Show menu bar icon"), isOn: $settings.prefs.menuBarIcon)
            }
            Card {
                Choice(L("Idioma", "Language"), $settings.prefs.language, [
                    (Language.system, L("Do sistema", "System")),
                    (Language.pt, "Português"),
                    (Language.en, "English"),
                ])
            }
            Card {
                Choice(L("Mostrar em", "Show on"), $settings.prefs.screens, [
                    (Prefs.Screens.all, L("Todos os ecrãs", "All displays")),
                    (Prefs.Screens.builtIn, L("Só no ecrã do Mac", "Mac display only")),
                    (Prefs.Screens.external, L("Só nos ecrãs externos", "External displays only")),
                ])
                Toggle(L("Esconder a pílula em ecrã inteiro", "Hide the pill in full screen"), isOn: $settings.prefs.hideInFullscreen)
                Toggle(L("Esconder quando está em pausa", "Hide while paused"), isOn: $settings.prefs.hideWhenPaused)
            }
            Card {
                HStack {
                    Button(L("Repor predefinições", "Restore defaults")) { settings.prefs = Prefs() }
                    Spacer()
                    Button(L("Sair do Notch", "Quit Notch")) { NSApp.terminate(nil) }
                }
            }
        }
    }

    private var motion: some View {
        Page {
            Card {
                Choice(L("Abrir", "Open"), $settings.prefs.trigger, [
                    (Prefs.Trigger.hover, L("Ao passar o rato", "On hover")),
                    (Prefs.Trigger.click, L("Ao clicar", "On click")),
                ])
                if settings.prefs.trigger == .hover {
                    slider(L("Espera para abrir", "Delay before opening"), $settings.prefs.openDelay, 0...1, step: 0.05, seconds)
                }
                slider(L("Espera para fechar", "Delay before closing"), $settings.prefs.closeDelay, 0...2, step: 0.05, seconds)
            }
            Card(L("Animação", "Animation")) {
                slider(L("Velocidade", "Speed"), $settings.prefs.speed, 0.5...2, step: 0.1) { String(format: "%.1f×", $0) }
                slider(L("Ressalto", "Bounce"), $settings.prefs.bounce, 0...1, step: 0.05, percent)
                Toggle(L("Conteúdo entra em sequência", "Reveal content in sequence"), isOn: $settings.prefs.cascade)
                Button(L("Experimentar", "Try it"), action: preview)
            }
            Card(L("Gestos", "Gestures")) {
                Choice(L("Deslizar com dois dedos no painel", "Two-finger swipe on the panel"), $settings.prefs.swipe, [
                    (Prefs.Swipe.tabs, L("Muda de separador", "Switches tab")),
                    (Prefs.Swipe.tracks, L("Muda de faixa", "Changes track")),
                    (Prefs.Swipe.off, L("Não faz nada", "Does nothing")),
                ])
                Toggle(L("Vibração do trackpad ao abrir", "Trackpad haptics when opening"), isOn: $settings.prefs.haptics)
            }
        }
    }

    private var look: some View {
        Page {
            Card(L("Temas", "Themes")) {
                HStack {
                    ForEach(Prefs.themes.indices, id: \.self) { i in
                        Button(L(Prefs.themes[i].pt, Prefs.themes[i].en)) { Prefs.themes[i].apply(&settings.prefs); preview() }.frame(maxWidth: .infinity)
                    }
                }
            }
            Card(L("Fundo e cor", "Background and color")) {
                Choice(L("Fundo", "Background"), $settings.prefs.background, [
                    (Prefs.Background.glass, L("Vidro", "Glass")),
                    (Prefs.Background.black, L("Preto", "Black")),
                    (Prefs.Background.glow, L("Brilho", "Glow")),
                    (Prefs.Background.cover, L("Capa desfocada", "Blurred cover")),
                    (Prefs.Background.color, L("Cor em degradê", "Color gradient")),
                ])
                if settings.prefs.background != .black {
                    slider(settings.prefs.background == .glass ? L("Transparência", "Transparency") : L("Intensidade", "Intensity"), $settings.prefs.backgroundStrength, 0.1...1, step: 0.05, percent)
                }
                Toggle(L("Usar a cor da capa", "Use the cover's color"), isOn: $settings.prefs.artworkTint)
                if !settings.prefs.artworkTint {
                    Row(L("Cor de destaque", "Accent color")) {
                        ColorPicker(L("Cor de destaque", "Accent color"), selection: Binding(
                            get: { Color(nsColor: settings.tint) },
                            set: { settings.tint = NSColor($0) }), supportsOpacity: false).labelsHidden()
                    }
                }
                Toggle(L("Contorno colorido", "Colored outline"), isOn: $settings.prefs.border)
                Button(L("Experimentar", "Try it"), action: preview)
            }
            Card(L("Capa e barras", "Cover and bars")) {
                Choice(L("Forma da capa", "Cover shape"), $settings.prefs.artworkShape, [
                    (Prefs.ArtworkShape.rounded, L("Arredondada", "Rounded")),
                    (Prefs.ArtworkShape.square, L("Quadrada", "Square")),
                    (Prefs.ArtworkShape.circle, L("Disco", "Disc")),
                ])
                Toggle(L("Brilho à volta da capa", "Glow around the cover"), isOn: $settings.prefs.artworkGlow)
                Choice(L("Barrinhas", "Bars"), $settings.prefs.barStyle, [
                    (Prefs.BarStyle.bars, L("Onda", "Wave")),
                    (Prefs.BarStyle.equalizer, L("Equalizador", "Equalizer")),
                    (Prefs.BarStyle.dots, L("Pontos", "Dots")),
                ])
                slider(L("Espessura do progresso", "Progress bar thickness"), $settings.prefs.progressHeight, 2...10, step: 1, points)
            }
            Card(L("Fechado", "Closed")) {
                Toggle(L("Capa", "Cover"), isOn: $settings.prefs.compactArtwork)
                Toggle(L("Barrinhas animadas", "Animated bars"), isOn: $settings.prefs.compactBars)
                Toggle(L("Título, nos ecrãs sem notch", "Title, on displays without a notch"), isOn: $settings.prefs.compactTitle)
                if settings.prefs.compactTitle {
                    slider(L("Espaço para o título", "Title width"), $settings.prefs.pillTitleWidth, 80...260, step: 10, points)
                }
            }
            Card(L("Aberto", "Open")) {
                slider(L("Largura do painel", "Panel width"), $settings.prefs.panelWidth, 380...620, step: 10, points)
                slider(L("Cantos redondos", "Corner radius"), $settings.prefs.cornerRadius, 8...40, step: 2, points)
            }
        }
    }

    private var controls: some View {
        Page {
            Card(L("Mostrar no painel aberto", "Show in the open panel")) {
                Toggle(L("Artista", "Artist"), isOn: $settings.prefs.showArtist)
                Toggle(L("Barra de progresso", "Progress bar"), isOn: $settings.prefs.showProgress)
                if Mixer.canSetVolume { Toggle(L("Volume da app", "App volume"), isOn: $settings.prefs.showVolume) }
                Toggle(L("Anterior e seguinte", "Previous and next"), isOn: $settings.prefs.showTrackButtons)
                Toggle(L("Recuar e avançar", "Skip back and forward"), isOn: $settings.prefs.showSkipButtons)
                if settings.prefs.showSkipButtons {
                    Choice(L("Saltar", "Skip"), $settings.prefs.skipSeconds, Prefs.skipOptions.map { ($0, "\($0) s") })
                }
            }
            Card(footer: L("Mostra as apps que estão a tocar, cada uma com o seu volume. Mudar o volume de uma app precisa do macOS 14.2 e da autorização para gravar o áudio do sistema: o som passa pelo Notch e nada é guardado.", "Shows the apps that are playing, each with its own volume. Changing an app's volume needs macOS 14.2 and permission to record system audio: the sound goes through Notch and nothing is saved.")) {
                Toggle(L("Botão das fontes de som", "Sound sources button"), isOn: $settings.prefs.showSources)
                if settings.prefs.showSources {
                    Toggle(L("Mostrar logo todas as que estão a tocar", "Show all that are playing right away"), isOn: $settings.prefs.showTogether)
                }
            }
            if settings.prefs.showSources, Mixer.canSetVolume {
                Card(footer: L("Cada app volta ao volume e ao sítio que lhe deste, mesmo depois de reiniciar o Mac. O silêncio não é guardado.", "Each app goes back to the volume and output you gave it, even after restarting the Mac. Silence is not saved.")) {
                    Toggle(L("Lembrar o volume e a saída de cada app", "Remember the volume and output of each app"), isOn: $settings.prefs.rememberVolumes)
                    if settings.prefs.rememberVolumes { SavedApps(memory: settings.memory) }
                }
            }
            if settings.prefs.showSources {
                Card(footer: L("Pausa e retoma vídeos do browser mesmo com outra app a tocar. Liga-se sozinho quando usas o play/pausa do browser no notch pela primeira vez, com um guia para o que faltar.", "Pauses and resumes browser videos even while another app is playing. It turns on by itself the first time you use the browser's play/pause in the notch, with a guide for whatever is missing.")) {
                    Toggle(L("Controlar vídeos no Chrome e no Brave", "Control videos in Chrome and Brave"), isOn: $settings.prefs.browserControl)
                }
            }
            Card { Button(L("Experimentar", "Try it"), action: preview) }
        }
    }

    private var tools: some View {
        Page {
            Card(L("Ficheiros", "Files")) {
                Toggle(L("Separador de ficheiros", "Files tab"), isOn: $settings.prefs.showShelf)
                if settings.prefs.showShelf {
                    Toggle(L("Abrir ao arrastar ficheiros para o notch", "Open when dragging files to the notch"), isOn: $settings.prefs.openOnDrag)
                }
            }
            if settings.prefs.showShelf {
                Card(L("Ações nos ficheiros", "File actions"), footer: L("Clica com o botão direito num ficheiro. Com ⌘ + clique escolhes vários. O original nunca muda: o resultado é sempre um ficheiro novo.", "Right-click a file. Use ⌘-click to pick several. The original never changes: the result is always a new file.")) {
                    Choice(L("Ao reduzir imagens", "When making images smaller"), $settings.prefs.reduceQuality, [(.low, L("Muito pequena", "Very small")), (.medium, L("Equilibrada", "Balanced")), (.high, L("Boa qualidade", "Good quality"))])
                    Choice(L("Guardar resultados", "Save results"), $settings.prefs.resultsInDownloads, [(false, L("Junto ao original", "Next to the original")), (true, "Downloads")])
                }
                Card(L("Acabado de chegar", "Just arrived"), footer: L("O macOS vai pedir acesso a cada pasta. O Notch não copia, move nem envia nada. As capturas só chegam quando a miniatura do macOS sai do canto do ecrã; para ser imediato, desliga-a nas opções de captura (⇧⌘5).", "macOS will ask for access to each folder. Notch does not copy, move or send anything. Screenshots arrive only when the macOS thumbnail leaves the corner of the screen; to get them at once, turn it off in the screenshot options (⇧⌘5).")) {
                    Toggle(L("Mostrar ficheiros acabados de chegar", "Show files that have just arrived"), isOn: $settings.prefs.arrivals)
                    if settings.prefs.arrivals {
                        Toggle(L("Capturas de ecrã", "Screenshots"), isOn: $settings.prefs.arriveScreenshots)
                        Toggle("Downloads", isOn: $settings.prefs.arriveDownloads)
                        Row(L("Outra pasta", "Another folder")) {
                            HStack {
                                if settings.prefs.arriveFolder.isEmpty { Button(L("Escolher…", "Choose…"), action: chooseFolder) } else {
                                    Text(Arrivals.name(URL(fileURLWithPath: settings.prefs.arriveFolder))).lineLimit(1).truncationMode(.middle).help(settings.prefs.arriveFolder)
                                    Button(L("Mudar…", "Change…"), action: chooseFolder)
                                    Button(L("Tirar", "Remove")) { settings.prefs.arriveFolder = "" }
                                }
                            }
                        }
                        Toggle(L("No notch fechado, mostrar só o ícone", "In the closed notch, show only the icon"), isOn: $settings.prefs.arriveIconOnly)
                    }
                }
            }
            Card(L("Ferramentas", "Tools")) {
                Toggle(L("Separador de ferramentas", "Tools tab"), isOn: $settings.prefs.showTools)
                Toggle(L("Temporizador no notch fechado", "Timer in the closed notch"), isOn: $settings.prefs.compactTimer)
                Toggle(L("Som quando o temporizador acaba", "Sound when the timer ends"), isOn: $settings.prefs.timerSound)
            }
            Card(L("Avisos", "Notices"), footer: L("O indicador de volume do macOS continua a aparecer.", "The macOS volume indicator still appears.")) {
                Toggle(L("Bateria no painel", "Battery in the panel"), isOn: $settings.prefs.showBattery)
                Toggle(L("Avisar ao ligar o carregador e com bateria fraca", "Notify on charger changes and low battery"), isOn: $settings.prefs.batteryNotices)
                Toggle(L("Mostrar o volume quando muda", "Show volume when it changes"), isOn: $settings.prefs.volumeNotices)
            }
        }
    }

    private struct SidebarItem: View {
        var item: Section
        var selected: Bool
        var action: () -> Void
        @Environment(\.accent) private var accent
        @LocalState private var hover = false

        var body: some View {
            Button(action: action) {
                HStack(spacing: 9) {
                    Image(systemName: item.symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(selected ? accent : .white.opacity(0.6)).frame(width: 18)
                    Text(item.name).font(.system(size: 13, weight: selected ? .semibold : .medium)).foregroundStyle(.white.opacity(selected ? 1 : 0.75))
                        .lineLimit(1).minimumScaleFactor(0.85)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 9).frame(height: 32)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(accent.opacity(selected ? 0.16 : 0)))
                .background { let shape = RoundedRectangle(cornerRadius: 10, style: .continuous); if selected { Glass(shape) } else { Plain(shape, amount: hover ? 0.8 : 0) } }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).onHover { hover = $0 }.accessibilityAddTraits(selected ? .isSelected : [])
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        if panel.runModal() == .OK, let url = panel.url { settings.prefs.arriveFolder = url.path }
    }

    private func slider(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, step: Double,
                        _ format: @escaping (Double) -> String) -> some View {
        Row(title) { Dial(title: title, value: value, range: range, step: step, format: format) }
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
                Dial(title: L("Volume de \(item.app.name)", "\(item.app.name) volume"), value: Binding(get: { volume }, set: {
                    kept.insert(item.id)
                    memory.set(($0 * 100).rounded() / 100, for: item.id)
                }), range: 0.01...1, step: 0.01, width: 130, room: 42) { "\(Int(($0 * 100).rounded()))%" }
                RemoveButton(help: L("Esquecer e voltar ao normal", "Forget and go back to normal"), label: L("Esquecer \(item.app.name)", "Forget \(item.app.name)")) {
                    kept.remove(item.id)
                    memory.forget(item.id)
                }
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
