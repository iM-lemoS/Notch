import AppKit
import Combine
import CoreAudio
import SwiftUI

/// An app that is using a microphone.
struct MicrophoneUse: Equatable {
    var app: NSRunningApplication
    var inputs: [String]   // the microphones, by uid
    var canMute = true     // false: at least one of them cannot be muted
}

/// Shows that a microphone is on, and mutes it. It only knows that it is in use: it never listens.
/// The mute is the Mac's own, so it works in every app, but the app does not know about it.
final class Microphone: ObservableObject {
    struct Call: Equatable {
        var app: NSRunningApplication
        var since: Date
        var muted: Bool
        var canMute: Bool
        var name: String { app.localizedName ?? app.bundleIdentifier ?? "?" }
    }

    /// The Mac's microphones. Replaced in tests.
    struct Devices {
        /// nil: not connected, or cannot be muted.
        var isMuted: (String) -> Bool?
        var setMuted: (Bool, String) -> Void
        /// Tells when any of these is muted or unmuted somewhere else.
        var watch: (Set<String>, @escaping () -> Void) -> Void
    }

    @Published private(set) var call: Call?
    var began: (NSRunningApplication) -> Void = { _ in }

    private struct Entry { var use: MicrophoneUse; var since: Date; var gone: Date?; var shown = false }
    private let settings: Settings
    private let defaults: UserDefaults
    private let devices: Devices
    private let now: () -> Date
    private var uses: [MicrophoneUse] = []
    private var entries: [pid_t: Entry] = [:]
    private var wanted = false      // the user asked for silence here: it follows the call to another microphone
    /// Muted by Notch, to be put back. Saved, in case Notch closes without warning.
    private var ours: Set<String> { didSet { if ours != oldValue { defaults.set(Array(ours).sorted(), forKey: Microphone.key) } } }
    private var changedAt = Date.distantPast
    private var timer: Timer?
    private var observer: AnyCancellable?
    private static let key = "mutedMicrophones"
    /// Very short uses are not shown; and changing microphone looks like stopping for a moment.
    static let wait = 3.0, grace = 2.0, settle = 0.4

    init(settings: Settings, defaults: UserDefaults, devices: Devices = .system, now: @escaping () -> Date = Date.init) {
        self.settings = settings
        self.defaults = defaults
        self.devices = devices
        self.now = now
        ours = Set(defaults.stringArray(forKey: Microphone.key) ?? [])
        wanted = !ours.isEmpty
        observer = settings.$prefs.map { [AnyHashable($0.callMode), $0.ignoredMicrophoneApps] }.removeDuplicates().dropFirst()
            .receive(on: DispatchQueue.main).sink { [weak self] _ in self.map { $0.received($0.uses) } }
    }

    /// macOS takes a moment to apply it; until then the answer may be the old one.
    private func set(_ muted: Bool, _ id: String) {
        changedAt = now()
        devices.setMuted(muted, id)
        DispatchQueue.main.asyncAfter(deadline: .now() + Microphone.settle + 0.05) { [weak self] in self?.changedOutside() }
    }

    /// Everything that is using a microphone now.
    func received(_ uses: [MicrophoneUse]) {
        self.uses = uses
        let prefs = settings.prefs, date = now()
        let list = prefs.callMode ? uses.filter { !prefs.ignoredMicrophoneApps.contains($0.app.bundleIdentifier ?? "") } : []
        for use in list {
            let id = use.app.processIdentifier
            if entries[id] == nil { entries[id] = Entry(use: use, since: date) }
            entries[id]?.use = use
            entries[id]?.gone = nil
        }
        for id in entries.keys where !list.contains(where: { $0.app.processIdentifier == id }) {
            // Turned off or ignored on purpose: no need to wait.
            if uses.contains(where: { $0.app.processIdentifier == id }) { entries[id] = nil } else if entries[id]?.gone == nil { entries[id]?.gone = date }
        }
        refresh()
    }

    private func refresh() {
        timer?.invalidate()
        timer = nil
        let date = now()
        var next = Double.infinity, new: [NSRunningApplication] = []
        for (id, entry) in entries {
            if let gone = entry.gone {
                let left = Microphone.grace - date.timeIntervalSince(gone)
                if left <= 0 || !entry.shown { entries[id] = nil } else { next = min(next, left) }
            } else if !entry.shown {
                let left = Microphone.wait - date.timeIntervalSince(entry.since)
                if left > 0 { next = min(next, left) } else {
                    entries[id]?.shown = true
                    new.append(entry.use.app)
                }
            }
        }
        followMute()
        update()
        new.forEach(began)
        guard next.isFinite else { return }
        let timer = Timer(timeInterval: next + 0.02, repeats: false) { [weak self] _ in self?.refresh() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private var inputs: Set<String> { Set(entries.values.flatMap(\.use.inputs)) }

    /// Keeps the silence on whatever microphones are in use, and gives it back on the others.
    private func followMute() {
        let current = inputs
        devices.watch(current.union(ours)) { [weak self] in self?.changedOutside() }
        if entries.isEmpty { wanted = false }
        if wanted {
            for id in current.subtracting(ours) where devices.isMuted(id) == false {
                ours.insert(id)
                set(true, id)
            }
        }
        release(wanted ? ours.subtracting(current) : ours)
    }

    /// One that is not connected stays on the list, for when it comes back.
    private func release(_ ids: Set<String>) {
        for id in ids {
            if devices.isMuted(id) == true { set(false, id) }
            if devices.isMuted(id) == false { ours.remove(id) }
        }
    }

    /// The user, or an app, turned a microphone back on: Notch does not insist.
    private func changedOutside() {
        // `set` looks again when it is over.
        guard now().timeIntervalSince(changedAt) >= Microphone.settle else { return update() }
        release(wanted ? ours.subtracting(inputs) : ours)
        if wanted, ours.contains(where: { devices.isMuted($0) == false && inputs.contains($0) }) {
            wanted = false
            release(ours)
        }
        update()
    }

    private func update() {
        // The one that has been on the longest.
        guard let entry = entries.values.filter(\.shown).min(by: { ($0.since, $0.use.app.processIdentifier) < ($1.since, $1.use.app.processIdentifier) }) else {
            if call != nil { call = nil }
            return
        }
        let ids = inputs
        let states = ids.map(devices.isMuted)
        // Never says "muted" unless every microphone in use really is.
        let new = Call(app: entry.use.app, since: entry.since, muted: !ids.isEmpty && states.allSatisfy { $0 == true } && entries.values.allSatisfy(\.use.canMute),
                       canMute: !ids.isEmpty && !states.contains(nil) && entries.values.allSatisfy(\.use.canMute))
        if new != call { call = new }
    }

    func toggle() {
        guard let call, call.canMute else { return }
        if call.muted {
            wanted = false
            for id in inputs { set(false, id) }
            release(ours)
        } else {
            wanted = true
            followMute()
        }
        update()
    }

    /// Notch is quitting: leaves the microphones as they were.
    func stop() {
        wanted = false
        release(ours)
    }
}

extension Microphone.Devices {
    static var system: Microphone.Devices {
        let watcher = Watcher()
        return Microphone.Devices(isMuted: { MicrophoneDevice.find($0).flatMap(MicrophoneDevice.isMuted) },
                                  setMuted: { muted, uid in MicrophoneDevice.find(uid).map { MicrophoneDevice.setMuted(muted, $0) } },
                                  watch: watcher.watch)
    }

    private final class Watcher {
        private var listeners: [String: (id: AudioDeviceID, block: AudioObjectPropertyListenerBlock)] = [:]

        func watch(_ uids: Set<String>, _ changed: @escaping () -> Void) {
            var a = MicrophoneDevice.mute
            for (uid, listener) in listeners where !uids.contains(uid) || MicrophoneDevice.find(uid) != listener.id {
                AudioObjectRemovePropertyListenerBlock(listener.id, &a, .main, listener.block)
                listeners[uid] = nil
            }
            for uid in uids where listeners[uid] == nil {
                guard let id = MicrophoneDevice.find(uid) else { continue }
                let block: AudioObjectPropertyListenerBlock = { _, _ in changed() }
                if AudioObjectAddPropertyListenerBlock(id, &a, .main, block) == noErr { listeners[uid] = (id, block) }
            }
        }
    }
}

/// Core Audio, for microphones.
enum MicrophoneDevice {
    static let mute = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute, mScope: kAudioObjectPropertyScopeInput, mElement: kAudioObjectPropertyElementMain)

    static func list(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> [AudioObjectID] {
        var a = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain), size = UInt32(0)
        guard AudioObjectGetPropertyDataSize(object, &a, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(object, &a, 0, nil, &size, &ids) == noErr else { return [] }
        return Array(ids.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }

    private static func number(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32 {
        var a = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var value = UInt32(0), size = UInt32(4)
        return AudioObjectGetPropertyData(id, &a, 0, nil, &size, &value) == noErr ? value : 0
    }

    private static func isAggregate(_ id: AudioDeviceID) -> Bool { number(id, kAudioDevicePropertyTransportType) == kAudioDeviceTransportTypeAggregate }
    private static func hears(_ id: AudioDeviceID) -> Bool { !list(id, kAudioDevicePropertyStreams, kAudioObjectPropertyScopeInput).isEmpty }
    private static func all() -> [AudioDeviceID] { list(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDevices).filter { hears($0) && !isAggregate($0) } }

    static func find(_ uid: String) -> AudioDeviceID? { all().first { Audio.text($0, kAudioDevicePropertyDeviceUID) == uid } }

    static func isMuted(_ id: AudioDeviceID) -> Bool? {
        var a = mute, settable = DarwinBoolean(false), value = UInt32(0), size = UInt32(4)
        guard AudioObjectHasProperty(id, &a), AudioObjectIsPropertySettable(id, &a, &settable) == noErr, settable.boolValue,
              AudioObjectGetPropertyData(id, &a, 0, nil, &size, &value) == noErr else { return nil }
        return value != 0
    }

    static func setMuted(_ muted: Bool, _ id: AudioDeviceID) {
        var a = mute, value = UInt32(muted ? 1 : 0)
        AudioObjectSetPropertyData(id, &a, 0, nil, 4, &value)
    }

    /// The real microphones behind the ones an app is using. Call apps often combine a microphone and
    /// the speakers into a device of their own; if that hides which one it is, counts all that are on.
    static func microphones(_ ids: [AudioDeviceID]) -> (uids: [String], canMute: Bool) {
        var real: Set<AudioDeviceID> = [], hidden = ids.isEmpty
        for id in ids {
            guard isAggregate(id) || !hears(id) else { real.insert(id); continue }
            let parts = list(id, kAudioAggregateDevicePropertyActiveSubDeviceList).filter { hears($0) && !isAggregate($0) }
            if parts.isEmpty { hidden = true } else { real.formUnion(parts) }
        }
        if hidden { real.formUnion(all().filter { number($0, kAudioDevicePropertyDeviceIsRunningSomewhere) != 0 }) }
        let uids = real.compactMap { Audio.text($0, kAudioDevicePropertyDeviceUID) }.sorted()
        return (uids, !real.isEmpty && uids.count == real.count && real.allSatisfy { isMuted($0) != nil })
    }
}

/// Strip under the tabs while a microphone is on, in every tab.
struct CallBar: View {
    static let height: CGFloat = 38
    @ObservedObject var microphone: Microphone
    @ObservedObject var agenda: Agenda
    var tint: Color

    var body: some View {
        if let call = microphone.call {
            HStack(spacing: 10) {
                if call.canMute { button(call) } else {
                    Image(systemName: "mic.fill").font(.system(size: 13, weight: .semibold)).foregroundStyle(tint).frame(width: 30, height: 28)
                        .help(L("Este microfone não deixa silenciar a partir do Mac", "This microphone cannot be muted from the Mac"))
                }
                TimelineView(.periodic(from: call.since, by: 1)) { _ in
                    let now = Date(), event = agenda.ongoing(at: now)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(call.muted ? L("Silenciado no Mac", "Muted on the Mac") : event.map(agenda.title) ?? L("Microfone em uso", "Microphone in use"))
                            .font(.system(size: 12, weight: .semibold)).foregroundStyle(call.muted ? Microphone.red : .white)
                        Text([call.muted ? event.map(agenda.title) : nil, call.name, Microphone.duration(call.since, now), event.flatMap { Microphone.ending($0, now) }]
                            .compactMap { $0 }.joined(separator: " · "))
                            .font(.system(size: 10).monospacedDigit()).foregroundStyle(.white.opacity(0.55))
                    }
                    .lineLimit(1)
                }
                Spacer(minLength: 0)
                ControlButton(symbol: "arrow.up.forward.app", label: L("Ir para \(call.name)", "Go to \(call.name)"), size: 12, side: 26, dim: true) {
                    AudioSource(app: call.app).show()
                }
            }
            .padding(.leading, 5).padding(.trailing, 8).frame(height: CallBar.height)
            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(call.muted ? Microphone.red.opacity(0.2) : .white.opacity(0.08)))
        }
    }

    private func button(_ call: Microphone.Call) -> some View {
        Button(action: microphone.toggle) {
            Image(systemName: call.muted ? "mic.slash.fill" : "mic.fill").font(.system(size: 13, weight: .semibold))
                .foregroundStyle(call.muted ? .white : .black).contentTransition(.symbolEffect(.replace))
                .frame(width: 46, height: 28).background(Capsule().fill(call.muted ? Microphone.red : tint)).contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(call.muted ? L("Voltar a ligar o microfone", "Turn the microphone back on") : L("Silenciar o microfone", "Mute the microphone"))
        .accessibilityLabel(call.muted ? L("Voltar a ligar o microfone", "Turn the microphone back on") : L("Silenciar o microfone", "Mute the microphone"))
    }
}

extension Microphone {
    static let red = Color(red: 1, green: 0.32, blue: 0.3)

    static func duration(_ since: Date, _ now: Date) -> String { Countdown.text(max(0, now.timeIntervalSince(since)).rounded(.down)) }

    static func ending(_ event: AgendaEvent, _ now: Date) -> String? {
        let left = event.end.timeIntervalSince(now)
        return left > 0 && left <= 3600 ? L("acaba em \(Int((left / 60).rounded(.up))) min", "ends in \(Int((left / 60).rounded(.up))) min") : nil
    }
}

/// Settings page.
struct CallSettings: View {
    @ObservedObject var settings: Settings

    var body: some View {
        Form {
            Section {
                Toggle(L("Mostrar quando o microfone está ligado", "Show when the microphone is on"), isOn: $settings.prefs.callMode)
                if settings.prefs.callMode {
                    Toggle(L("Pausar a música quando começa", "Pause the music when it starts"), isOn: $settings.prefs.pauseOnCall)
                }
            } footer: {
                Text(L("O Notch só vê se o microfone está ligado: nunca o ouve. Ao silenciar, é o microfone do Mac que fica sem som, e a app da chamada não sabe disso.",
                       "Notch only sees whether the microphone is on: it never listens. Muting silences the Mac's microphone, and the call app does not know about it."))
            }
            if settings.prefs.callMode {
                Section {
                    ForEach(settings.prefs.ignoredMicrophoneApps, id: \.self) { id in
                        let app = SavedApps.find(id)
                        HStack(spacing: 8) {
                            Image(nsImage: app.icon).resizable().frame(width: 18, height: 18)
                            Text(app.name).lineLimit(1)
                            Spacer()
                            Button { settings.prefs.ignoredMicrophoneApps.removeAll { $0 == id } } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                                .buttonStyle(.plain).help(L("Deixar de ignorar", "Stop ignoring")).accessibilityLabel(L("Deixar de ignorar \(app.name)", "Stop ignoring \(app.name)"))
                        }
                    }
                    Menu(L("Ignorar uma app aberta…", "Ignore an open app…")) {
                        ForEach(open, id: \.id) { app in Button(app.name) { settings.prefs.ignoredMicrophoneApps.append(app.id) } }
                    }
                } header: { Text(L("Apps a ignorar", "Apps to ignore")) } footer: {
                    Text(L("Útil para apps de ditado ou de gravação, que também usam o microfone.", "Useful for dictation or recording apps, which also use the microphone."))
                }
            }
        }
        .formStyle(.grouped)
    }

    private var open: [(id: String, name: String)] {
        let ignored = settings.prefs.ignoredMicrophoneApps
        var seen: Set<String> = []
        return NSWorkspace.shared.runningApplications.filter { $0.activationPolicy != .prohibited && $0 != .current }
            .compactMap { app in app.bundleIdentifier.flatMap { id in app.localizedName.map { (id: id, name: $0) } } }
            .filter { !ignored.contains($0.id) && seen.insert($0.id).inserted }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}
