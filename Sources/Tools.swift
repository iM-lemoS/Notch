import AppKit
import CoreAudio
import AudioToolbox
import IOKit.ps
import IOKit.pwr_mgt
import SwiftUI

/// Short notice shown in the closed notch.
struct Notice: Equatable {
    var symbol: String
    var title: String
    var value: String
    var warning = false
}

final class Notices: ObservableObject {
    @Published private(set) var current: Notice?
    private var clear: DispatchWorkItem?

    func show(_ notice: Notice, for seconds: Double) {
        current = notice
        clear?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.current = nil }
        clear = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }
}

final class Countdown: ObservableObject {
    @Published private(set) var total: Double = 0
    @Published private(set) var end: Date?
    @Published private(set) var pausedAt: Double?
    var finished: () -> Void = {}
    private var timer: Timer?

    var active: Bool { end != nil || pausedAt != nil }

    func remaining(at date: Date = Date()) -> Double { pausedAt ?? max(0, end?.timeIntervalSince(date) ?? 0) }

    func start(minutes: Double) {
        total = minutes * 60
        run(total)
    }

    func togglePause() {
        if let left = pausedAt { run(left) } else if end != nil {
            pausedAt = remaining()
            end = nil
            timer?.invalidate()
        }
    }

    func cancel() {
        timer?.invalidate()
        end = nil
        pausedAt = nil
    }

    private func run(_ seconds: Double) {
        timer?.invalidate()
        pausedAt = nil
        let date = Date().addingTimeInterval(seconds)
        end = date
        let t = Timer(fire: date, interval: 0, repeats: false) { [weak self] _ in
            self?.cancel()
            self?.finished()
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    static func text(_ seconds: Double) -> String {
        let s = Int(seconds.rounded(.up))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// Keeps the display awake. The system releases it on its own if the app quits.
final class Awake: ObservableObject {
    @Published private(set) var on = false
    private var assertion: IOPMAssertionID = 0

    func toggle() {
        if on {
            IOPMAssertionRelease(assertion)
            on = false
        } else {
            on = IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                                             IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                             "Notch: keep awake" as CFString, &assertion) == kIOReturnSuccess
        }
    }
}

final class Battery: ObservableObject {
    struct Status: Equatable { var percent: Int; var plugged: Bool }
    @Published private(set) var status: Status?
    var changed: (_ old: Status, _ new: Status) -> Void = { _, _ in }
    private var source: CFRunLoopSource?

    func start() {
        status = Battery.read()
        let me = Unmanaged.passUnretained(self).toOpaque()
        source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            Unmanaged<Battery>.fromOpaque(context).takeUnretainedValue().update(Battery.read())
        }, me)?.takeRetainedValue()
        if let source { CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes) }
    }

    func update(_ new: Status?) {
        guard new != status else { return }
        let old = status
        status = new
        if let old, let new { changed(old, new) }
    }

    static func read() -> Status? {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for item in list {
            guard let info = IOPSGetPowerSourceDescription(blob, item)?.takeUnretainedValue() as? [String: Any],
                  info[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let now = info[kIOPSCurrentCapacityKey] as? Int, let max = info[kIOPSMaxCapacityKey] as? Int, max > 0
            else { continue }
            return Status(percent: now * 100 / max, plugged: info[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue)
        }
        return nil
    }
}

/// System volume and sound output.
final class Audio: ObservableObject {
    @Published private(set) var volume: Double?   // nil: this output does not allow changing the volume
    @Published private(set) var output = ""
    var volumeChanged: (Double) -> Void = { _ in }
    private var device = AudioDeviceID(0)

    private static func address(_ selector: AudioObjectPropertySelector,
                                _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }
    private static let system = AudioObjectID(kAudioObjectSystemObject)
    private lazy var volumeListener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.readVolume(announce: true) }

    func start() {
        var a = Audio.address(kAudioHardwarePropertyDefaultOutputDevice)
        AudioObjectAddPropertyListenerBlock(Audio.system, &a, .main) { [weak self] _, _ in self?.attach() }
        attach()
    }

    private func attach() {
        var a = Audio.address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioObjectPropertyScopeOutput)
        if device != 0 { AudioObjectRemovePropertyListenerBlock(device, &a, .main, volumeListener) }
        var d = Audio.address(kAudioHardwarePropertyDefaultOutputDevice), size = UInt32(MemoryLayout<AudioDeviceID>.size)
        device = 0
        AudioObjectGetPropertyData(Audio.system, &d, 0, nil, &size, &device)
        output = Audio.name(device)
        if device != 0 { AudioObjectAddPropertyListenerBlock(device, &a, .main, volumeListener) }
        readVolume(announce: false)
    }

    private func readVolume(announce: Bool) {
        var a = Audio.address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioObjectPropertyScopeOutput)
        var value = Float32(0), size = UInt32(MemoryLayout<Float32>.size)
        let ok = AudioObjectGetPropertyData(device, &a, 0, nil, &size, &value) == noErr
        let new = ok ? Double(value) : nil
        guard new != volume else { return }
        volume = new
        if announce, let new { volumeChanged(new) }
    }

    func set(_ fraction: Double) {
        var a = Audio.address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioObjectPropertyScopeOutput)
        var value = Float32(min(max(fraction, 0), 1))
        if AudioObjectSetPropertyData(device, &a, 0, nil, UInt32(MemoryLayout<Float32>.size), &value) == noErr { volume = Double(value) }
    }

    func nextOutput() {
        let all = Audio.outputs()
        guard all.count > 1 else { return }
        var next = all[((all.firstIndex(of: device) ?? -1) + 1) % all.count]
        var a = Audio.address(kAudioHardwarePropertyDefaultOutputDevice)
        AudioObjectSetPropertyData(Audio.system, &a, 0, nil, UInt32(MemoryLayout<AudioDeviceID>.size), &next)
    }

    static func outputs() -> [AudioDeviceID] {
        var a = address(kAudioHardwarePropertyDevices), size = UInt32(0)
        guard AudioObjectGetPropertyDataSize(system, &a, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &a, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.filter { id in
            guard text(id, kAudioDevicePropertyDeviceUID)?.hasPrefix(Mixer.devicePrefix) != true else { return false }
            var streams = address(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeOutput), bytes = UInt32(0)
            guard AudioObjectGetPropertyDataSize(id, &streams, 0, nil, &bytes) == noErr, bytes > 0 else { return false }
            var can = address(kAudioDevicePropertyDeviceCanBeDefaultDevice, kAudioObjectPropertyScopeOutput)
            var yes = UInt32(0), s = UInt32(4)
            return AudioObjectGetPropertyData(id, &can, 0, nil, &s, &yes) == noErr && yes != 0
        }
    }

    private static func name(_ id: AudioDeviceID) -> String { text(id, kAudioObjectPropertyName) ?? L("Sem saída", "No output") }

    // Each output has its own mute and volume, which macOS only shows while it is the Mac's output.
    private static func device(_ uid: String) -> AudioDeviceID? { outputs().first { text($0, kAudioDevicePropertyDeviceUID) == uid } }

    static func isMuted(_ uid: String) -> Bool {
        var a = address(kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput), value = UInt32(0), size = UInt32(4)
        guard let id = device(uid) else { return false }
        return AudioObjectGetPropertyData(id, &a, 0, nil, &size, &value) == noErr && value != 0
    }

    @discardableResult static func setMuted(_ muted: Bool, _ uid: String) -> Bool {
        var a = address(kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput), value = UInt32(muted ? 1 : 0)
        guard let id = device(uid) else { return false }
        return AudioObjectSetPropertyData(id, &a, 0, nil, 4, &value) == noErr
    }

    /// Muted, or with the volume at zero.
    static func isSilent(_ uid: String) -> Bool {
        var a = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioObjectPropertyScopeOutput), value = Float32(1), size = UInt32(4)
        guard let id = device(uid) else { return false }
        return isMuted(uid) || AudioObjectGetPropertyData(id, &a, 0, nil, &size, &value) == noErr && value <= 0
    }

    static func text(_ id: AudioDeviceID, _ selector: AudioObjectPropertySelector) -> String? {
        var a = address(selector), size = UInt32(MemoryLayout<CFString?>.size)
        var value: Unmanaged<CFString>?
        guard AudioObjectGetPropertyData(id, &a, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }
}

struct ToolsPanel: View {
    @ObservedObject var countdown: Countdown
    @ObservedObject var audio: Audio
    @ObservedObject var awake: Awake
    var tint: Color
    var openPrompter: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            card { timer }
            HStack(spacing: 10) {
                card { volume }
                tile("text.alignleft", L("Teleponto", "Prompter"), help: L("Ler um texto por baixo da câmara", "Read a text right under the camera"), openPrompter)
                tile(awake.on ? "cup.and.saucer.fill" : "cup.and.saucer", L("Acordado", "Awake"), on: awake.on,
                     help: L("Não deixar o ecrã adormecer", "Keep the display awake"), awake.toggle)
            }
        }
    }

    private func tile(_ symbol: String, _ name: String, on: Bool = false, help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 15, weight: .medium)).frame(height: 18)
                Text(name).font(.system(size: 9, weight: .medium))
            }
            .foregroundStyle(on ? .black : .white.opacity(0.85))
            .frame(width: 62).frame(maxHeight: .infinity)
            .background { let shape = RoundedRectangle(cornerRadius: 14, style: .continuous); if on { Glass(shape, tint: tint) } else { Plain(shape) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(help)
    }

    private func card<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        content().padding(.horizontal, 12).frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Plain(RoundedRectangle(cornerRadius: 14, style: .continuous)))
    }

    @ViewBuilder private var timer: some View {
        HStack(spacing: 8) {
            if countdown.active {
                TimelineView(.periodic(from: .now, by: 0.5)) { context in
                    let left = countdown.remaining(at: context.date)
                    HStack(spacing: 12) {
                        ZStack {
                            Circle().stroke(.white.opacity(0.15), lineWidth: 4)
                            Circle().trim(from: 0, to: countdown.total > 0 ? left / countdown.total : 0)
                                .stroke(tint, style: StrokeStyle(lineWidth: 4, lineCap: .round)).rotationEffect(.degrees(-90))
                        }
                        .frame(width: 28, height: 28)
                        Text(Countdown.text(left)).font(.system(size: 22, weight: .semibold, design: .rounded).monospacedDigit())
                            .foregroundStyle(.white)
                    }
                }
                Spacer(minLength: 0)
                ControlButton(symbol: countdown.pausedAt == nil ? "pause.fill" : "play.fill",
                              label: countdown.pausedAt == nil ? L("Pausar temporizador", "Pause timer") : L("Continuar temporizador", "Resume timer"),
                              side: 32, action: countdown.togglePause)
                ControlButton(symbol: "xmark", label: L("Cancelar temporizador", "Cancel timer"), size: 13, side: 32, action: countdown.cancel)
            } else {
                Image(systemName: "timer").font(.system(size: 15, weight: .medium)).foregroundStyle(.white.opacity(0.6))
                ForEach([5, 15, 25, 50], id: \.self) { m in
                    Button { countdown.start(minutes: Double(m)) } label: {
                        Text("\(m) min").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
                            .frame(maxWidth: .infinity).frame(height: 28)
                            .background(Plain(Capsule(), amount: 1.5)).contentShape(Capsule())
                    }
                    .buttonStyle(.plain).accessibilityLabel(L("Temporizador de \(m) minutos", "\(m) minute timer"))
                }
            }
        }
    }

    private var volume: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Image(systemName: Audio.symbol(audio.volume ?? 0)).font(.system(size: 12)).frame(width: 18)
                    .foregroundStyle(.white.opacity(0.8))
                TrackBar(fraction: audio.volume ?? 0, tint: tint, height: 5, live: true, set: audio.set)
                    .allowsHitTesting(audio.volume != nil).opacity(audio.volume == nil ? 0.4 : 1)
            }
            Button(action: audio.nextOutput) {
                HStack(spacing: 4) {
                    Image(systemName: "hifispeaker.fill")
                    Text(audio.output).lineLimit(1)
                    Image(systemName: "chevron.right").opacity(0.6)
                }
                .font(.system(size: 10, weight: .medium)).foregroundStyle(.white.opacity(0.6)).contentShape(Rectangle())
            }
            .buttonStyle(.plain).help(L("Mudar para a saída de som seguinte", "Switch to the next sound output"))
        }
    }
}

extension Audio {
    static func symbol(_ v: Double) -> String {
        v <= 0 ? "speaker.slash.fill" : v < 0.34 ? "speaker.wave.1.fill" : v < 0.67 ? "speaker.wave.2.fill" : "speaker.wave.3.fill"
    }
}
