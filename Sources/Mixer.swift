import AppKit
import AudioToolbox
import Combine
import CoreAudio
import SwiftUI

/// An app that is making sound, or that has something to play.
struct AudioSource: Identifiable, Equatable {
    var app: NSRunningApplication
    var objects: [AudioObjectID] = []   // its processes in Core Audio (browsers play from a helper)
    var audible = false
    var media: MediaClient?

    var id: pid_t { app.processIdentifier }
    var name: String { app.localizedName ?? app.bundleIdentifier ?? "?" }
    var active: Bool { audible || media?.playing == true }

    /// Brings the app forward. With two copies open, by name macOS could bring the wrong one.
    func show() {
        let copies = NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleIdentifier ?? "")
        if copies.count < 2, let url = app.bundleURL { NSWorkspace.shared.openApplication(at: url, configuration: .init()) } else { app.activate() }
    }
}

/// A place to play sound: speakers, headphones, a display.
struct SoundOutput: Equatable { var uid: String; var name: String }

/// The volume and output chosen for each app, so that they come back the next time the app plays.
/// Silence is never saved: an app that opens without sound would look broken.
final class AppMemory: ObservableObject {
    /// By bundle identifier. An app at 100% is not here.
    @Published private(set) var volumes: [String: Double]
    /// By bundle identifier. An app that plays on the Mac's output is not here.
    @Published private(set) var outputs: [String: SoundOutput]
    var forgotten: (String) -> Void = { _ in }
    var changed: (String, Double) -> Void = { _, _ in }
    private let defaults: UserDefaults
    private static let volumesKey = "volumes", outputsKey = "outputs"

    init(defaults: UserDefaults) {
        self.defaults = defaults
        volumes = (defaults.dictionary(forKey: AppMemory.volumesKey) as? [String: Double] ?? [:]).filter { $0.value > 0 && $0.value < 1 }
        outputs = (defaults.dictionary(forKey: AppMemory.outputsKey) as? [String: [String: String]] ?? [:]).compactMapValues { item in
            item["uid"].map { SoundOutput(uid: $0, name: item["name"] ?? $0) }
        }
    }

    func save(_ volume: Double, for bundle: String) {
        guard volume > 0 else { return }
        let new = volume < 1 ? volume : nil
        guard new != volumes[bundle] else { return }
        volumes[bundle] = new
        defaults.set(volumes, forKey: AppMemory.volumesKey)
    }

    func save(_ output: SoundOutput?, for bundle: String) {
        guard output != outputs[bundle] else { return }
        outputs[bundle] = output
        defaults.set(outputs.mapValues { ["uid": $0.uid, "name": $0.name] }, forKey: AppMemory.outputsKey)
    }

    /// Changed in the settings: if the app is open, it is heard right away.
    func set(_ volume: Double, for bundle: String) {
        save(volume, for: bundle)
        changed(bundle, volume)
    }

    /// Asked for in the settings: the app also goes back to normal now.
    func forget(_ bundle: String) {
        save(1, for: bundle)
        save(nil, for: bundle)
        forgotten(bundle)
    }
}

/// Lists the apps that are playing and gives each one its own volume.
/// macOS has no volume per app: when one is changed, its sound is silenced and played again by Notch, quieter.
/// At 100% nothing is touched, and quitting Notch gives every app its normal volume back.
final class Mixer: ObservableObject {
    @Published private(set) var sources: [AudioSource] = []
    @Published private(set) var volumes: [pid_t: Double] = [:]
    @Published private(set) var muted: Set<pid_t> = []
    /// Apps that play somewhere other than the Mac's output.
    @Published private(set) var outputs: [pid_t: SoundOutput] = [:]
    @Published private(set) var devices: [SoundOutput] = []
    /// The output chosen for an app was disconnected.
    /// Every app that is using a microphone.
    var microphones: ([MicrophoneUse]) -> Void = { _ in }
    var outputLost: (AudioSource, SoundOutput) -> Void = { _, _ in }
    private var waiting: Set<pid_t> = []                  // their output is disconnected: silent until it comes back
    private var placed: Set<pid_t> = []                   // output already decided: by the user, by memory, or because it failed
    private var heard: Set<String> = []                   // outputs where an app is playing now
    private var unmuted: Set<String> = []                 // of those, the ones that were muted before
    static let devicePrefix = "local.notch.route."

    /// Name of the browser where no video was found, for a few seconds.
    @Published private(set) var notFound: String?
    /// Something has to be allowed first; opens the guide.
    var needs: (Guide.Need, Browser.Outcome?) -> Void = { _, _ in }

    /// Playing for real: a sound without a title only counts after a few seconds, so alerts do not show up.
    @Published private(set) var steady: Set<pid_t> = []
    /// The same plus what was paused a moment ago, so that it can be resumed from the same place.
    @Published private(set) var recent: Set<pid_t> = []
    private var heardSince: [pid_t: Date] = [:]
    private var lastPlayed: [pid_t: Date] = [:]
    private static let alertTime = 3.0, resumeTime = 15.0

    /// How to play and pause an app. macOS only passes commands to the current app, so the others need AppleScript.
    enum Control { case media, script(String), browser, none }

    static var canSetVolume: Bool { if #available(macOS 14.2, *) { true } else { false } }

    private struct AudioProcess { var app: NSRunningApplication?; var listener: AudioObjectPropertyListenerBlock }
    private let media: Media
    private let settings: Settings
    private var clients: [MediaClient] = []
    /// Every app that can make sound, including the silent ones that are not in the list.
    private var known: [pid_t: AudioSource] = [:]
    private var restored: Set<pid_t> = []                 // already got its saved volume, if it had one
    private var touched: Set<pid_t> = []                  // changed by the user: stays in the list even when silent
    private var saves: [pid_t: DispatchWorkItem] = [:]
    private var memoryObserver: AnyCancellable?
    private var processes: [AudioObjectID: AudioProcess] = [:]
    private var routes: [pid_t: AnyObject] = [:]          // AppRoute, which needs macOS 14.2
    private var stops: [pid_t: DispatchWorkItem] = [:]
    private var closes: [pid_t: DispatchWorkItem] = [:]
    private var pendingRefresh = false
    private var asking = false

    init(media: Media, settings: Settings) {
        self.media = media
        self.settings = settings
        memoryObserver = settings.memory.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }
        settings.memory.forgotten = { [weak self] in self?.reset($0) }
        settings.memory.changed = { [weak self] in self?.apply($1, to: $0) }
    }

    func start() {
        media.clientsChanged = { [weak self] in self?.clients = $0; self?.refresh() }
        for selector in [kAudioHardwarePropertyProcessObjectList, kAudioHardwarePropertyDefaultOutputDevice, kAudioHardwarePropertyDevices] {
            var a = Mixer.address(selector)
            AudioObjectAddPropertyListenerBlock(Mixer.system, &a, .main) { [weak self] _, _ in self?.refresh() }
        }
        refresh()
    }

    var activeCount: Int { sources.filter(\.active).count }
    func volume(_ source: AudioSource) -> Double { muted.contains(source.id) ? 0 : volumes[source.id] ?? 1 }

    /// The volume this app will have the next time it opens, if it is not the normal one.
    func saved(_ source: AudioSource) -> Double? {
        guard settings.prefs.rememberVolumes, let id = source.app.bundleIdentifier else { return nil }
        return settings.memory.volumes[id]
    }

    /// When several apps play at once, the ones besides the current one, which the notch already shows.
    func others(open: Bool, bundle: String?) -> [AudioSource] {
        let ids = open ? recent : steady
        let group = sources.filter { ids.contains($0.id) }
        guard group.count > 1 else { return [] }
        let current = Mixer.main(group, bundle)
        return group.filter { $0.id != current?.id }.sorted { ($0.name.lowercased(), $0.id) < ($1.name.lowercased(), $1.id) }
    }

    /// The app that the notch shows.
    func current(bundle: String?) -> AudioSource? { Mixer.main(sources, bundle) }

    private static func main(_ group: [AudioSource], _ bundle: String?) -> AudioSource? {
        group.first { $0.media?.current == true } ?? group.first { $0.app.bundleIdentifier == bundle }
    }

    private func updatePlaying() {
        let now = Date()
        var steady: Set<pid_t> = [], recent: Set<pid_t> = [], next = Double.infinity
        for source in sources {
            if !source.active { heardSince[source.id] = nil } else {
                let since = heardSince[source.id] ?? now
                heardSince[source.id] = since
                let wait = source.media?.playing == true ? 0 : Mixer.alertTime - now.timeIntervalSince(since)
                if wait <= 0 { steady.insert(source.id) } else { next = min(next, wait) }
            }
            if self.steady.contains(source.id), !steady.contains(source.id) { lastPlayed[source.id] = now } // just stopped
            if let last = lastPlayed[source.id], !steady.contains(source.id), source.media != nil {
                let left = Mixer.resumeTime - now.timeIntervalSince(last)
                if left > 0 { recent.insert(source.id); next = min(next, left) }
            }
        }
        recent.formUnion(steady)
        let ids = Set(sources.map(\.id))
        heardSince = heardSince.filter { ids.contains($0.key) }
        lastPlayed = lastPlayed.filter { ids.contains($0.key) }
        if steady != self.steady { self.steady = steady }
        if recent != self.recent { self.recent = recent }
        guard next.isFinite else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + next + 0.05) { [weak self] in self?.updatePlaying() }
    }

    func control(_ source: AudioSource) -> Control {
        let id = source.app.bundleIdentifier ?? ""
        if ["com.spotify.client", "com.apple.Music"].contains(id) { return .script(id) }
        if source.media?.current == true { return .media }
        return Browser.supported.contains(id) ? .browser : .none
    }

    // MARK: Commands

    func set(_ volume: Double, for source: AudioSource) {
        authorized { [self] in
            muted.remove(source.id)
            volumes[source.id] = volume >= 0.995 ? nil : max(volume, 0)
            touched.insert(source.id)
            remember(source)
            route()
        }
    }

    func toggleMute(_ source: AudioSource) {
        authorized { [self] in
            if volume(source) > 0 { muted.insert(source.id) } else {
                muted.remove(source.id)
                if volumes[source.id] == 0 { volumes[source.id] = saved(source) }
            }
            touched.insert(source.id)
            route()
        }
    }

    /// nil: wherever the Mac plays.
    func choose(_ output: SoundOutput?, for source: AudioSource) {
        guard output != outputs[source.id] else { return }
        authorized { [self] in
            outputs[source.id] = output
            waiting.remove(source.id)
            touched.insert(source.id)
            placed.insert(source.id)
            if settings.prefs.rememberVolumes, let bundle = source.app.bundleIdentifier { settings.memory.save(output, for: bundle) }
            route()
        }
    }

    /// An output has its own mute, hard to find while the Mac plays elsewhere: it is lifted while an app plays there.
    /// Only when the app starts, so that muting it by hand meanwhile still works. The mute of the Mac's own output
    /// is the user's, and is left alone.
    private func liftMutes() {
        let now = Set(known.values.compactMap { $0.audible && !waiting.contains($0.id) ? outputs[$0.id]?.uid : nil })
        let mac = readOutput()
        for uid in now.subtracting(heard) where uid != mac && Audio.isMuted(uid) && Audio.setMuted(false, uid) { unmuted.insert(uid) }
        heard = now
        restoreMutes()
    }

    /// Puts back the mute that an output had, unless the Mac itself plays there now.
    func restoreMutes(all: Bool = false) {
        let mac = readOutput()
        for uid in unmuted where all || !heard.contains(uid) {
            unmuted.remove(uid)
            if uid != mac { Audio.setMuted(true, uid) }
        }
    }

    func isWaiting(_ source: AudioSource) -> Bool { waiting.contains(source.id) }

    /// Playing on through the Mac could let everyone hear what was in the headphones.
    private func lost(_ source: AudioSource, _ output: SoundOutput) {
        pause(source)
        outputLost(source, output)
    }

    /// Only where it needs nothing else from the user.
    private func pause(_ source: AudioSource) {
        guard source.media?.playing == true else { return }
        switch control(source) {
        case .none: break
        case .browser where !settings.prefs.browserControl: break
        default: togglePlay(source)
        }
    }

    func pauseAll(except app: NSRunningApplication) {
        sources.filter { $0.id != app.processIdentifier }.forEach(pause)
    }

    /// Waits for the slider to stop, so that what it goes through on the way to silence is not saved.
    private func remember(_ source: AudioSource) {
        guard settings.prefs.rememberVolumes, let bundle = source.app.bundleIdentifier else { return }
        saves[source.id]?.cancel()
        let volume = volumes[source.id] ?? 1
        let work = DispatchWorkItem { [weak self] in
            self?.saves[source.id] = nil
            self?.settings.memory.save(volume, for: bundle)
        }
        saves[source.id] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    /// Gives apps that just appeared the volume they had before. Never asks for permission:
    /// without it they stay at 100% until the user changes a volume.
    private func restore() {
        guard Mixer.canSetVolume, settings.prefs.rememberVolumes else { return }
        let new = known.values.filter { !restored.contains($0.id) }
        let changes = new.compactMap { source in saved(source).map { (source.id, $0) } }
        // While its output is not connected, an app plays on the Mac's; it moves there when it comes back.
        let moves = known.values.compactMap { source -> (pid_t, SoundOutput)? in
            guard !placed.contains(source.id), let saved = source.app.bundleIdentifier.flatMap({ settings.memory.outputs[$0] }) else { return nil }
            return devices.first { $0.uid == saved.uid }.map { (source.id, $0) }
        }
        if !changes.isEmpty || !moves.isEmpty, CapturePermission.status != .granted { return }
        for (id, volume) in changes where volumes[id] == nil { volumes[id] = volume }
        restored.formUnion(new.map(\.id))
        for (id, output) in moves {
            outputs[id] = output
            placed.insert(id)
        }
    }

    /// Never asks for permission: without it, the volume is only saved.
    private func apply(_ volume: Double, to bundle: String) {
        guard Mixer.canSetVolume, CapturePermission.status == .granted else { return }
        for source in known.values where source.app.bundleIdentifier == bundle {
            saves.removeValue(forKey: source.id)?.cancel()
            muted.remove(source.id)
            volumes[source.id] = volume >= 0.995 ? nil : volume
        }
        route()
    }

    private func reset(_ bundle: String) {
        for source in known.values where source.app.bundleIdentifier == bundle {
            saves.removeValue(forKey: source.id)?.cancel()
            volumes[source.id] = nil
            outputs[source.id] = nil
            waiting.remove(source.id)
        }
        route()
    }

    func togglePlay(_ source: AudioSource) {
        guard let client = source.media else { return }
        switch control(source) {
        case .none: source.show()
        case .media: media.toggle(client)
        case .script(let id):
            Media.tell(id, client.playing ? "pause" : "play") { [weak self] result in
                if result.notAllowed { self?.needs(.automation(source), nil) }
                self?.media.refreshClients()
            }
        case .browser:
            guard settings.prefs.browserControl else { return needs(.browser(source), nil) }
            Browser.set(playing: !client.playing, process: source.id, title: client.title) { [weak self] outcome in
                switch outcome {
                case .done: self?.notFound = nil
                case .notFound: self?.showNotFound(source.name)
                case .scriptingOff, .notAllowed: self?.needs(.browser(source), outcome)
                }
                // The page takes a moment to tell macOS that it changed.
                for delay in [0.1, 0.8] { DispatchQueue.main.asyncAfter(deadline: .now() + delay) { self?.media.refreshClients() } }
            }
        }
    }

    private func showNotFound(_ name: String) {
        notFound = name
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in self?.notFound = nil }
    }

    /// Without permission macOS would hand over silence, so no app is touched before the answer is yes.
    private func authorized(_ action: @escaping () -> Void) {
        guard Mixer.canSetVolume else { return }
        switch CapturePermission.status {
        case .granted:
            restore() // it may have been allowed just now, in System Settings
            action()
        case .denied: needs(.capture, nil)
        case .unknown:
            guard !asking else { return }
            asking = true
            CapturePermission.request { [weak self] granted in
                self?.asking = false
                guard granted else { return }
                self?.restore()
                action()
            }
        }
    }

    // MARK: Who is playing

    private static let system = AudioObjectID(kAudioObjectSystemObject)

    fileprivate static func address(_ selector: AudioObjectPropertySelector,
                                    _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static func number<T: BinaryInteger>(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector, _ zero: T) -> T {
        var a = address(selector), value = zero, size = UInt32(MemoryLayout<T>.size)
        return withUnsafeMutablePointer(to: &value) { AudioObjectGetPropertyData(id, &a, 0, nil, &size, $0) } == noErr ? value : zero
    }

    /// What tells that an app started or stopped playing. macOS 27 sends nothing for `IsRunningOutput`, and
    /// `IsRunning` does not change if the app was already using the microphone; its output devices do.
    private static let playEvents = [address(kAudioProcessPropertyIsRunning),
                                     address(kAudioProcessPropertyDevices, kAudioObjectPropertyScopeOutput),
                                     // The same, for microphones.
                                     address(kAudioProcessPropertyIsRunningInput), address(kAudioProcessPropertyDevices, kAudioObjectPropertyScopeInput)]

    /// Changes come in groups; one read is enough for all of them.
    private func refresh() {
        guard !pendingRefresh else { return }
        pendingRefresh = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
            self?.pendingRefresh = false
            self?.update()
        }
    }

    private func update() {
        var a = Mixer.address(kAudioHardwarePropertyProcessObjectList), size = UInt32(0), ids: [AudioObjectID] = []
        if AudioObjectGetPropertyDataSize(Mixer.system, &a, 0, nil, &size) == noErr {
            ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
            let ok = AudioObjectGetPropertyData(Mixer.system, &a, 0, nil, &size, &ids) == noErr
            ids = ok ? Array(ids.prefix(Int(size) / MemoryLayout<AudioObjectID>.size)) : []
        }
        for (id, process) in processes where !ids.contains(id) {
            for var event in Mixer.playEvents { AudioObjectRemovePropertyListenerBlock(id, &event, .main, process.listener) }
            processes[id] = nil
        }
        for id in ids where processes[id] == nil {
            let owner = Mixer.owner(of: Mixer.number(id, kAudioProcessPropertyPID, pid_t(0)))
            let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                if let owner { self?.wake(owner.processIdentifier, process: id) }
                self?.refresh()
                self?.media.refreshClients()
            }
            processes[id] = AudioProcess(app: owner, listener: listener)
            for var event in Mixer.playEvents { AudioObjectAddPropertyListenerBlock(id, &event, .main, listener) }
        }

        var found: [pid_t: AudioSource] = [:]
        for id in ids.sorted() {
            guard let app = processes[id]?.app else { continue }
            var source = found[app.processIdentifier] ?? AudioSource(app: app)
            source.objects.append(id)
            if Mixer.number(id, kAudioProcessPropertyIsRunningOutput, UInt32(0)) != 0 { source.audible = true }
            found[source.id] = source
        }
        var recording: [pid_t: (app: NSRunningApplication, devices: [AudioDeviceID])] = [:]
        for id in ids {
            guard let app = processes[id]?.app, Mixer.number(id, kAudioProcessPropertyIsRunningInput, UInt32(0)) != 0 else { continue }
            recording[app.processIdentifier, default: (app, [])].devices += MicrophoneDevice.list(id, kAudioProcessPropertyDevices, kAudioObjectPropertyScopeInput)
        }
        microphones(recording.values.map { item in
            let found = MicrophoneDevice.microphones(item.devices)
            return MicrophoneUse(app: item.app, inputs: found.uids, canMute: found.canMute)
        })
        for client in clients where !client.title.isEmpty || client.playing {
            guard let app = Mixer.owner(of: client.pid) else { continue }
            var source = found[app.processIdentifier] ?? AudioSource(app: app)
            if source.media?.playing != true { source.media = client }
            found[source.id] = source
        }
        known = found
        restored.formIntersection(found.keys)
        waiting.formIntersection(found.keys)
        placed.formIntersection(found.keys)
        outputs = outputs.filter { found[$0.key] != nil }
        let devices = readDevices()
        if devices != self.devices { self.devices = devices }
        touched.formIntersection(found.keys)
        volumes = volumes.filter { found[$0.key] != nil }
        muted = muted.filter { found[$0] != nil }
        restore()
        // Playing first; within each group the order stays the same, so rows do not jump around.
        let shown = found.values.filter { $0.active || $0.media != nil || touched.contains($0.id) && (volumes[$0.id] != nil || muted.contains($0.id) || outputs[$0.id] != nil) }
            .sorted { ($0.active ? 0 : 1, $0.name.lowercased(), $0.id) < ($1.active ? 0 : 1, $1.name.lowercased(), $1.id) }
        if shown != sources { sources = shown }
        updatePlaying()
        route()
    }

    /// The app behind a process: browsers, for instance, play sound from a helper process.
    private static func owner(of pid: pid_t) -> NSRunningApplication? {
        guard pid > 0 else { return nil }
        var candidates = [responsiblePID?(pid) ?? pid, pid], parent = parentPID(pid)
        while parent > 1, candidates.count < 8 {
            candidates.append(parent)
            parent = parentPID(parent)
        }
        let apps = candidates.compactMap(NSRunningApplication.init(processIdentifier:)).filter {
            $0.activationPolicy != .prohibited && $0.bundleIdentifier != nil
        }
        // An app inside another one is a helper; the user knows the outer one.
        let app = apps.first { $0.bundleURL?.deletingLastPathComponent().path.contains(".app/") == false } ?? apps.first
        return app == .current ? nil : app
    }

    private static func parentPID(_ pid: pid_t) -> pid_t {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        return proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size ? pid_t(info.pbi_ppid) : 0
    }

    private static let responsiblePID: (@convention(c) (pid_t) -> pid_t)? = {
        guard let f = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid") else { return nil }
        return unsafeBitCast(f, to: (@convention(c) (pid_t) -> pid_t).self)
    }()

    // MARK: Volume per app

    /// An app started to play: its sound is silenced until Notch plays it, so this does not wait for `refresh`.
    private func wake(_ id: pid_t, process: AudioObjectID) {
        guard #available(macOS 14.2, *), let route = routes[id] as? AppRoute,
              Mixer.number(process, kAudioProcessPropertyIsRunningOutput, UInt32(0)) != 0 else { return }
        stops.removeValue(forKey: id)?.cancel()
        route.run(true)
    }

    private func route() {
        guard #available(macOS 14.2, *) else { return }
        defer { liftMutes() }
        let mac = readOutput()
        for id in Set(routes.keys).union(volumes.keys).union(muted).union(outputs.keys) {
            let chosen = outputs[id], gone = chosen.map { output in !devices.contains { $0.uid == output.uid } } ?? false
            guard let source = known[id], mac != nil || chosen != nil, !source.objects.isEmpty else {
                routes[id] = nil
                stops.removeValue(forKey: id)?.cancel()
                closes.removeValue(forKey: id)?.cancel()
                continue
            }
            if let chosen, gone, waiting.insert(id).inserted { lost(source, chosen) } else if !gone { waiting.remove(id) }
            // nil: silent, without playing anywhere.
            let output = gone ? nil : chosen?.uid ?? mac
            if volumes[id] == nil, !muted.contains(id), !gone, output == mac {
                if let route = routes[id] as? AppRoute, route.output != mac { routes[id] = nil } // was somewhere else: no fade there
                // Back at 100%: waits a little before letting go, as the slider may still be moving.
                (routes[id] as? AppRoute)?.gain = 1
                guard closes[id] == nil else { continue }
                let work = DispatchWorkItem { [weak self] in
                    self?.closes[id] = nil
                    self?.routes[id] = nil
                    self?.stops.removeValue(forKey: id)?.cancel()
                }
                closes[id] = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
                continue
            }
            closes.removeValue(forKey: id)?.cancel()
            let v = Float(volume(source)), gain = v * v // closer to how loudness is heard
            var route = routes[id] as? AppRoute
            if route == nil || route?.objects != source.objects || route?.output != output {
                route = AppRoute(objects: source.objects, output: output, gain: gain) { [weak self] in
                    self?.volumes[id] = nil
                    self?.muted.remove(id)
                    self?.outputs[id] = nil
                    self?.placed.insert(id)
                    self?.route()
                }
                routes[id] = route
            }
            route?.gain = gain
            if source.audible {
                stops.removeValue(forKey: id)?.cancel()
                route?.run(true)
            } else if stops[id] == nil {
                // Paused: playing silence forever would keep the Mac awake.
                let work = DispatchWorkItem { [weak route] in route?.run(false) }
                stops[id] = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: work)
            }
        }
    }

    private func readDevices() -> [SoundOutput] {
        Audio.outputs().compactMap { id in
            guard let uid = Audio.text(id, kAudioDevicePropertyDeviceUID), let name = Audio.text(id, kAudioObjectPropertyName) else { return nil }
            return SoundOutput(uid: uid, name: name)
        }
    }
    private func readOutput() -> String? { Mixer.defaultOutput() }

    private static func defaultOutput() -> String? {
        let device = number(system, kAudioHardwarePropertyDefaultOutputDevice, AudioDeviceID(0))
        var a = address(kAudioDevicePropertyDeviceUID), size = UInt32(MemoryLayout<CFString?>.size)
        var uid: Unmanaged<CFString>?
        guard device != 0, AudioObjectGetPropertyData(device, &a, 0, nil, &size, &uid) == noErr else { return nil }
        return uid?.takeRetainedValue() as String?
    }
}

/// "System audio recording" permission. There is no public way to ask for it before starting to listen.
enum CapturePermission {
    enum Status { case granted, denied, unknown }
    private static let service = "kTCCServiceAudioCapture" as CFString
    private static let tcc = dlopen("/System/Library/PrivateFrameworks/TCC.framework/Versions/A/TCC", RTLD_NOW)

    static var status: Status {
        typealias Check = @convention(c) (CFString, CFDictionary?) -> Int
        guard let f = dlsym(tcc, "TCCAccessPreflight") else { return .denied }
        switch unsafeBitCast(f, to: Check.self)(service, nil) {
        case 0: return .granted
        case 1: return .denied
        default: return .unknown
        }
    }

    static func request(_ done: @escaping (Bool) -> Void) {
        typealias Ask = @convention(c) (CFString, CFDictionary?, @escaping @convention(block) (Bool) -> Void) -> Void
        guard let f = dlsym(tcc, "TCCAccessRequest") else { return done(false) }
        unsafeBitCast(f, to: Ask.self)(service, nil) { granted in DispatchQueue.main.async { done(granted) } }
    }
}

/// Silences the processes of an app and plays their sound on the output with another volume.
@available(macOS 14.2, *)
final class AppRoute {
    let objects: [AudioObjectID]
    let output: String? // nil: only silences the app
    var gain: Float { didSet { level[0] = gain } }

    /// [0]: chosen volume; [1]: current volume, which moves towards it without clicks.
    private let level = UnsafeMutablePointer<Float>.allocate(capacity: 2)
    private let io = IO()
    private var running = false

    /// Core Audio can take a moment to answer: everything here runs outside the main thread, in order.
    private static let queue = DispatchQueue(label: "notch.mixer", qos: .userInitiated)
    private final class IO {
        var tap = AudioObjectID(kAudioObjectUnknown), device = AudioObjectID(kAudioObjectUnknown)
        var proc: AudioDeviceIOProcID?

        func close() {
            if let proc {
                AudioDeviceStop(device, proc)
                AudioDeviceDestroyIOProcID(device, proc)
            }
            if device != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(device) }
            if tap != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tap) }
            proc = nil
            device = AudioObjectID(kAudioObjectUnknown)
            tap = AudioObjectID(kAudioObjectUnknown)
        }
    }

    init(objects: [AudioObjectID], output: String?, gain: Float, failed: @escaping () -> Void) {
        self.objects = objects
        self.output = output
        self.gain = gain
        level[0] = gain
        level[1] = gain
        AppRoute.queue.async { [io, level] in
            let error = AppRoute.open(io, objects, output, level)
            guard error != noErr else { return }
            NSLog("Notch: could not change the volume of the app (\(error))")
            io.close() // gives the app its sound back
            DispatchQueue.main.async(execute: failed)
        }
    }

    deinit {
        AppRoute.queue.async { [io, level] in
            io.close()
            level.deallocate()
        }
    }

    func run(_ on: Bool) {
        guard on != running else { return }
        running = on
        AppRoute.queue.async { [io] in
            guard let proc = io.proc else { return }
            let error = on ? AudioDeviceStart(io.device, proc) : AudioDeviceStop(io.device, proc)
            if error != noErr { NSLog("Notch: sound output did not \(on ? "start" : "stop") (\(error))") }
        }
    }

    private static func open(_ io: IO, _ objects: [AudioObjectID], _ output: String?, _ level: UnsafeMutablePointer<Float>) -> OSStatus {
        let description = CATapDescription(stereoMixdownOfProcesses: objects)
        description.name = "Notch"
        description.isPrivate = true
        description.muteBehavior = .muted // also while stopped, so that it never resumes at full volume
        var error = AudioHardwareCreateProcessTap(description, &io.tap)
        guard error == noErr else { return error }
        guard let output else { return noErr }
        let aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Notch", kAudioAggregateDeviceUIDKey: Mixer.devicePrefix + UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true, kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceMainSubDeviceKey: output,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: output]],
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: description.uuid.uuidString, kAudioSubTapDriftCompensationKey: true]],
        ]
        error = AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &io.device)
        guard error == noErr else { return error }
        error = AudioDeviceCreateIOProcIDWithBlock(&io.proc, io.device, nil) { _, input, _, output, _ in
            AppRoute.mix(input, output, level)
        }
        guard error == noErr, let proc = io.proc else { return error == noErr ? kAudioHardwareUnspecifiedError : error }
        onlyTap(io.device, proc)
        return noErr
    }

    /// Outputs with a microphone (USB headsets) would also turn it on: keeps only the last input, the app's sound.
    private static func onlyTap(_ device: AudioObjectID, _ proc: @escaping AudioDeviceIOProcID) {
        var a = Mixer.address(kAudioDevicePropertyIOProcStreamUsage, kAudioObjectPropertyScopeInput), size = UInt32(0)
        guard AudioObjectGetPropertyDataSize(device, &a, 0, nil, &size) == noErr,
              Int(size) >= MemoryLayout<AudioHardwareIOProcStreamUsage>.size else { return }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: 8)
        defer { raw.deallocate() }
        raw.storeBytes(of: unsafeBitCast(proc, to: UnsafeMutableRawPointer.self), as: UnsafeMutableRawPointer.self)
        guard AudioObjectGetPropertyData(device, &a, 0, nil, &size, raw) == noErr else { return }
        let count = Int(raw.load(fromByteOffset: MemoryLayout<AudioHardwareIOProcStreamUsage>.offset(of: \.mNumberStreams)!, as: UInt32.self))
        guard count > 1 else { return }
        let on = raw.advanced(by: MemoryLayout<AudioHardwareIOProcStreamUsage>.offset(of: \.mStreamIsOn)!).assumingMemoryBound(to: UInt32.self)
        for i in 0..<count { on[i] = i == count - 1 ? 1 : 0 }
        AudioObjectSetPropertyData(device, &a, 0, nil, size, raw)
    }

    /// Runs on the audio thread: no memory allocation, locks or objects.
    static func mix(_ input: UnsafePointer<AudioBufferList>, _ output: UnsafeMutablePointer<AudioBufferList>,
                    _ level: UnsafeMutablePointer<Float>) {
        let sources = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        let targets = UnsafeMutableAudioBufferListPointer(output)
        for target in targets { if let data = target.mData { memset(data, 0, Int(target.mDataByteSize)) } }
        guard let source = sources.last, let data = source.mData, source.mNumberChannels > 0 else { return }
        let from = data.assumingMemoryBound(to: Float.self), channels = Int(source.mNumberChannels)
        let frames = Int(source.mDataByteSize) / 4 / channels
        var total = 0
        for target in targets { total += Int(target.mNumberChannels) }
        let start = level[1], goal = level[0]
        var end = start, first = 0
        for target in targets {
            let width = Int(target.mNumberChannels)
            defer { first += width }
            guard let data = target.mData, width > 0 else { continue }
            let to = data.assumingMemoryBound(to: Float.self)
            var current = start
            for frame in 0..<min(frames, Int(target.mDataByteSize) / 4 / width) {
                current += (goal - current) * 0.002 // about 10 ms
                let left = from[frame * channels], right = channels > 1 ? from[frame * channels + 1] : left
                if total == 1 { to[frame] = (left + right) / 2 * current; continue }
                if first == 0 { to[frame * width] = left * current }
                if first <= 1, first + width > 1 { to[frame * width + 1 - first] = right * current }
            }
            end = current
        }
        level[1] = end
    }
}

// MARK: Interface

/// Opens the list of sources; shows how many are playing when there is more than one.
struct SourcesButton: View {
    @ObservedObject var mixer: Mixer
    var tint: Color
    var action: () -> Void

    var body: some View {
        if !mixer.sources.isEmpty {
            ControlButton(symbol: "slider.horizontal.below.square.and.square.filled", label: L("Fontes de som", "Sound sources"), size: 13, side: 30, dim: true, action: action)
                .overlay(alignment: .topTrailing) {
                    if mixer.activeCount > 1 {
                        Text("\(mixer.activeCount)").font(.system(size: 8, weight: .bold)).foregroundStyle(.black)
                            .frame(minWidth: 13, minHeight: 13).background(Capsule().fill(tint)).allowsHitTesting(false)
                    }
                }
                .transition(.opacity)
        }
    }
}

struct MixerPanel: View {
    @ObservedObject var mixer: Mixer
    var tint: Color
    var back: () -> Void

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 2) {
                ControlButton(symbol: "chevron.left", label: L("Voltar à música", "Back to music"), size: 11, side: 24, dim: true, action: back)
                Text(L("Fontes de som", "Sound sources")).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.85))
                Spacer(minLength: 0)
            }
            if let name = mixer.notFound {
                Text(L("Não encontrei nada para controlar no \(name). Clica no ícone para o abrir.", "Found nothing to control in \(name). Click its icon to open it."))
                    .font(.system(size: 10)).foregroundStyle(.white.opacity(0.7)).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 6)
            }
            if mixer.sources.isEmpty {
                Text(L("Nenhuma app está a tocar", "No app is playing")).font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.5)).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 4) {
                        ForEach(mixer.sources) { SourceRow(source: $0, mixer: mixer, tint: tint).transition(.opacity) }
                    }
                    .animation(.smooth(duration: 0.3), value: mixer.sources.map(\.id))
                }
            }
        }
    }
}

struct SourceRow: View {
    var source: AudioSource
    @ObservedObject var mixer: Mixer
    var tint: Color

    var body: some View {
        let volume = mixer.volume(source)
        HStack(spacing: 8) {
            Button { source.show() } label: {
                Image(nsImage: source.app.icon ?? NSImage()).resizable().frame(width: 24, height: 24).contentShape(Rectangle())
            }
            .buttonStyle(.plain).help(L("Abrir \(source.name)", "Open \(source.name)"))
            VStack(alignment: .leading, spacing: 1) {
                Text(source.name).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
                if mixer.outputs[source.id] != nil {
                    OutputStatus(source: source, mixer: mixer, tint: tint)
                } else if let title = source.media?.title, !title.isEmpty {
                    Text(title).font(.system(size: 10)).foregroundStyle(.white.opacity(0.55))
                }
            }
            .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            if source.media != nil, case .none = mixer.control(source) {
                ControlButton(symbol: "arrow.up.forward.app", label: L("Abrir \(source.name) para controlar", "Open \(source.name) to control it"),
                              size: 12, side: 26, dim: true) { source.show() }
            } else if let media = source.media {
                ControlButton(symbol: media.playing ? "pause.fill" : "play.fill",
                              label: media.playing ? L("Pausar \(source.name)", "Pause \(source.name)") : L("Reproduzir \(source.name)", "Play \(source.name)"),
                              size: 12, side: 26) { mixer.togglePlay(source) }
            }
            if Mixer.canSetVolume, !source.objects.isEmpty {
                OutputButton(source: source, mixer: mixer)
                MuteButton(source: source, mixer: mixer, tint: tint)
                TrackBar(fraction: volume, tint: tint, height: 5, live: true) { mixer.set($0, for: source) }
                    .frame(width: 84)
                    .modifier(VolumeAccess(source: source, mixer: mixer))
            }
        }
        .padding(.horizontal, 8).frame(height: 36)
        .background(Plain(RoundedRectangle(cornerRadius: 10, style: .continuous)))
        .opacity(source.active ? 1 : 0.6)
    }
}

struct MuteButton: View {
    var source: AudioSource
    @ObservedObject var mixer: Mixer
    var tint: Color

    var body: some View {
        let volume = mixer.volume(source), saved = mixer.saved(source).map { Int(($0 * 100).rounded()) }
        ControlButton(symbol: Audio.symbol(volume),
                      label: volume > 0 ? L("Silenciar \(source.name)", "Mute \(source.name)") : L("Repor o som de \(source.name)", "Unmute \(source.name)"),
                      size: 11, side: 26, dim: volume == 0) { mixer.toggleMute(source) }
            .overlay(alignment: .topTrailing) {
                if let saved {
                    Circle().fill(tint).frame(width: 5, height: 5).padding(3)
                        .help(L("Volume guardado: \(saved)%. A 100% deixa de estar guardado.", "Saved volume: \(saved)%. At 100% it is no longer saved."))
                        .transition(.opacity)
                }
            }
            .animation(.smooth(duration: 0.25), value: saved == nil)
    }
}

/// Opens the list of outputs, which takes the place of the panel's content.
private struct ChooseOutputKey: EnvironmentKey { static let defaultValue: (AudioSource) -> Void = { _ in } }
extension EnvironmentValues {
    var chooseOutput: (AudioSource) -> Void {
        get { self[ChooseOutputKey.self] }
        set { self[ChooseOutputKey.self] = newValue }
    }
}

/// Where one app plays. Only shown when there is a choice.
struct OutputButton: View {
    var source: AudioSource
    @ObservedObject var mixer: Mixer
    @Environment(\.chooseOutput) private var choose

    var body: some View {
        let output = mixer.outputs[source.id]
        if mixer.devices.count > 1 || output != nil {
            ControlButton(symbol: output == nil ? "hifispeaker" : "hifispeaker.fill",
                          label: L("Escolher onde toca \(source.name)", "Choose where \(source.name) plays"),
                          size: 11, side: 26, dim: output == nil) { choose(source) }
        }
    }
}

struct OutputPicker: View {
    var source: AudioSource
    @ObservedObject var mixer: Mixer
    var tint: Color
    var back: () -> Void

    var body: some View {
        let chosen = mixer.outputs[source.id]
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                ControlButton(symbol: "chevron.left", label: L("Voltar", "Back"), size: 11, side: 24, dim: true, action: back)
                Image(nsImage: source.app.icon ?? NSImage()).resizable().frame(width: 16, height: 16)
                Text(L("Onde toca \(source.name)", "Where \(source.name) plays")).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.85))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            ScrollView(showsIndicators: false) {
                VStack(spacing: 4) {
                    row("laptopcomputer", L("Igual ao Mac", "Same as the Mac"), on: chosen == nil) { mixer.choose(nil, for: source) }
                    ForEach(mixer.devices, id: \.uid) { device in
                        row("hifispeaker.fill", device.name, on: device.uid == chosen?.uid) { mixer.choose(device, for: source) }
                    }
                    if let chosen, !mixer.devices.contains(where: { $0.uid == chosen.uid }) {
                        row("hifispeaker", L("\(chosen.name) desligado", "\(chosen.name) disconnected"), on: true) {}.disabled(true).opacity(0.6)
                    }
                }
            }
        }
    }

    private func row(_ symbol: String, _ name: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        PickerRow(symbol: symbol, name: name, on: on, tint: tint) { action(); back() }
    }
}

private struct PickerRow: View {
    var symbol: String
    var name: String
    var on: Bool
    var tint: Color
    var action: () -> Void
    @LocalState private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol).frame(width: 18).foregroundStyle(on ? tint : .white.opacity(0.6))
                Text(name).lineLimit(1).foregroundStyle(.white)
                Spacer(minLength: 0)
                if on { Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(tint) }
            }
            .font(.system(size: 11, weight: .medium)).padding(.horizontal, 10).frame(height: 28)
            .background(Plain(RoundedRectangle(cornerRadius: 9, style: .continuous), amount: hover ? 1.6 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hover = $0 }
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Where the app is playing, when it is not the Mac's output, and what may keep it from being heard.
struct OutputStatus: View {
    var source: AudioSource
    @ObservedObject var mixer: Mixer
    var tint: Color

    var body: some View {
        if let output = mixer.outputs[source.id] {
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                Text(text(output)).font(.system(size: 10)).foregroundStyle(tint).lineLimit(1)
            }
        }
    }

    private func text(_ output: SoundOutput) -> String {
        if mixer.isWaiting(source) { return L("\(output.name) desligado", "\(output.name) disconnected") }
        if Audio.isSilent(output.uid) { return L("\(output.name) sem som", "\(output.name) is muted") }
        return output.name
    }
}

/// Volume of the app in the main panel: an upright bar, with mute and output below it.
struct SideVolume: View {
    static let width: CGFloat = 26
    var source: AudioSource?
    @ObservedObject var mixer: Mixer
    var tint: Color

    var body: some View {
        VStack(spacing: 2) {
            if let source {
                let ready = !source.objects.isEmpty
                UprightBar(fraction: mixer.volume(source), tint: tint) { mixer.set($0, for: source) }
                    .help(L("Volume de \(source.name)", "\(source.name) volume"))
                    .modifier(VolumeAccess(source: source, mixer: mixer))
                    .padding(.bottom, 2)
                    .allowsHitTesting(ready).opacity(ready ? 1 : 0.35)
                MuteButton(source: source, mixer: mixer, tint: tint).allowsHitTesting(ready).opacity(ready ? 1 : 0.35)
                if ready { OutputButton(source: source, mixer: mixer) }
            }
        }
        .frame(width: SideVolume.width)
    }
}

/// Like TrackBar, standing up.
private struct UprightBar: View {
    static let knob: CGFloat = 10
    var fraction: Double
    var tint: Color
    var set: (Double) -> Void
    @LocalState private var drag: Double?
    @LocalState private var hover = false

    var body: some View {
        GeometryReader { geo in
            let f = min(max(drag ?? fraction, 0), 1), held = hover || drag != nil
            let place = held ? UprightBar.knob / 2 + (geo.size.height - UprightBar.knob) * f : geo.size.height * f
            ZStack(alignment: .bottom) {
                Groove(shape: Capsule())
                Capsule().fill(LinearGradient(colors: [tint.opacity(0.75), tint], startPoint: .leading, endPoint: .trailing)).frame(height: max(0, place))
            }
            .frame(width: drag != nil ? 9 : hover ? 7.5 : 6)
            .frame(maxWidth: .infinity)
            .overlay(alignment: .bottom) {
                if held {
                    let size = drag != nil ? CGSize(width: 24, height: 20) : CGSize(width: 16, height: UprightBar.knob)
                    GlassKnob(pressed: drag != nil).frame(width: size.width, height: size.height).offset(y: size.height / 2 - place)
                        .animation(GlassKnob.spring, value: drag != nil).transition(.scale(scale: 0.4).combined(with: .opacity))
                }
            }
            .contentShape(Rectangle())
            .onHover { hover = $0 }
            .animation(.easeOut(duration: 0.15), value: hover)
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged {
                    let f = min(max((geo.size.height - $0.location.y - UprightBar.knob / 2) / max(geo.size.height - UprightBar.knob, 1), 0), 1)
                    drag = f
                    set(f)
                }
                .onEnded { _ in drag = nil })
        }
    }
}

private struct VolumeAccess: ViewModifier {
    var source: AudioSource
    @ObservedObject var mixer: Mixer

    func body(content: Content) -> some View {
        let volume = mixer.volume(source)
        content.accessibilityElement().accessibilityLabel(L("Volume de \(source.name)", "\(source.name) volume"))
            .accessibilityValue("\(Int((volume * 100).rounded()))%" + (mixer.saved(source) == nil ? "" : L(", guardado", ", saved")))
            .accessibilityAdjustableAction { mixer.set(min(max(volume + ($0 == .increment ? 0.1 : -0.1), 0), 1), for: source) }
    }
}
