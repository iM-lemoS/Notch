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

/// Fala com o helper (ver Helper/TocaHelper.m) e publica o que está a tocar.
final class Media: ObservableObject {
    @Published private(set) var track: Track?
    @Published private(set) var artwork: NSImage?
    @Published private(set) var tint = Media.defaultTint

    static let defaultTint = NSColor(srgbRed: 0.45, green: 0.85, blue: 0.75, alpha: 1)

    private var process: Process?
    private var input: FileHandle?
    private var buffer = Data()
    private var failures = 0
    private var stopping = false

    func start() {
        guard let library = Bundle.main.path(forResource: "TocaHelper", ofType: "dylib") else {
            NSLog("Toca: helper em falta no bundle")
            return
        }
        let script = """
        use DynaLoader;
        my $l = DynaLoader::dl_load_file($ARGV[0], 0) or die DynaLoader::dl_error();
        my $s = DynaLoader::dl_find_symbol($l, "toca_run") or die "toca_run";
        DynaLoader::dl_install_xsub("main::toca_run", $s);
        &main::toca_run();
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
            NSLog("Toca: não consegui iniciar o helper: \(error)")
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
        track = nil
        guard !stopping else { return }
        failures += 1
        let delay = min(pow(2, Double(failures)), 60)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.start() }
    }

    // MARK: Comandos

    func toggle() { send("toggle") }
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

    /// O Spotify ignora o "seek" do sistema, mas aceita-o por AppleScript.
    /// Na primeira vez o macOS pede autorização para o Toca controlar o Spotify.
    private func seekSpotify(to seconds: Double) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", "tell application id \"com.spotify.client\" to set player position to \(seconds)"]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        p.terminationHandler = { [weak self] _ in DispatchQueue.main.async { self?.send("refresh") } }
        do { try p.run() } catch { send("refresh") }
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

    // MARK: Dados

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

        if let base64 = json["artwork"] as? String {
            artwork = Data(base64Encoded: base64).flatMap { $0.isEmpty ? nil : NSImage(data: $0) }
            tint = artwork.flatMap(Media.accent) ?? Media.defaultTint
        }
        let title = json["title"] as? String ?? ""
        guard !title.isEmpty else { track = nil; return }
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

    /// Cor média da capa, avivada para se ler bem sobre preto.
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
            let weight = (c.max()! - c.min()!) + 0.02 // cores vivas contam mais
            r += c[0] * weight; g += c[1] * weight; b += c[2] * weight; total += weight
        }
        let mean = NSColor(srgbRed: r / total, green: g / total, blue: b / total, alpha: 1)
        let s = mean.saturationComponent
        return NSColor(hue: mean.hueComponent, saturation: s < 0.12 ? s : min(max(s, 0.35), 0.7),
                       brightness: 0.95, alpha: 1)
    }
}
