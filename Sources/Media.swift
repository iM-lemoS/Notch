import AppKit
import SwiftUI

struct Track: Equatable {
    var title = ""
    var artist = ""
    var duration: Double = 0
    var elapsed: Double = 0
    var timestamp: Double = 0
    var rate: Double = 1
    var playing = false
    var bundle: String?

    func position(at date: Date) -> Double {
        var p = elapsed
        if playing, timestamp > 0 {
            p += max(0, date.timeIntervalSince1970 - timestamp) * (rate > 0 ? rate : 1)
        }
        return duration > 0 ? min(max(p, 0), duration) : max(p, 0)
    }
}

/// An app with something to play, current or not.
struct MediaClient: Equatable {
    var pid: pid_t
    var title: String
    var playing: Bool
    var current: Bool // the one macOS sends play and pause to
}

/// Talks to the helper (see Helper/NotchHelper.m) and publishes what is playing.
final class Media: ObservableObject {
    @Published private(set) var track: Track?
    @Published private(set) var artwork: NSImage?
    /// Changes with each new cover, for the crossfade.
    @Published private(set) var coverID = 0
    @Published private(set) var tint = Media.defaultTint
    /// Cover shrunk to a few pixels: scaled up, it is a blurred backdrop at no cost.
    @Published private(set) var backdrop: NSImage?

    var clientsChanged: ([MediaClient]) -> Void = { _ in }

    // Between two tracks or two apps, macOS reports nothing for a moment, and the cover arrives after the title.
    // What was there stays until the new one arrives or these seconds pass. The helper's last read is at 2 s.
    private static let coverGrace = 2.3, trackGrace = 1.0
    private var coverData: Data?
    private var pendingCover: DispatchWorkItem?
    private var pendingEnd: DispatchWorkItem?

    static let defaultTint = NSColor(srgbRed: 0.45, green: 0.85, blue: 0.75, alpha: 1)

    private var process: Process?
    private var input: FileHandle?
    private var buffer = Data()
    private var failures = 0
    private var stopping = false

    func start() {
        guard let library = Bundle.main.path(forResource: "NotchHelper", ofType: "dylib") else {
            NSLog("Notch: helper missing from the bundle")
            return
        }
        let script = """
        use DynaLoader;
        my $l = DynaLoader::dl_load_file($ARGV[0], 0) or die DynaLoader::dl_error();
        my $s = DynaLoader::dl_find_symbol($l, "notch_run") or die "notch_run";
        DynaLoader::dl_install_xsub("main::notch_run", $s);
        &main::notch_run();
        """
        let p = Process(), stdin = Pipe(), stdout = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        p.arguments = ["-e", script, library]
        p.environment = [:]
        p.standardInput = stdin
        p.standardOutput = stdout
        stdout.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil; return }
            DispatchQueue.main.async { self?.receive(data) }
        }
        p.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async { self?.helperDied() }
        }
        buffer.removeAll()
        do {
            try p.run()
            process = p
            input = stdin.fileHandleForWriting
        } catch {
            NSLog("Notch: could not start the helper: \(error)")
            helperDied()
        }
    }

    func stop() {
        stopping = true
        process?.terminate()
    }

    private func helperDied() {
        process = nil
        input = nil
        pendingEnd?.cancel()
        pendingEnd = nil
        track = nil
        clientsChanged([])
        guard !stopping else { return }
        failures += 1
        let delay = min(pow(2, Double(failures)), 60)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.start() }
    }

    // MARK: Commands

    func toggle() { send("toggle") }
    func toggle(_ client: MediaClient) { send("toggle \(client.pid)") }
    func refreshClients() { send("sources") }
    func next() { send("next") }
    func previous() { send("previous") }

    func seek(to seconds: Double) {
        guard var t = track else { return }
        let target = t.duration > 0 ? min(max(seconds, 0), t.duration) : max(seconds, 0)
        t.elapsed = target
        t.timestamp = Date().timeIntervalSince1970
        track = t
        if t.bundle == "com.spotify.client" { seekSpotify(to: target) } else { send("seek \(target)") }
    }

    /// Spotify ignores the system "seek" but accepts it through AppleScript.
    /// The first time, macOS asks for permission to let Notch control Spotify.
    private func seekSpotify(to seconds: Double) {
        Media.tell("com.spotify.client", "set player position to \(seconds)") { [weak self] _ in self?.send("refresh") }
    }

    /// Sends an AppleScript command to an app.
    static func tell(_ bundle: String, _ command: String, done: @escaping (Script.Result) -> Void) {
        Script.run("tell application id \"\(bundle)\" to \(command)") { done($0) }
    }

    func skip(_ seconds: Double) {
        guard let t = track else { return }
        seek(to: t.position(at: Date()) + seconds)
    }

    func openSource() {
        guard let id = track?.bundle,
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: .init())
    }

    private func send(_ command: String) {
        try? input?.write(contentsOf: Data((command + "\n").utf8))
    }

    // MARK: Data

    private func receive(_ data: Data) {
        buffer.append(data)
        while let newline = buffer.firstIndex(of: 0x0A) {
            let line = Data(buffer[buffer.startIndex..<newline])
            buffer.removeSubrange(buffer.startIndex...newline)
            if let json = try? JSONSerialization.jsonObject(with: line) as? [String: Any] { apply(json) }
        }
    }

    private func apply(_ json: [String: Any]) {
        failures = 0
        func number(_ key: String) -> Double? { (json[key] as? NSNumber)?.doubleValue }

        if let list = json["sources"] as? [[String: Any]] {
            clientsChanged(list.compactMap { item in
                guard let pid = (item["pid"] as? NSNumber)?.int32Value else { return nil }
                return MediaClient(pid: pid, title: item["title"] as? String ?? "", playing: item["playing"] as? Bool ?? false,
                                   current: item["current"] as? Bool ?? false)
            })
            return
        }

        let title = json["title"] as? String ?? ""
        if let base64 = json["artwork"] as? String {
            pendingCover?.cancel()
            pendingCover = nil
            if let data = Data(base64Encoded: base64), !data.isEmpty { setCover(data) } else { dropCoverLater() }
        } else if pendingCover != nil, title != track?.title {
            dropCoverLater() // skipped again before the cover arrived: wait for this one
        }
        guard !title.isEmpty else { endLater(); return }
        pendingEnd?.cancel()
        pendingEnd = nil
        let new = Track(title: title,
                        artist: json["artist"] as? String ?? "",
                        duration: number("duration") ?? 0,
                        elapsed: number("elapsed") ?? 0,
                        timestamp: number("timestamp") ?? 0,
                        rate: number("rate") ?? 1,
                        playing: json["playing"] as? Bool ?? false,
                        bundle: json["bundle"] as? String)
        if new != track { track = new }
    }

    private func setCover(_ data: Data?) {
        guard data != coverData else { return }
        coverData = data
        let image = data.flatMap(NSImage.init(data:))
        artwork = image
        tint = image.flatMap(Media.accent) ?? Media.defaultTint
        backdrop = image.flatMap(Media.shrink)
        coverID += 1
    }

    private func dropCoverLater() {
        pendingCover?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.pendingCover = nil
            self?.setCover(nil)
        }
        pendingCover = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Media.coverGrace, execute: work)
    }

    private func endLater() {
        guard track != nil, pendingEnd == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            self?.pendingEnd = nil
            self?.track = nil
        }
        pendingEnd = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Media.trackGrace, execute: work)
    }

    private static func shrink(_ image: NSImage) -> NSImage? {
        let side = 8
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))
        return ctx.makeImage().map { NSImage(cgImage: $0, size: NSSize(width: side, height: side)) }
    }

    /// Average cover color, brightened to read well on black.
    private static func accent(_ image: NSImage) -> NSColor? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let side = 16
        var px = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = px.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(data: raw.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                      bytesPerRow: side * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return nil }
        var r = 0.0, g = 0.0, b = 0.0, total = 0.0
        for i in stride(from: 0, to: px.count, by: 4) {
            let c = [Double(px[i]) / 255, Double(px[i + 1]) / 255, Double(px[i + 2]) / 255]
            let weight = (c.max()! - c.min()!) + 0.02 // vivid colors count more
            r += c[0] * weight; g += c[1] * weight; b += c[2] * weight; total += weight
        }
        let mean = NSColor(srgbRed: r / total, green: g / total, blue: b / total, alpha: 1)
        let s = mean.saturationComponent
        return NSColor(hue: mean.hueComponent, saturation: s < 0.12 ? s : min(max(s, 0.35), 0.7),
                       brightness: 0.95, alpha: 1)
    }
}
