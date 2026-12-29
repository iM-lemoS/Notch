import AppKit
import CoreImage
import ImageIO
import PDFKit
import UniformTypeIdentifiers
import Vision
import VisionKit

/// Small jobs on files. The original is never touched: the result is always a new file.
enum FileTools {
    enum Kind { case image, pdf, other }
    enum Format: String, CaseIterable {
        case jpg = "JPG", png = "PNG", heic = "HEIC"
        var type: UTType { switch self { case .jpg: .jpeg; case .png: .png; case .heic: .heic } }
        var ext: String { rawValue.lowercased() }
    }
    enum Quality: String, Codable, CaseIterable {
        case low, medium, high
        var side: Int { switch self { case .low: 1280; case .medium: 2048; case .high: 3000 } }
        var amount: Double { switch self { case .low: 0.5; case .medium: 0.7; case .high: 0.85 } }
    }

    /// Something to tell the user, in their words.
    struct Trouble: Error, Equatable {
        var text: String
        init(_ text: String) { self.text = text }
        static func unreadable(_ url: URL) -> Trouble { Trouble(L("Não consegui abrir \(url.lastPathComponent)", "Could not open \(url.lastPathComponent)")) }
    }
    struct Cancelled: Error {}

    /// Lets the user give up halfway.
    final class Job {
        private let lock = NSLock()
        private var stopped = false
        private var process: Process?
        var progress: (Int, Int) -> Void = { _, _ in }

        func cancel() {
            lock.lock(); defer { lock.unlock() }
            stopped = true
            if process?.isRunning == true { process?.terminate() }
        }
        func check() throws {
            lock.lock(); defer { lock.unlock() }
            if stopped { throw Cancelled() }
        }
        func run(_ tool: String, _ arguments: [String]) throws -> Bool {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: tool)
            p.arguments = arguments
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            lock.lock()
            if stopped { lock.unlock(); throw Cancelled() }
            do { try p.run() } catch { lock.unlock(); throw error }
            process = p
            lock.unlock()
            p.waitUntilExit()
            try check()
            return p.terminationStatus == 0
        }
    }

    // MARK: What each file is

    private static let readable = Set((CGImageSourceCopyTypeIdentifiers() as? [String]) ?? [])

    static func kind(_ url: URL) -> Kind {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return .other }
        return type.conforms(to: .pdf) ? .pdf : type.conforms(to: .image) && readable.contains(type.identifier) ? .image : .other
    }

    static func format(_ url: URL) -> Format? {
        let type = UTType(filenameExtension: url.pathExtension)
        return Format.allCases.first { $0.type == type }
    }

    // MARK: Images

    private struct Picture { var image: CGImage; var properties: [CFString: Any] }

    /// The picture the right way up, and no larger than asked.
    private static func open(_ url: URL, side: Int? = nil) throws -> Picture {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(source) > 0 else { throw Trouble.unreadable(url) }
        var properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
        let largest = max(properties[kCGImagePropertyPixelWidth] as? Int ?? 0, properties[kCGImagePropertyPixelHeight] as? Int ?? 0)
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: min(side ?? .max, largest > 0 ? largest : 16384)]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { throw Trouble.unreadable(url) }
        // Keeps the date, camera and place, but not what described the old pixels.
        let kept = [kCGImagePropertyExifDictionary, kCGImagePropertyTIFFDictionary, kCGImagePropertyGPSDictionary, kCGImagePropertyIPTCDictionary]
        properties = properties.filter { kept.contains($0.key) }
        for (group, keys) in [(kCGImagePropertyExifDictionary, [kCGImagePropertyExifPixelXDimension, kCGImagePropertyExifPixelYDimension]), (kCGImagePropertyTIFFDictionary, [kCGImagePropertyTIFFOrientation])] {
            guard var values = properties[group] as? [CFString: Any] else { continue }
            keys.forEach { values[$0] = nil }
            properties[group] = values
        }
        properties[kCGImagePropertyOrientation] = 1
        return Picture(image: image, properties: properties)
    }

    private static func write(_ picture: Picture, as format: Format, quality: Double, to url: URL) throws {
        let image = format == .jpg && transparent(picture.image) ? try onWhite(picture.image) : picture.image
        guard let target = CGImageDestinationCreateWithURL(url as CFURL, format.type.identifier as CFString, 1, nil) else { throw Trouble(L("Não consegui criar o ficheiro", "Could not create the file")) }
        var properties = picture.properties
        properties[kCGImageDestinationLossyCompressionQuality] = quality
        CGImageDestinationAddImage(target, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(target) else { throw Trouble(L("Não consegui criar o ficheiro", "Could not create the file")) }
    }

    /// Whether anything can be seen through it, and not only whether it could.
    static func transparent(_ image: CGImage) -> Bool {
        if [.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo) { return false }
        let scale = min(1, 512 / Double(max(image.width, image.height)))
        let w = max(1, Int(Double(image.width) * scale)), h = max(1, Int(Double(image.height) * scale))
        guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return true }
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let bytes = context.data?.assumingMemoryBound(to: UInt8.self) else { return true }
        return stride(from: 3, to: w * h * 4, by: 4).contains { bytes[$0] < 250 }
    }

    private static func onWhite(_ image: CGImage) throws -> CGImage {
        let space = image.colorSpace.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw Trouble(L("A imagem é demasiado grande", "The image is too large")) }
        let all = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(all)
        context.draw(image, in: all)
        guard let result = context.makeImage() else { throw Trouble(L("A imagem é demasiado grande", "The image is too large")) }
        return result
    }

    static func convert(_ url: URL, to format: Format, _ place: Place) throws -> URL {
        try place.make(url, name: base(url), ext: format.ext) { try write(open(url), as: format, quality: 0.92, to: $0) }
    }

    struct Reduced { var file: URL; var before: Int; var after: Int }

    static func reduce(_ url: URL, _ quality: Quality, _ place: Place) throws -> Reduced {
        let picture = try open(url, side: quality.side), see = transparent(picture.image)
        // What cannot be compressed becomes a JPG, unless it is see-through.
        let format: Format = self.format(url) == .heic ? .heic : see ? .png : .jpg
        let before = size(url)
        var after = 0
        let file = try place.make(url, name: base(url) + L(" (reduzida)", " (smaller)"), ext: format.ext) { temporary in
            try write(picture, as: format, quality: quality.amount, to: temporary)
            after = size(temporary)
            if before > 0, Double(after) > Double(before) * 0.97 {
                throw Trouble(see && format == .png ? L("Não dá para reduzir mais sem perder a transparência", "It cannot get smaller without losing transparency") : L("Já é pequena: não dava para reduzir", "Already small: nothing to gain"))
            }
        }
        return Reduced(file: file, before: before, after: after)
    }

    static func cutout(_ url: URL, _ place: Place) throws -> URL {
        let picture = try open(url)
        let request = VNGenerateForegroundInstanceMaskRequest(), handler = VNImageRequestHandler(cgImage: picture.image)
        do { try handler.perform([request]) } catch { throw Trouble(L("Este Mac não conseguiu tirar o fundo", "This Mac could not remove the background")) }
        guard let found = request.results?.first, !found.allInstances.isEmpty else { throw Trouble(L("Não encontrei o que recortar nesta imagem", "Nothing stands out from the background")) }
        let buffer = try found.generateMaskedImage(ofInstances: found.allInstances, from: handler, croppedToInstancesExtent: false)
        let image = CIImage(cvPixelBuffer: buffer), space = picture.image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let result = CIContext().createCGImage(image, from: image.extent, format: .RGBA8, colorSpace: space) else { throw Trouble(L("Este Mac não conseguiu tirar o fundo", "This Mac could not remove the background")) }
        return try place.make(url, name: base(url) + L(" (sem fundo)", " (no background)"), ext: "png") { try write(Picture(image: result, properties: picture.properties), as: .png, quality: 1, to: $0) }
    }

    // MARK: Text

    static func text(_ urls: [URL], _ job: Job) throws -> String {
        var found: [String] = []
        for (i, url) in urls.enumerated() {
            if urls.count > 1 { job.progress(i + 1, urls.count) }
            try job.check()
            let text = kind(url) == .pdf ? try document(url, job, alone: urls.count == 1) : try read(open(url).image, job)
            if !text.isEmpty { found.append(text) }
        }
        guard !found.isEmpty else { throw Trouble(L("Não encontrei texto", "No text found")) }
        return found.joined(separator: "\n\n")
    }

    /// The reader of macOS, which is always ready. An app's own takes almost a minute to prepare the first time.
    private static func read(_ image: CGImage, _ job: Job) throws -> String {
        guard ImageAnalyzer.isSupported else { return try readHere(image) }
        final class Answer { var text: Result<String, Error> = .success("") }
        let answer = Answer(), ready = DispatchSemaphore(value: 0)
        let work = Task.detached {
            do { answer.text = .success(try await ImageAnalyzer().analyze(image, orientation: .up, configuration: .init([.text])).transcript) } catch { answer.text = .failure(error) }
            ready.signal()
        }
        let limit = Date().addingTimeInterval(30)
        while ready.wait(timeout: .now() + 0.2) == .timedOut {
            do { try job.check() } catch { work.cancel(); throw error }
            if Date() > limit { work.cancel(); return try readHere(image) }
        }
        if case .success(let text) = answer.text { return text.trimmingCharacters(in: .whitespacesAndNewlines) }
        return try readHere(image)
    }

    private static func readHere(_ image: CGImage) throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = ["pt-BR", "en-US", "es-ES", "fr-FR", "de-DE", "it-IT"]
        request.automaticallyDetectsLanguage = true
        try VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }

    private static func pdf(_ url: URL) throws -> PDFDocument {
        guard let document = PDFDocument(url: url) else { throw Trouble.unreadable(url) }
        if document.isLocked { throw Trouble(L("\(url.lastPathComponent) tem palavra-passe", "\(url.lastPathComponent) has a password")) }
        return document
    }

    private static func document(_ url: URL, _ job: Job, alone: Bool) throws -> String {
        let document = try pdf(url)
        guard document.allowsCopying else { throw Trouble(L("Este PDF não deixa copiar o texto", "This PDF does not allow copying text")) }
        let text = (document.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty { return text }
        // Scanned pages: reads them as pictures.
        var pages: [String] = []
        for i in 0..<document.pageCount {
            if alone, document.pageCount > 1 { job.progress(i + 1, document.pageCount) }
            try job.check()
            try autoreleasepool {
                guard let page = document.page(at: i) else { return }
                let bounds = page.bounds(for: .cropBox), scale = 2400 / max(bounds.width, bounds.height, 1)
                let picture = page.thumbnail(of: CGSize(width: bounds.width * scale, height: bounds.height * scale), for: .cropBox)
                if let image = picture.cgImage(forProposedRect: nil, context: nil, hints: nil) { pages.append(try read(image, job)) }
            }
        }
        return pages.filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    // MARK: PDF and ZIP

    /// One PDF with everything, in the order given.
    static func join(_ urls: [URL], _ job: Job, _ place: Place) throws -> URL {
        guard let first = urls.first else { throw Cancelled() }
        let name = base(first) + (urls.count > 1 ? L(" (juntos)", " (joined)") : "")
        return try place.make(first, name: name, ext: "pdf") { temporary in
            let result = PDFDocument()
            var sources: [PDFDocument] = [] // the pages need them until the end
            for (i, url) in urls.enumerated() {
                if urls.count > 1 { job.progress(i + 1, urls.count) }
                try job.check()
                try autoreleasepool {
                    let source = kind(url) == .pdf ? try pdf(url) : try page(url)
                    sources.append(source)
                    for p in 0..<source.pageCount { if let page = source.page(at: p)?.copy() as? PDFPage { result.insert(page, at: result.pageCount) } }
                }
            }
            guard result.pageCount > 0, withExtendedLifetime(sources, { result.write(to: temporary) }) else { throw Trouble(L("Não consegui criar o PDF", "Could not create the PDF")) }
        }
    }

    /// The picture on a page of its own shape, as long as an A4.
    private static func page(_ url: URL) throws -> PDFDocument {
        let picture = try open(url)
        var image = picture.image
        if format(url) != .png, !transparent(image) {
            // Stays compressed, or a few photos would make a huge file.
            let data = NSMutableData()
            if let target = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) {
                CGImageDestinationAddImage(target, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
                if CGImageDestinationFinalize(target), let provider = CGDataProvider(data: data), let small = CGImage(jpegDataProviderSource: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) { image = small }
            }
        }
        let scale = 842 / Double(max(image.width, image.height)), data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: Double(image.width) * scale, height: Double(image.height) * scale)
        guard let consumer = CGDataConsumer(data: data), let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { throw Trouble.unreadable(url) }
        context.beginPDFPage(nil)
        context.draw(image, in: box)
        context.endPDFPage()
        context.closePDF()
        guard let document = PDFDocument(data: data as Data) else { throw Trouble.unreadable(url) }
        return document
    }

    static func zip(_ urls: [URL], _ job: Job, _ place: Place) throws -> URL {
        guard let first = urls.first else { throw Cancelled() }
        for url in urls where !FileManager.default.isReadableFile(atPath: url.path) { throw Trouble.unreadable(url) }
        return try place.make(first, name: urls.count == 1 ? base(first) : L("Arquivo", "Archive"), ext: "zip") { temporary in
            // Without what only the Mac understands, which others would see as strange extra files.
            var arguments = ["-c", "-k", "--norsrc", "--noextattr", "--noqtn", "--noacl"]
            var isFolder: ObjCBool = false
            var source = first
            var gathered: URL?
            defer { if let gathered { try? FileManager.default.removeItem(at: gathered) } }
            if urls.count == 1 {
                FileManager.default.fileExists(atPath: first.path, isDirectory: &isFolder)
                if isFolder.boolValue { arguments.append("--keepParent") }
            } else {
                // Gathers copies in one folder. On the same disk they take no space.
                source = temporary.deletingLastPathComponent().appendingPathComponent("files", isDirectory: true)
                gathered = source
                try FileManager.default.createDirectory(at: source, withIntermediateDirectories: false)
                for (i, url) in urls.enumerated() {
                    job.progress(i + 1, urls.count)
                    try job.check()
                    try FileManager.default.copyItem(at: url, to: free(source, name: url.deletingPathExtension().lastPathComponent, ext: url.pathExtension))
                }
            }
            guard try job.run("/usr/bin/ditto", arguments + [source.path, temporary.path]) else { throw Trouble(L("Não consegui criar o ZIP", "Could not create the ZIP")) }
        }
    }

    // MARK: Where results go

    /// Next to the original, or in Downloads if the user prefers or that folder does not allow it.
    final class Place {
        private let inDownloads: Bool
        private let downloads: URL
        private(set) var elsewhere = false // had to use Downloads

        init(inDownloads: Bool, downloads: URL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]) {
            self.inDownloads = inDownloads
            self.downloads = downloads
        }

        /// The file only shows up when it is complete.
        func make(_ original: URL, name: String, ext: String, _ work: (URL) throws -> Void) throws -> URL {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Notch-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let temporary = folder.appendingPathComponent("result.\(ext)")
            try work(temporary)
            let beside = original.deletingLastPathComponent()
            if !inDownloads, let file = move(temporary, to: beside, name, ext) { return file }
            guard let file = move(temporary, to: downloads, name, ext) else { throw Trouble(L("O macOS não deixou guardar o resultado", "macOS did not allow saving the result")) }
            if !inDownloads { elsewhere = true }
            return file
        }

        private func move(_ file: URL, to folder: URL, _ name: String, _ ext: String) -> URL? {
            for _ in 0..<5 { // another app may take the name meanwhile
                let target = FileTools.free(folder, name: name, ext: ext)
                do {
                    try FileManager.default.moveItem(at: file, to: target)
                    return target
                } catch CocoaError.fileWriteFileExists { continue } catch { return nil }
            }
            return nil
        }
    }

    /// A name that is not taken: with a number, if needed.
    static func free(_ folder: URL, name: String, ext: String) -> URL {
        var name = name
        while name.utf8.count > 230 { name.removeLast() }
        let end = ext.isEmpty ? "" : "." + ext
        var url = folder.appendingPathComponent(name + end), n = 2
        while (try? FileManager.default.attributesOfItem(atPath: url.path)) != nil {
            url = folder.appendingPathComponent("\(name) \(n)\(end)")
            n += 1
        }
        return url
    }

    private static func base(_ url: URL) -> String { url.deletingPathExtension().lastPathComponent }
    static func size(_ url: URL) -> Int { (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0 }
}
