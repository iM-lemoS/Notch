import AppKit
import QuickLookThumbnailing
import SwiftUI

/// File shelf. It only stores locations: the files stay where they are.
final class Shelf: ObservableObject {
    @Published private(set) var files: [URL] = []
    @Published private(set) var thumbnails: [URL: NSImage] = [:]
    private let defaults: UserDefaults
    private static let key = "shelf"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        files = (defaults.stringArray(forKey: Shelf.key) ?? []).map { URL(fileURLWithPath: $0) }
    }

    func add(_ urls: [URL]) {
        for url in urls.map(\.standardizedFileURL) where url.isFileURL && !files.contains(url) { files.append(url) }
        save()
    }

    /// What was made from a file goes next to it.
    func add(_ urls: [URL], after other: URL) {
        let new = urls.map(\.standardizedFileURL).filter { !files.contains($0) }
        files.insert(contentsOf: new, at: files.firstIndex(of: other.standardizedFileURL).map { $0 + 1 } ?? files.count)
        save()
    }

    func remove(_ url: URL) {
        let url = url.standardizedFileURL
        files.removeAll { $0 == url }
        thumbnails[url] = nil
        save()
    }

    func clear() {
        files = []
        thumbnails = [:]
        save()
    }

    /// Drops entries that have since been deleted or moved.
    func prune() {
        let existing = files.filter { FileManager.default.fileExists(atPath: $0.path) }
        if existing != files { files = existing; save() }
    }

    func loadThumbnail(_ url: URL) {
        guard thumbnails[url] == nil else { return }
        thumbnails[url] = NSWorkspace.shared.icon(forFile: url.path)
        Shelf.thumbnail(url) { [weak self] image in if self?.files.contains(url) == true { self?.thumbnails[url] = image } }
    }

    /// Made by macOS, for the files it knows how to show.
    static func thumbnail(_ url: URL, then done: @escaping (NSImage) -> Void) {
        let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 64, height: 48), scale: 2, representationTypes: .thumbnail)
        QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { result, _ in
            guard let image = result?.nsImage else { return }
            DispatchQueue.main.async { done(image) }
        }
    }

    private func save() { defaults.set(files.map(\.path), forKey: Shelf.key) }

    static func share(_ urls: [URL], via name: NSSharingService.Name) {
        guard !urls.isEmpty, let service = NSSharingService(named: name), service.canPerform(withItems: urls) else {
            NSSound.beep()
            return
        }
        NSApp.activate(ignoringOtherApps: true)
        service.perform(withItems: urls)
    }

    /// Reads the dropped files and delivers them all together.
    static func read(_ providers: [NSItemProvider], then done: @escaping ([URL]) -> Void) {
        let group = DispatchGroup(), lock = NSLock()
        var found: [Int: URL] = [:]
        for (i, provider) in providers.enumerated() {
            group.enter()
            _ = provider.loadDataRepresentation(forTypeIdentifier: "public.file-url") { data, _ in
                if let data, let url = URL(dataRepresentation: data, relativeTo: nil), url.isFileURL {
                    lock.lock(); found[i] = (url as NSURL).filePathURL ?? url; lock.unlock()
                }
                group.leave()
            }
        }
        group.notify(queue: .main) { done(found.sorted { $0.key < $1.key }.map(\.value)) }
    }
}

struct ShelfPanel: View {
    @ObservedObject var shelf: Shelf
    @ObservedObject var actions: FileActions
    var dragging: Bool
    var targeted: Bool // files are over the panel, which keeps them wherever they are dropped except on AirDrop
    var tint: Color
    var dropped: () -> Void
    @LocalState private var overAirDrop = false

    var body: some View {
        Group {
            if dragging {
                HStack(spacing: 12) {
                    DropZone(symbol: "tray.and.arrow.down.fill", title: L("Guardar aqui", "Keep here"), tint: tint, targeted: targeted && !overAirDrop)
                    DropZone(symbol: "dot.radiowaves.left.and.right", title: L("Enviar por AirDrop", "Send with AirDrop"), tint: tint, targeted: overAirDrop)
                        .onDrop(of: ["public.file-url"], isTargeted: $overAirDrop) {
                            Shelf.read($0) { Shelf.share($0, via: .sendViaAirDrop); dropped() }
                            return true
                        }
                }
            } else if shelf.files.isEmpty {
                DropZone(symbol: "tray.and.arrow.down", title: L("Arrasta ficheiros para aqui", "Drag files here"), tint: tint, targeted: targeted)
            } else {
                files
            }
        }
        .onAppear(perform: shelf.prune)
    }

    private var files: some View {
        HStack(spacing: 12) {
            ScrollView(.vertical, showsIndicators: false) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 60, maximum: 76), spacing: 6)], alignment: .leading, spacing: 8) {
                    ForEach(shelf.files, id: \.self) { ShelfItem(shelf: shelf, actions: actions, url: $0, tint: tint) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity)
            VStack(spacing: 4) {
                ShelfAction(symbol: "dot.radiowaves.left.and.right", title: "AirDrop") { Shelf.share(actions.chosen, via: .sendViaAirDrop) }
                ShelfAction(symbol: "message.fill", title: L("Mensagens", "Messages")) { Shelf.share(actions.chosen, via: .composeMessage) }
                ShelfAction(symbol: "envelope.fill", title: "Mail") { Shelf.share(actions.chosen, via: .composeEmail) }
                if actions.selection.isEmpty { ShelfAction(symbol: "xmark", title: L("Limpar", "Clear"), action: shelf.clear) } else {
                    ShelfAction(symbol: "circle.dashed", title: L("Tirar seleção", "Deselect"), action: actions.deselect)
                }
            }
            .frame(width: 112)
        }
    }
}

private struct ShelfItem: View {
    @ObservedObject var shelf: Shelf
    @ObservedObject var actions: FileActions
    var url: URL
    var tint: Color
    @LocalState private var hover = false

    var body: some View {
        VStack(spacing: 3) {
            Image(nsImage: shelf.thumbnails[url] ?? NSWorkspace.shared.icon(forFile: url.path))
                .resizable().aspectRatio(contentMode: .fit).frame(width: 40, height: 40)
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            Text(url.lastPathComponent).font(.system(size: 9)).lineLimit(1).truncationMode(.middle)
                .foregroundStyle(.white.opacity(0.75))
        }
        .frame(width: 60, height: 60)
        .background(Plain(RoundedRectangle(cornerRadius: 9, style: .continuous), amount: hover ? 1 : 0))
        .modifier(FileBehavior(actions: actions, url: url, tint: tint, entries: entries))
        .overlay(alignment: .bottomTrailing) {
            if hover {
                Button { FileActions.popUp(entries()) } label: {
                    Image(systemName: "ellipsis.circle.fill").font(.system(size: 14)).foregroundStyle(.black, tint)
                }
                .buttonStyle(.plain).padding(.bottom, 13).help(L("O que fazer com este ficheiro", "What to do with this file")).accessibilityLabel(L("Ações", "Actions"))
            }
        }
        .overlay(alignment: .topTrailing) {
            if hover {
                Button { shelf.remove(url) } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 13)).foregroundStyle(.white, .black.opacity(0.7))
                }
                .buttonStyle(.plain).help(L("Tirar da prateleira", "Remove from shelf"))
            }
        }
        .onHover { hover = $0 }
        .onAppear { shelf.loadThumbnail(url) }
        .help(url.lastPathComponent)
    }

    private func entries() -> [FileActions.Entry] {
        let urls = actions.targets(url)
        return actions.menu(url, [FileActions.Entry(title: L("Tirar da prateleira", "Remove from shelf"), symbol: "xmark") {
            urls.forEach(shelf.remove)
            actions.deselect()
        }])
    }
}

private struct ShelfAction: View {
    var symbol: String
    var title: String
    var action: () -> Void
    @LocalState private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol).frame(width: 14)
                Text(title)
                Spacer(minLength: 0)
            }
            .font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.9))
            .padding(.horizontal, 8).frame(height: 25)
            .background(Plain(RoundedRectangle(cornerRadius: 8, style: .continuous), amount: hover ? 1.7 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hover = $0 }
    }
}

private struct DropZone: View {
    var symbol: String
    var title: String
    var tint: Color
    var targeted: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        VStack(spacing: 7) {
            Image(systemName: symbol).font(.system(size: 22, weight: .medium))
            Text(title).font(.system(size: 12, weight: .medium))
        }
        .foregroundStyle(targeted ? tint : .white.opacity(0.6))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(shape.fill(tint.opacity(targeted ? 0.2 : 0.05)))
        .overlay(shape.strokeBorder(targeted ? tint : .white.opacity(0.22),
                                    style: StrokeStyle(lineWidth: 1.5, dash: targeted ? [] : [6, 5])))
        .scaleEffect(targeted ? 1.02 : 1)
        .animation(.spring(response: 0.25, dampingFraction: 0.7), value: targeted)
    }
}
