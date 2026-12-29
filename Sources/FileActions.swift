import AppKit
import SwiftUI

/// What can be done with the files on the shelf and in Recent, and what is being done now.
final class FileActions: ObservableObject {
    enum Action: Equatable { case convert(FileTools.Format), reduce, cutout, text, pdf, zip, path }
    struct Status: Equatable { var symbol: String; var text: String; var warning = false; var working = false }

    @Published private(set) var selection: [URL] = [] // in the order they were picked
    @Published private(set) var busy: Set<URL> = []
    @Published private(set) var status: Status?
    /// The panel does not close before this, even with the pointer outside: the menu may have ended there.
    private(set) var stayUntil = Date.distantPast

    var isOpen: () -> Bool = { false }
    var copy: (String) -> Void = {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString($0, forType: .string)
    }
    private let settings: Settings
    private let shelf: Shelf
    private let arrivals: Arrivals
    private let notices: Notices
    private let queue = OperationQueue()
    private var job: FileTools.Job?
    private var clear: DispatchWorkItem?

    init(settings: Settings, shelf: Shelf, arrivals: Arrivals, notices: Notices) {
        self.settings = settings
        self.shelf = shelf
        self.arrivals = arrivals
        self.notices = notices
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .userInitiated
    }

    // MARK: Selection

    func toggle(_ url: URL) {
        if let i = selection.firstIndex(of: url) { selection.remove(at: i) } else { selection.append(url) }
    }
    func deselect() { if !selection.isEmpty { selection = [] } }

    /// Called when the panel opens.
    func opened() { deselect() }

    /// An action on a selected file is for all of them.
    func targets(_ url: URL) -> [URL] { selection.contains(url) ? selection : [url] }

    /// What the buttons next to the shelf send.
    var chosen: [URL] { selection.isEmpty ? shelf.files : selection }

    // MARK: Doing

    func run(_ action: Action, _ urls: [URL]) {
        deselect()
        if action == .path { copy(urls.map(\.path).joined(separator: "\n")); return finish(L("Caminho copiado", "Path copied")) }
        // One thing at a time, so that it is always clear what is being done.
        guard job == nil else { return NSSound.beep() }
        let job = FileTools.Job(), prefs = settings.prefs
        self.job = job
        let doing = FileActions.doing(action)
        busy = Set(urls)
        clear?.cancel()
        status = Status(symbol: "", text: doing + "…", working: true)
        stayUntil = Date().addingTimeInterval(2)
        job.progress = { [weak self] n, all in
            DispatchQueue.main.async { if self?.job === job { self?.status?.text = L("\(doing) \(n) de \(all)…", "\(doing) \(n) of \(all)…") } }
        }
        queue.addOperation { [weak self] in
            let result = Result { try FileActions.perform(action, urls, prefs, job) }
            DispatchQueue.main.async { self?.done(result) }
        }
    }

    func cancel() { job?.cancel() }

    struct Outcome { var made: [Made] = []; var text = ""; var warning = false; var copied: String? }
    struct Made: Equatable { var file: URL; var from: URL }

    static func perform(_ action: Action, _ urls: [URL], _ prefs: Prefs, _ job: FileTools.Job) throws -> Outcome {
        let place = FileTools.Place(inDownloads: prefs.resultsInDownloads)
        var outcome = Outcome()
        /// Each file on its own: one that fails does not stop the others.
        func each(_ work: (URL) throws -> URL) throws {
            var trouble: Error?
            for (i, url) in urls.enumerated() {
                if urls.count > 1 { job.progress(i + 1, urls.count) }
                do {
                    try job.check()
                    try autoreleasepool { outcome.made.append(Made(file: try work(url), from: url)) }
                } catch is FileTools.Cancelled {
                    if outcome.made.isEmpty { throw FileTools.Cancelled() }
                    outcome.text = L("Parado: \(outcome.made.count) de \(urls.count)", "Stopped: \(outcome.made.count) of \(urls.count)")
                    return
                } catch { trouble = error }
            }
            guard let trouble else { return }
            if outcome.made.isEmpty { throw trouble }
            outcome.text = L("\(outcome.made.count) de \(urls.count) prontos", "\(outcome.made.count) of \(urls.count) done")
            outcome.warning = true
        }
        switch action {
        case .convert(let format): try each { try FileTools.convert($0, to: format, place) }
        case .reduce:
            var before = 0, after = 0
            try each {
                let r = try FileTools.reduce($0, prefs.reduceQuality, place)
                before += r.before
                after += r.after
                return r.file
            }
            let change = "\(bytes(before)) → \(bytes(after))"
            outcome.text = outcome.text.isEmpty ? change : "\(outcome.text) · \(change)"
        case .cutout: try each { try FileTools.cutout($0, place) }
        case .text:
            outcome.copied = try FileTools.text(urls, job)
            outcome.text = L("Texto copiado", "Text copied")
        case .pdf: outcome.made = [Made(file: try FileTools.join(urls, job, place), from: urls[urls.count - 1])]
        case .zip: outcome.made = [Made(file: try FileTools.zip(urls, job, place), from: urls[urls.count - 1])]
        case .path: break
        }
        if outcome.text.isEmpty { outcome.text = outcome.made.count == 1 ? L("Pronto: ", "Done: ") + outcome.made[0].file.lastPathComponent : L("\(outcome.made.count) ficheiros prontos", "\(outcome.made.count) files ready") }
        if place.elsewhere { outcome.text = L("Guardado nos Downloads: o macOS não deixou na pasta original", "Saved in Downloads: macOS did not allow the original folder") }
        return outcome
    }

    private func done(_ result: Result<Outcome, Error>) {
        job = nil
        busy = []
        switch result {
        case .success(let outcome):
            if let text = outcome.copied { copy(text) }
            // Next to the original, wherever it is; on the shelf if it is no longer in either.
            let recent = outcome.made.filter { made in !shelf.files.contains(made.from) && arrivals.recents.contains { $0.url == made.from } }
            for made in outcome.made where !recent.contains(made) { shelf.add([made.file], after: made.from) }
            arrivals.made(outcome.made.map(\.file), beside: Dictionary(recent.map { ($0.file, $0.from) }) { a, _ in a })
            finish(outcome.text, warning: outcome.warning)
        case .failure(is FileTools.Cancelled): finish(L("Cancelado", "Cancelled"), symbol: "xmark")
        case .failure(let error): finish((error as? FileTools.Trouble)?.text ?? error.localizedDescription, warning: true)
        }
    }

    private func finish(_ text: String, symbol: String = "checkmark", warning: Bool = false) {
        clear?.cancel()
        let seconds = warning ? 6.0 : 4.0
        status = Status(symbol: warning ? "exclamationmark.triangle.fill" : symbol, text: text, warning: warning)
        let work = DispatchWorkItem { [weak self] in self?.status = nil }
        clear = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
        if isOpen() { stayUntil = Date().addingTimeInterval(warning ? 3 : 2) } else {
            notices.show(Notice(symbol: warning ? "exclamationmark.triangle.fill" : symbol, title: text, value: warning ? L("Falhou", "Failed") : L("Pronto", "Done"), warning: warning), for: 4)
        }
    }

    private static func bytes(_ n: Int) -> String {
        let f = ByteCountFormatter()
        f.countStyle = .file
        return f.string(fromByteCount: Int64(n))
    }

    private static func doing(_ action: Action) -> String {
        switch action {
        case .convert: L("A converter", "Converting")
        case .reduce: L("A reduzir", "Making smaller")
        case .cutout: L("A tirar o fundo", "Removing the background")
        case .text: L("A ler o texto", "Reading the text")
        case .pdf: L("A criar o PDF", "Creating the PDF")
        case .zip: L("A comprimir", "Compressing")
        case .path: ""
        }
    }

    // MARK: The menu

    struct Entry: Identifiable {
        var id = UUID()
        var title: String
        var symbol = ""
        var children: [Entry] = []
        var action: (() -> Void)?
        var line = false
        static var divider: Entry { Entry(title: "", line: true) }
    }

    /// Only what makes sense for these files.
    static func actions(_ urls: [URL]) -> [(title: String, symbol: String, options: [(String, Action)])] {
        let kinds = urls.map(FileTools.kind), many = urls.count > 1
        let images = kinds.allSatisfy { $0 == .image }, pages = kinds.allSatisfy { $0 != .other }
        var list: [(title: String, symbol: String, options: [(String, Action)])] = []
        if images {
            let formats = FileTools.Format.allCases.filter { format in !urls.allSatisfy { FileTools.format($0) == format } }
            list.append((many ? L("Converter todas para", "Convert all to") : L("Converter para", "Convert to"), "arrow.triangle.2.circlepath", formats.map { ($0.rawValue, .convert($0)) } + (many ? [] : [("PDF", .pdf)])))
            if !urls.contains(where: { $0.pathExtension.lowercased() == "gif" }) { list.append((L("Reduzir o tamanho", "Make smaller"), "arrow.down.right.and.arrow.up.left", [("", .reduce)])) }
            list.append((L("Tirar o fundo", "Remove the background"), "person.and.background.dotted", [("", .cutout)]))
        }
        if pages {
            if many { list.append((L("Juntar num PDF", "Join in one PDF"), "doc.on.doc", [("", .pdf)])) }
            list.append((L("Copiar o texto", "Copy the text"), "text.viewfinder", [("", .text)]))
        }
        list.append((L("Comprimir em ZIP", "Compress to ZIP"), "doc.zipper", [("", .zip)]))
        list.append((many ? L("Copiar os caminhos", "Copy the paths") : L("Copiar o caminho", "Copy the path"), "link", [("", .path)]))
        return list
    }

    func menu(_ url: URL, _ more: [Entry]) -> [Entry] {
        let urls = targets(url), many = urls.count > 1
        var entries: [Entry] = []
        if many { entries.append(Entry(title: L("\(urls.count) ficheiros", "\(urls.count) files"))) } else {
            entries.append(Entry(title: L("Abrir", "Open"), symbol: "arrow.up.forward.app") { NSWorkspace.shared.open(url) })
        }
        entries.append(Entry(title: L("Mostrar no Finder", "Show in Finder"), symbol: "folder") { NSWorkspace.shared.activateFileViewerSelecting(urls) })
        entries.append(.divider)
        for item in FileActions.actions(urls) {
            if item.options.count == 1 { entries.append(Entry(title: item.title, symbol: item.symbol) { [weak self] in self?.run(item.options[0].1, urls) }) } else {
                entries.append(Entry(title: item.title, symbol: item.symbol, children: item.options.map { option in Entry(title: option.0) { [weak self] in self?.run(option.1, urls) } }))
            }
        }
        entries.append(.divider)
        entries.append(Entry(title: "AirDrop", symbol: "dot.radiowaves.left.and.right") { Shelf.share(urls, via: .sendViaAirDrop) })
        entries.append(Entry(title: L("Mensagens", "Messages"), symbol: "message") { Shelf.share(urls, via: .composeMessage) })
        entries.append(Entry(title: "Mail", symbol: "envelope") { Shelf.share(urls, via: .composeEmail) })
        entries.append(.divider)
        entries += more
        if !selection.isEmpty { entries.append(Entry(title: L("Tirar a seleção", "Deselect"), symbol: "circle.dashed") { [weak self] in self?.deselect() }) }
        return entries
    }

    /// The same menu, from a button. Made by AppKit so that it outlives the button, which goes away with the pointer.
    static func popUp(_ entries: [Entry]) {
        let place = NSEvent.mouseLocation
        DispatchQueue.main.async { native(entries).popUp(positioning: nil, at: place, in: nil) }
    }

    private final class Item: NSMenuItem {
        private var run: (() -> Void)?
        convenience init(_ entry: Entry) {
            self.init(title: entry.title, action: entry.action == nil ? nil : #selector(chosen), keyEquivalent: "")
            run = entry.action
            target = self
            if !entry.symbol.isEmpty { image = NSImage(systemSymbolName: entry.symbol, accessibilityDescription: nil) }
        }
        @objc private func chosen() { run?() }
    }

    static func native(_ entries: [Entry]) -> NSMenu {
        let menu = NSMenu()
        for entry in entries {
            if entry.line { menu.addItem(.separator()); continue }
            let item = Item(entry)
            if !entry.children.isEmpty { item.submenu = native(entry.children) }
            menu.addItem(item)
        }
        return menu
    }
}

// MARK: Views

struct FileMenu: View {
    var entries: [FileActions.Entry]
    var body: some View {
        ForEach(entries) { entry in
            if entry.line { Divider() } else if !entry.children.isEmpty {
                Menu { FileMenu(entries: entry.children) } label: { label(entry) }
            } else if let action = entry.action { Button(action: action) { label(entry) } } else { Text(entry.title) }
        }
    }
    @ViewBuilder private func label(_ entry: FileActions.Entry) -> some View {
        if entry.symbol.isEmpty { Text(entry.title) } else { Label(entry.title, systemImage: entry.symbol) }
    }
}

/// Click, selection, menu and progress of a file, the same on the shelf and in Recent.
struct FileBehavior: ViewModifier {
    @ObservedObject var actions: FileActions
    var url: URL
    var tint: Color
    var entries: () -> [FileActions.Entry]

    func body(content: Content) -> some View {
        let place = actions.selection.firstIndex(of: url), working = actions.busy.contains(url)
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        content
            .opacity(working ? 0.45 : 1)
            .overlay { if working { ProgressView().controlSize(.small).tint(.white) } }
            .background { if place != nil { shape.fill(tint.opacity(0.2)) } }
            .overlay { if place != nil { shape.strokeBorder(tint, lineWidth: 1.5) } }
            .overlay(alignment: .topLeading) {
                if let place, actions.selection.count > 1 {
                    Text("\(place + 1)").font(.system(size: 9, weight: .bold)).foregroundStyle(.black)
                        .frame(minWidth: 15, minHeight: 15).background(Capsule().fill(tint)).padding(2).allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                if NSEvent.modifierFlags.contains(.command) { actions.toggle(url) } else { NSWorkspace.shared.open(url) }
            }
            .onDrag { NSItemProvider(object: url as NSURL) }
            .contextMenu { FileMenu(entries: entries()) }
            .accessibilityAddTraits(place != nil ? .isSelected : [])
    }
}

/// Over the files for a moment: what is being done, and how it went.
struct FileStatus: View {
    @ObservedObject var actions: FileActions
    @ObservedObject var shelf: Shelf
    var tint: Color

    var body: some View {
        ZStack {
            if let status = actions.status {
                HStack(spacing: 7) {
                    if status.working { ProgressView().controlSize(.mini).tint(.white) } else {
                        Image(systemName: status.symbol).font(.system(size: 10, weight: .bold)).foregroundStyle(status.warning ? .orange : tint)
                    }
                    Text(status.text).font(.system(size: 11, weight: .medium)).monospacedDigit().lineLimit(2).truncationMode(.middle).foregroundStyle(.white)
                    if status.working {
                        Button(action: actions.cancel) { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).frame(width: 16, height: 16).contentShape(Rectangle()) }
                            .buttonStyle(.plain).foregroundStyle(.white.opacity(0.7)).help(L("Cancelar", "Cancel")).accessibilityLabel(L("Cancelar", "Cancel"))
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 15, style: .continuous).fill(.black.opacity(0.72))).background(Glass(RoundedRectangle(cornerRadius: 15, style: .continuous)))
                .shadow(color: .black.opacity(0.35), radius: 6, y: 2)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.trailing, shelf.files.isEmpty ? 0 : 124) // leaves the buttons free
        .animation(.smooth(duration: 0.25), value: actions.status)
    }
}
