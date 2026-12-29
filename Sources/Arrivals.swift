import AppKit
import Combine
import SwiftUI

/// A folder where files arrive. It only looks at the names inside it, never at what the files contain.
struct WatchedFolder: Equatable {
    var url: URL
    var onlyScreenshots: Bool

    static func current(_ p: Prefs) -> [WatchedFolder] {
        guard p.showShelf, p.arrivals else { return [] }
        var all: [WatchedFolder] = []
        func add(_ url: URL?, onlyScreenshots: Bool = false) {
            guard let url = url?.resolvingSymlinksInPath().standardizedFileURL else { return }
            if let i = all.firstIndex(where: { $0.url == url }) { if !onlyScreenshots { all[i].onlyScreenshots = false } } else { all.append(.init(url: url, onlyScreenshots: onlyScreenshots)) }
        }
        if p.arriveDownloads { add(FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first) }
        if !p.arriveFolder.isEmpty { add(URL(fileURLWithPath: p.arriveFolder, isDirectory: true)) }
        if p.arriveScreenshots { add(screenshots(UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location")), onlyScreenshots: true) }
        return all
    }

    /// Where macOS saves screenshots: the desktop, unless the user chose another place.
    static func screenshots(_ location: String?) -> URL? {
        if let location, !location.isEmpty {
            let url = URL(fileURLWithPath: (location as NSString).expandingTildeInPath, isDirectory: true)
            var folder: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &folder), folder.boolValue { return url }
        }
        return FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
    }
}

/// Notices finished files in one folder. Everything runs on its own queue, because macOS stops
/// whoever opens the folder while it asks the user for permission.
final class FolderWatcher {
    enum Access { case allowed, denied, missing }
    let folder: WatchedFolder
    var arrived: ([URL]) -> Void = { _ in }
    var changed: () -> Void = {}
    var access: (Access) -> Void = { _ in }

    private struct Waiting { var size: Int64; var since: Date; var checks = 0 }
    private let queue = DispatchQueue(label: "notch.arrivals", qos: .utility)
    private var source: DispatchSourceFileSystemObject?
    private var names: Set<String> = [], ids: Set<UInt64> = []
    private var waiting: [String: Waiting] = [:]
    private var next: DispatchWorkItem?
    private var stopped = false
    private static let settle = 0.6

    init(_ folder: WatchedFolder) { self.folder = folder }

    func start() { queue.async { [self] in open() } }
    func stop() {
        queue.async { [self] in
            stopped = true
            next?.cancel()
            source?.cancel()
            source = nil
        }
    }

    private func open() {
        guard !stopped, source == nil else { return }
        let (state, found) = FolderWatcher.list(folder.url)
        access(state)
        guard state == .allowed else { return }
        let handle = Darwin.open(folder.url.path, O_EVTONLY)
        guard handle >= 0 else { return access(.missing) }
        // What is already there is not news, except downloads still under way.
        for file in found where !FolderWatcher.partial(file.name) { names.insert(file.name); ids.insert(file.id) }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: handle, eventMask: [.write, .delete, .rename], queue: queue)
        source.setEventHandler { [weak self] in self?.scan(in: 0.15) }
        source.setCancelHandler { Darwin.close(handle) }
        source.resume()
        self.source = source
    }

    private func scan(in delay: Double) {
        next?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.scan() }
        next = work
        queue.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func scan() {
        guard !stopped else { return }
        let (state, found) = FolderWatcher.list(folder.url)
        guard state == .allowed else {
            source?.cancel()
            source = nil
            return access(state)
        }
        var known: Set<String> = [], knownIDs: Set<UInt64> = [], still: [String: Waiting] = [:], ready: [URL] = []
        var settled: [(url: URL, id: UInt64, wait: Waiting)] = []
        let partials = found.map(\.name).filter(FolderWatcher.partial)
        for file in found where !FolderWatcher.partial(file.name) {
            // Same name: it was saved again. Same number: it was renamed.
            if names.contains(file.name) || ids.contains(file.id) {
                known.insert(file.name); knownIDs.insert(file.id)
                continue
            }
            let url = folder.url.appendingPathComponent(file.name)
            var info = stat()
            guard lstat(url.path, &info) == 0 else { continue }
            let directory = info.st_mode & S_IFMT == S_IFDIR
            guard directory || info.st_mode & S_IFMT == S_IFREG else { known.insert(file.name); knownIDs.insert(file.id); continue }
            // For a folder, how many things it has: zero while it is empty.
            let size = directory ? Int64((try? FileManager.default.contentsOfDirectory(atPath: url.path).count) ?? 0) : Int64(info.st_size)
            var wait = waiting[file.name] ?? Waiting(size: -1, since: Date())
            wait.checks += 1
            let stem = (file.name as NSString).deletingPathExtension
            let unfinished = partials.contains { $0.hasPrefix(stem) }
            if size == wait.size, size > 0, !unfinished { settled.append((url, file.id, wait)) } else if size == 0, !unfinished, Date().timeIntervalSince(wait.since) > 30 {
                known.insert(file.name); knownIDs.insert(file.id) // an empty file, or a new folder
            } else {
                wait.size = size
                still[file.name] = wait
            }
        }
        let busy = FolderWatcher.beingWritten(settled.map(\.url))
        for (url, id, wait) in settled {
            guard !busy.contains(url) else { still[url.lastPathComponent] = wait; continue }
            known.insert(url.lastPathComponent); knownIDs.insert(id)
            if !folder.onlyScreenshots || FolderWatcher.isScreenshot(url) { ready.append(url) }
        }
        (names, ids, waiting) = (known, knownIDs, still)
        changed()
        if !ready.isEmpty { arrived(ready) }
        // Files do not say when they grow or are closed. Large ones are checked less and less often.
        if let checks = still.values.map(\.checks).min() { scan(in: min(FolderWatcher.settle * pow(1.3, Double(checks - 1)), 3)) }
    }

    // MARK: Files

    /// Names and numbers of what is in the folder, except hidden files.
    static func list(_ url: URL) -> (Access, [(name: String, id: UInt64)]) {
        guard let folder = opendir(url.path) else { return (errno == EPERM || errno == EACCES ? .denied : .missing, []) }
        defer { closedir(folder) }
        var found: [(String, UInt64)] = []
        while let entry = readdir(folder) {
            let name = withUnsafePointer(to: &entry.pointee.d_name) { $0.withMemoryRebound(to: CChar.self, capacity: Int(entry.pointee.d_namlen) + 1) { String(cString: $0) } }
            if !name.hasPrefix("."), !name.hasPrefix("~$") { found.append((name, entry.pointee.d_ino)) }
        }
        return (.allowed, found)
    }

    private static let partials: Set = ["crdownload", "download", "part", "partial", "opdownload", "filepart", "aria2", "ytdl", "tmp", "temp", "!ut", "!qb"]
    /// A download under way, by the name each browser gives it.
    static func partial(_ name: String) -> Bool {
        partials.contains((name as NSString).pathExtension.lowercased()) || name.contains(".sb-")
    }

    static func isScreenshot(_ url: URL) -> Bool {
        let size = listxattr(url.path, nil, 0, XATTR_NOFOLLOW)
        guard size > 0 else { return false }
        var bytes = [CChar](repeating: 0, count: size)
        let read = listxattr(url.path, &bytes, size, XATTR_NOFOLLOW)
        guard read > 0 else { return false }
        return bytes.prefix(read).split(separator: 0).contains {
            let name = String(decoding: $0.map(UInt8.init(bitPattern:)), as: UTF8.self)
            return name.hasPrefix("com.apple.metadata:kMDItemIsScreenCapture") || name.hasPrefix("com.apple.metadata:kMDItemScreenCapture")
        }
    }

    /// Which of these files an app still has open to write in. One pass for all of them, because it looks at every app of the user.
    static func beingWritten(_ urls: [URL]) -> Set<URL> {
        var targets: [UInt64: (url: URL, device: UInt32)] = [:]
        for url in urls {
            var info = stat()
            if lstat(url.path, &info) == 0 { targets[info.st_ino] = (url, UInt32(bitPattern: info.st_dev)) }
        }
        guard !targets.isEmpty else { return [] }
        var pids = [pid_t](repeating: 0, count: max(0, Int(proc_listpids(UInt32(PROC_UID_ONLY), getuid(), nil, 0))) / MemoryLayout<pid_t>.size + 32)
        let bytes = proc_listpids(UInt32(PROC_UID_ONLY), getuid(), &pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        var found: Set<URL> = []
        for pid in pids.prefix(max(0, Int(bytes)) / MemoryLayout<pid_t>.size) where pid > 0 {
            let room = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
            guard room > 0 else { continue }
            var files = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(room) / MemoryLayout<proc_fdinfo>.stride)
            let used = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &files, room)
            for file in files.prefix(max(0, Int(used)) / MemoryLayout<proc_fdinfo>.stride) where file.proc_fdtype == UInt32(PROX_FDTYPE_VNODE) {
                var info = vnode_fdinfo()
                guard proc_pidfdinfo(pid, file.proc_fd, PROC_PIDFDVNODEINFO, &info, Int32(MemoryLayout<vnode_fdinfo>.size)) > 0,
                      info.pfi.fi_openflags & UInt32(FWRITE) != 0, let target = targets[info.pvi.vi_stat.vst_ino],
                      target.device == info.pvi.vi_stat.vst_dev else { continue }
                found.insert(target.url)
            }
        }
        return found
    }
}

/// Screenshots and downloads that have just arrived. They stay where they are; this only remembers them for an hour.
final class Arrivals: ObservableObject {
    struct Item: Identifiable, Equatable { var url: URL; var date: Date; var id: URL { url } }
    /// What the closed notch shows: the newest file, and how many came with it.
    struct News: Equatable { var url: URL; var count: Int }
    /// The strip above the shelf.
    enum Strip: Equatable {
        case none, invite, ready, denied, recents
        var height: CGFloat { switch self { case .none: 0; case .recents: 84; default: 46 } }
    }

    @Published private(set) var recents: [Item] = []
    @Published private(set) var news: News?
    @Published private(set) var denied: [URL] = []
    @Published private(set) var thumbnails: [URL: NSImage] = [:]
    @Published private(set) var justTurnedOn = false
    var needsAccess: () -> Void = {}

    static let most = 5, stay = 6.0, hour = 3600.0
    private let settings: Settings
    private let folders: (Prefs) -> [WatchedFolder]
    private let now: () -> Date
    private var watchers: [FolderWatcher] = []
    private var observer: AnyCancellable?
    private var asked = false // the user has just turned it on
    private var unanswered: Set<URL> = []
    private var batch: [URL] = []
    private var own: [URL: Date] = [:] // made here: they did not arrive
    private var clearNews: DispatchWorkItem?
    private var expiry: Timer?

    init(settings: Settings, folders: @escaping (Prefs) -> [WatchedFolder] = WatchedFolder.current, now: @escaping () -> Date = Date.init) {
        self.settings = settings
        self.folders = folders
        self.now = now
    }

    func start() {
        sync(settings.prefs)
        observer = settings.$prefs.map { WatchedFolder.Choice($0) }.removeDuplicates().dropFirst().receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.asked = true
                self.sync(self.settings.prefs)
            }
    }

    func stop() {
        watchers.forEach { $0.stop() }
        watchers = []
    }

    private func sync(_ prefs: Prefs) {
        let wanted = folders(prefs)
        for watcher in watchers where !wanted.contains(watcher.folder) { watcher.stop() }
        watchers.removeAll { !wanted.contains($0.folder) }
        unanswered = unanswered.filter { url in watchers.contains { $0.folder.url == url } }
        let gone = denied.filter { url in !wanted.contains { $0.url == url } }
        if !gone.isEmpty { denied.removeAll(where: gone.contains) }
        for folder in wanted where !watchers.contains(where: { $0.folder == folder }) { watch(folder) }
        if wanted.isEmpty { clear() }
    }

    private func watch(_ folder: WatchedFolder) {
        let watcher = FolderWatcher(folder)
        watchers.append(watcher)
        unanswered.insert(folder.url)
        func main(_ work: @escaping (Arrivals) -> Void) -> Void {
            DispatchQueue.main.async { [weak self, weak watcher] in
                if let self, self.watchers.contains(where: { $0 === watcher }) { work(self) }
            }
        }
        watcher.arrived = { urls in main { $0.arrived(urls) } }
        watcher.changed = { main { $0.prune() } }
        watcher.access = { access in main { $0.received(access, folder.url) } }
        watcher.start()
    }

    private func received(_ access: FolderWatcher.Access, _ url: URL) {
        if access == .denied { if !denied.contains(url) { denied.append(url) } } else if denied.contains(url) { denied.removeAll { $0 == url } }
        // macOS asks for one folder at a time: the guide waits for the last answer.
        unanswered.remove(url)
        guard asked, unanswered.isEmpty else { return }
        asked = false
        if !denied.isEmpty { needsAccess() }
    }

    /// Tries again the folders that could not be watched, and follows macOS if screenshots now go elsewhere.
    func retry() {
        sync(settings.prefs)
        watchers.forEach { $0.start() }
    }

    // MARK: Files

    func arrived(_ urls: [URL]) {
        let date = now()
        own = own.filter { date.timeIntervalSince($0.value) < 60 }
        let urls = urls.filter { own.removeValue(forKey: $0.standardizedFileURL) == nil }
        guard !urls.isEmpty else { return }
        for url in urls {
            recents.removeAll { $0.url == url }
            recents.insert(Item(url: url, date: date), at: 0)
            load(url)
        }
        recents = Array(recents.prefix(Arrivals.most))
        justTurnedOn = false
        tidy()
        batch = (news == nil ? [] : batch).filter { !urls.contains($0) } + urls
        news = batch.last.map { News(url: $0, count: batch.count) }
        clearNews?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.seen() }
        clearNews = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Arrivals.stay, execute: work)
    }

    /// Files made by the actions go next to the one they came from, without a notice.
    func made(_ files: [URL], beside origins: [URL: URL]) {
        let date = now()
        for file in files {
            own[file.standardizedFileURL] = date
            guard let origin = origins[file], let i = recents.firstIndex(where: { $0.url == origin }) else { continue }
            recents.insert(Item(url: file, date: date), at: i + 1)
            load(file)
        }
        while recents.count > Arrivals.most { recents.remove(at: recents.lastIndex { origins[$0.url] == nil } ?? recents.count - 1) }
        tidy()
    }

    /// The notice has done its job.
    func seen() {
        clearNews?.cancel()
        batch = []
        if news != nil { news = nil }
    }

    func remove(_ url: URL) {
        recents.removeAll { $0.url == url }
        tidy()
        if batch.contains(url) {
            batch.removeAll { $0 == url }
            news = batch.last.map { News(url: $0, count: batch.count) }
        }
    }

    func clear() {
        recents = []
        seen()
        tidy()
        if justTurnedOn { justTurnedOn = false }
    }

    /// Forgets files that were moved or deleted, or came more than an hour ago.
    func prune() {
        let limit = now().addingTimeInterval(-Arrivals.hour)
        for item in recents where item.date <= limit || !FileManager.default.fileExists(atPath: item.url.path) { remove(item.url) }
    }

    /// Called when the panel opens.
    func opened() {
        if justTurnedOn { justTurnedOn = false }
        prune()
        seen()
        if settings.prefs.arrivals { retry() }
    }

    private func tidy() {
        let kept = thumbnails.filter { url, _ in recents.contains { $0.url == url } }
        if kept.count != thumbnails.count { thumbnails = kept }
        expiry?.invalidate()
        expiry = nil
        guard let oldest = recents.map(\.date).min() else { return }
        let timer = Timer(timeInterval: max(oldest.addingTimeInterval(Arrivals.hour).timeIntervalSince(now()), 0) + 1, repeats: false) { [weak self] _ in self?.prune() }
        RunLoop.main.add(timer, forMode: .common)
        expiry = timer
    }

    private func load(_ url: URL) {
        thumbnails[url] = NSWorkspace.shared.icon(forFile: url.path)
        Shelf.thumbnail(url) { [weak self] image in if self?.recents.contains(where: { $0.url == url }) == true { self?.thumbnails[url] = image } }
    }

    // MARK: The strip

    func strip(_ prefs: Prefs) -> Strip {
        guard prefs.showShelf else { return .none }
        if !prefs.arrivals { return prefs.arrivalsInvite ? .invite : .none }
        return !recents.isEmpty ? .recents : !denied.isEmpty ? .denied : justTurnedOn ? .ready : .none
    }

    func turnOn() {
        justTurnedOn = true
        settings.prefs.arrivals = true
    }

    func dismiss(_ strip: Strip) {
        settings.prefs.arrivalsInvite = false
        if strip == .denied { settings.prefs.arrivals = false }
    }

    static func name(_ url: URL) -> String { FileManager.default.displayName(atPath: url.path) }
}

extension WatchedFolder {
    /// The settings that change which folders are watched.
    struct Choice: Equatable {
        var on: Bool, screenshots: Bool, downloads: Bool, folder: String
        init(_ p: Prefs) { (on, screenshots, downloads, folder) = (p.showShelf && p.arrivals, p.arriveScreenshots, p.arriveDownloads, p.arriveFolder) }
    }
}

// MARK: In the panel

/// Above the shelf: the latest files, or a word about turning this on.
struct ArrivalsStrip: View {
    @ObservedObject var arrivals: Arrivals
    @ObservedObject var shelf: Shelf
    @ObservedObject var actions: FileActions
    var strip: Arrivals.Strip
    var tint: Color

    var body: some View {
        switch strip {
        case .none: EmptyView()
        case .recents:
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(L("Recentes", "Recent"))
                    Spacer()
                    Button(L("Limpar", "Clear"), action: arrivals.clear).buttonStyle(.plain).help(L("Os ficheiros ficam onde estão", "The files stay where they are"))
                }
                .font(.system(size: 10, weight: .semibold)).foregroundStyle(.white.opacity(0.5)).padding(.horizontal, 4)
                HStack(spacing: 6) {
                    ForEach(arrivals.recents) { RecentItem(arrivals: arrivals, shelf: shelf, actions: actions, url: $0.url, tint: tint).transition(.scale(scale: 0.8).combined(with: .opacity)) }
                    Spacer(minLength: 0)
                }
                .animation(.smooth(duration: 0.25), value: arrivals.recents)
            }
            .frame(height: Arrivals.Strip.recents.height - 8, alignment: .top)
        case .invite:
            row("sparkles", L("Mostrar aqui capturas e downloads novos?", "Show new screenshots and downloads here?")) {
                PillButton(title: L("Ativar", "Turn on"), tint: tint, action: arrivals.turnOn)
                close(L("Agora não", "Not now"))
            }
        case .ready:
            row("checkmark", L("Pronto. O próximo ficheiro aparece aqui.", "All set. The next file will show up here.")) { EmptyView() }
        case .denied:
            row("lock.fill", arrivals.denied.count == 1 ? L("O macOS não deixa ver a pasta \(Arrivals.name(arrivals.denied[0])).", "macOS is blocking the \(Arrivals.name(arrivals.denied[0])) folder.")
                : L("O macOS não deixa ver as pastas.", "macOS is blocking the folders.")) {
                PillButton(title: L("Autorizar", "Allow"), tint: tint, action: arrivals.needsAccess)
                close(L("Desligar os Recentes", "Turn Recent off"))
            }
        }
    }

    private func close(_ label: String) -> some View {
        ControlButton(symbol: "xmark", label: label, size: 9, side: 20) { arrivals.dismiss(strip) }
    }

    private func row<V: View>(_ symbol: String, _ text: String, @ViewBuilder _ buttons: () -> V) -> some View {
        HStack(spacing: 7) {
            Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(tint)
            Text(text).font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.85)).lineLimit(2).minimumScaleFactor(0.85)
            Spacer(minLength: 4)
            buttons()
        }
        .padding(.leading, 12).padding(.trailing, 8).frame(height: strip.height - 8)
        .background(Plain(RoundedRectangle(cornerRadius: 12, style: .continuous)))
    }
}

private struct PillButton: View {
    var title: String
    var tint: Color
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.black).fixedSize()
                .padding(.horizontal, 10).frame(height: 22).background(Glass(Capsule(), tint: tint)).contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

private struct RecentItem: View {
    @ObservedObject var arrivals: Arrivals
    @ObservedObject var shelf: Shelf
    @ObservedObject var actions: FileActions
    var url: URL
    var tint: Color
    @LocalState private var hover = false

    var body: some View {
        VStack(spacing: 3) {
            Image(nsImage: arrivals.thumbnails[url] ?? NSImage()).resizable().aspectRatio(contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous)).frame(width: 60, height: 38)
            if hover {
                HStack(spacing: 0) {
                    small("ellipsis", L("O que fazer com este ficheiro", "What to do with this file")) { FileActions.popUp(entries()) }
                    small("tray.and.arrow.down.fill", L("Guardar na prateleira", "Keep on the shelf"), keep)
                    small("dot.radiowaves.left.and.right", "AirDrop") { Shelf.share([url], via: .sendViaAirDrop) }
                    small("xmark", L("Tirar dos Recentes", "Remove from Recent")) { arrivals.remove(url) }
                }
                .frame(height: 14)
            } else {
                Text(url.lastPathComponent).font(.system(size: 9)).lineLimit(1).truncationMode(.middle).foregroundStyle(.white.opacity(0.75)).frame(height: 14)
            }
        }
        .frame(width: 66, height: 60)
        .background(Plain(RoundedRectangle(cornerRadius: 9, style: .continuous), amount: hover ? 1 : 0))
        .modifier(FileBehavior(actions: actions, url: url, tint: tint, entries: entries))
        .onHover { hover = $0 }
        .help(url.lastPathComponent)
    }

    private func entries() -> [FileActions.Entry] {
        let urls = actions.targets(url)
        func all(_ title: String, _ symbol: String, _ work: @escaping (URL) -> Void) -> FileActions.Entry {
            FileActions.Entry(title: title, symbol: symbol) {
                urls.forEach(work)
                actions.deselect()
            }
        }
        return actions.menu(url, [
            all(L("Guardar na prateleira", "Keep on the shelf"), "tray.and.arrow.down") { keep($0) },
            all(L("Tirar dos Recentes", "Remove from Recent"), "xmark") { arrivals.remove($0) }
        ])
    }

    private func keep() { keep(url) }
    private func keep(_ url: URL) {
        shelf.add([url])
        arrivals.remove(url)
    }

    private func small(_ symbol: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 9, weight: .semibold)).frame(width: 16, height: 14).contentShape(Rectangle()) }
            .buttonStyle(.plain).foregroundStyle(.white.opacity(0.9)).help(label).accessibilityLabel(label)
    }
}
