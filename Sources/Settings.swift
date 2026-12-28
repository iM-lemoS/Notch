import AppKit
import ServiceManagement
import SwiftUI

struct Prefs: Codable, Equatable {
    enum Screens: String, Codable, CaseIterable { case all, builtIn, external }
    enum Trigger: String, Codable, CaseIterable { case hover, click }

    // Geral
    var screens = Screens.all
    var menuBarIcon = true
    var hideInFullscreen = true
    var hideWhenPaused = false
    // Abrir e fechar
    var trigger = Trigger.hover
    var openDelay = 0.15
    var closeDelay = 0.25
    var speed = 1.0
    var bounce = 0.4
    var cascade = true
    // Aspeto
    var compactArtwork = true
    var compactBars = true
    var compactTitle = true
    var pillTitleWidth = 130.0
    var panelWidth = 400.0
    var cornerRadius = 28.0
    var artworkTint = true
    var tint = [0.45, 0.85, 0.75]
    // Controlos
    var showArtist = true
    var showProgress = true
    var showTrackButtons = true
    var showSkipButtons = true
    var skipSeconds = 10

    static let skipOptions = [5, 10, 15, 30]

    /// Lê o que foi guardado por cima dos valores de origem, para que opções novas numa
    /// versão futura não apaguem as escolhas antigas.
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
            guard prefs != oldValue, let data = try? JSONEncoder().encode(prefs) else { return }
            defaults.set(data, forKey: Settings.key)
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        prefs = Prefs.load(from: defaults.data(forKey: Settings.key))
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
    var preview: () -> Void
    @LocalState private var login = SMAppService.mainApp.status == .enabled
    @LocalState private var loginError: String?

    var body: some View {
        TabView {
            general.tabItem { Label("Geral", systemImage: "gearshape") }
            motion.tabItem { Label("Abrir e fechar", systemImage: "arrow.up.and.down") }
            look.tabItem { Label("Aspeto", systemImage: "paintbrush") }
            controls.tabItem { Label("Controlos", systemImage: "playpause") }
        }
        .padding(.top, 8)
        .frame(width: 480, height: 470)
    }

    private var general: some View {
        Form {
            Section {
                Toggle("Abrir ao iniciar sessão", isOn: Binding(get: { login }, set: setLogin))
                if let loginError { Text(loginError).font(.caption).foregroundStyle(.red) }
                Toggle("Mostrar ícone na barra de menus", isOn: $settings.prefs.menuBarIcon)
            } footer: {
                Text("Sem o ícone, chegas aqui pela roda dentada no notch ou abrindo o Toca outra vez.")
            }
            Section {
                Picker("Mostrar em", selection: $settings.prefs.screens) {
                    Text("Todos os ecrãs").tag(Prefs.Screens.all)
                    Text("Só no ecrã do Mac").tag(Prefs.Screens.builtIn)
                    Text("Só nos ecrãs externos").tag(Prefs.Screens.external)
                }
                Toggle("Esconder a pílula em ecrã inteiro", isOn: $settings.prefs.hideInFullscreen)
                Toggle("Esconder quando está em pausa", isOn: $settings.prefs.hideWhenPaused)
            }
            Section {
                HStack {
                    Button("Repor predefinições") { settings.prefs = Prefs() }
                    Spacer()
                    Button("Sair do Toca") { NSApp.terminate(nil) }
                }
            }
        }
        .formStyle(.grouped)
    }

    private var motion: some View {
        Form {
            Section {
                Picker("Abrir", selection: $settings.prefs.trigger) {
                    Text("Ao passar o rato").tag(Prefs.Trigger.hover)
                    Text("Ao clicar").tag(Prefs.Trigger.click)
                }
                if settings.prefs.trigger == .hover {
                    slider("Espera para abrir", $settings.prefs.openDelay, 0...1, step: 0.05, seconds)
                }
                slider("Espera para fechar", $settings.prefs.closeDelay, 0...2, step: 0.05, seconds)
            }
            Section("Animação") {
                slider("Velocidade", $settings.prefs.speed, 0.5...2, step: 0.1) { String(format: "%.1f×", $0) }
                slider("Ressalto", $settings.prefs.bounce, 0...1, step: 0.05, percent)
                Toggle("Conteúdo entra em sequência", isOn: $settings.prefs.cascade)
                Button("Experimentar", action: preview)
            }
        }
        .formStyle(.grouped)
    }

    private var look: some View {
        Form {
            Section("Fechado") {
                Toggle("Capa", isOn: $settings.prefs.compactArtwork)
                Toggle("Barrinhas animadas", isOn: $settings.prefs.compactBars)
                Toggle("Título, nos ecrãs sem notch", isOn: $settings.prefs.compactTitle)
                if settings.prefs.compactTitle {
                    slider("Espaço para o título", $settings.prefs.pillTitleWidth, 80...260, step: 10, points)
                }
            }
            Section("Aberto") {
                slider("Largura do painel", $settings.prefs.panelWidth, 380...560, step: 10, points)
                slider("Cantos redondos", $settings.prefs.cornerRadius, 8...40, step: 2, points)
            }
            Section("Cor") {
                Toggle("Usar a cor da capa", isOn: $settings.prefs.artworkTint)
                if !settings.prefs.artworkTint {
                    ColorPicker("Cor de destaque", selection: Binding(
                        get: { Color(nsColor: settings.tint) },
                        set: { settings.tint = NSColor($0) }), supportsOpacity: false)
                }
            }
            Section { Button("Experimentar", action: preview) }
        }
        .formStyle(.grouped)
    }

    private var controls: some View {
        Form {
            Section("Mostrar no painel aberto") {
                Toggle("Artista", isOn: $settings.prefs.showArtist)
                Toggle("Barra de progresso", isOn: $settings.prefs.showProgress)
                Toggle("Anterior e seguinte", isOn: $settings.prefs.showTrackButtons)
                Toggle("Recuar e avançar", isOn: $settings.prefs.showSkipButtons)
                if settings.prefs.showSkipButtons {
                    Picker("Saltar", selection: $settings.prefs.skipSeconds) {
                        ForEach(Prefs.skipOptions, id: \.self) { Text("\($0) segundos").tag($0) }
                    }
                }
            }
            Section { Button("Experimentar", action: preview) }
        }
        .formStyle(.grouped)
    }

    private func slider(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, step: Double,
                        _ format: (Double) -> String) -> some View {
        LabeledContent(title) {
            HStack {
                // Arredonda aqui em vez de usar `step:`, que desenha um traço por cada passo.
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
