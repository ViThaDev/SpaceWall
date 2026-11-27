import AppKit
import Combine
import UniformTypeIdentifiers

enum AppPage { case home, library, importVideo }

@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var document = LibraryDocument()
    @Published var page: AppPage = .home
    @Published var errorMessage: String?
    @Published private(set) var importProgress: String?
    @Published private(set) var isApplying = false
    @Published var windowVisible = true
    @Published var previewWindowExposed = true
    @Published var applicationActive = true
    @Published var previewPaused = false
    @Published private(set) var systemSuspended = false
    @Published private(set) var autoPausedByWindow = false
    @Published var showingSettings = false
    @Published var pendingDeletion: Wallpaper?
    @Published private(set) var isStopping = false
    private(set) var isQuitting = false

    let repository: LibraryRepository
    let desktop = DesktopWallpaperService()
    let lockScreen: LockScreenService
    private let inspector = MediaInspector()
    private var libraryAvailable = true
    private var lockScreenObservation: AnyCancellable?
    var selected: Wallpaper? { document.wallpapers.first { $0.id == document.selectedID } ?? document.wallpapers.first }
    var active: Wallpaper? { document.wallpapers.first { $0.id == document.activeID } }
    var isImporting: Bool { importProgress != nil }
    var isDesktopBusy: Bool { isImporting || isApplying || isStopping || isQuitting }
    var isBusy: Bool { isImporting || isApplying || isStopping || lockScreen.isBusy || isQuitting }
    var lockScreenEnabled: Bool {
        document.lockScreen?.enabled ?? (ProcessInfo.processInfo.environment["SPACEWALL_DATA_DIR"] == nil)
    }
    var pauseOnFullScreen: Bool { document.optimization?.pauseOnFullScreen == true }
    var pauseOnVisibleWindow: Bool { document.optimization?.pauseOnVisibleWindow == true }
    var shouldShowLivePreview: Bool { windowVisible && previewWindowExposed && applicationActive && !systemSuspended }
    var wallpaperStatus: String {
        guard active != nil else { return "Ready when you are" }
        if systemSuspended { return "Paused while your display rests" }
        if document.manuallyPaused { return "Wallpaper paused" }
        if autoPausedByWindow { return "Paused to save battery" }
        return "Live on your desktop"
    }

    init(repository: LibraryRepository = .applicationDefault, lockScreen: LockScreenService? = nil) {
        self.repository = repository
        self.lockScreen = lockScreen ?? LockScreenService(libraryRoot: repository.root)
        do { document = try repository.load() }
        catch {
            libraryAvailable = false
            errorMessage = "Your library could not be opened. \(error.localizedDescription)"
        }
        desktop.setManuallyPaused(document.manuallyPaused)
        desktop.setOptimization(pauseOnFullScreen: pauseOnFullScreen, pauseOnVisibleWindow: pauseOnVisibleWindow)
        desktop.onFailure = { [weak self] message in self?.errorMessage = message }
        desktop.onSuspensionChanged = { [weak self] suspended in self?.systemSuspended = suspended }
        desktop.onWindowAutoPauseChanged = { [weak self] autoPaused in self?.autoPausedByWindow = autoPaused }
        autoPausedByWindow = desktop.isAutoPausedByWindow
        lockScreenObservation = self.lockScreen.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }
    }

    func restorePlayback() async {
        await lockScreen.recover(enabled: lockScreenEnabled, hasDesktop: active != nil)
        guard let active else { return }
        isApplying = true
        defer { isApplying = false }
        do {
            try await desktop.apply(repository.mediaURL(for: active), fit: document.fit)
            isApplying = false
            if lockScreenEnabled && !isQuitting { await lockScreen.apply(source: repository.mediaURL(for: active), wallpaperID: active.id) }
        }
        catch {
            var next = document
            next.activeID = nil
            next.manuallyPaused = false
            _ = commit(next)
            errorMessage = error.localizedDescription
        }
    }

    func select(_ wallpaper: Wallpaper) {
        var next = document
        next.selectedID = wallpaper.id
        if commit(next) { previewPaused = false }
    }

    func setFit(_ fit: WallpaperFit) {
        var next = document
        next.fit = fit
        if commit(next) { desktop.setFit(fit) }
    }

    func setPauseOnFullScreen(_ enabled: Bool) {
        var next = document
        var opt = next.optimization ?? PlaybackOptimizationPreferences()
        opt.pauseOnFullScreen = enabled
        next.optimization = opt
        if commit(next) {
            desktop.setOptimization(pauseOnFullScreen: opt.pauseOnFullScreen, pauseOnVisibleWindow: opt.pauseOnVisibleWindow)
        }
    }

    func setPauseOnVisibleWindow(_ enabled: Bool) {
        var next = document
        var opt = next.optimization ?? PlaybackOptimizationPreferences()
        opt.pauseOnVisibleWindow = enabled
        next.optimization = opt
        if commit(next) {
            desktop.setOptimization(pauseOnFullScreen: opt.pauseOnFullScreen, pauseOnVisibleWindow: opt.pauseOnVisibleWindow)
        }
    }

    func togglePlayback() {
        guard active != nil else { return }
        var next = document
        next.manuallyPaused.toggle()
        if commit(next) { desktop.setManuallyPaused(next.manuallyPaused) }
    }

    @discardableResult
    func stopWallpaper() async -> Bool {
        guard !isApplying, !isStopping, !isQuitting else { return false }
        isStopping = true
        defer { isStopping = false }
        do { try await lockScreen.restore() }
        catch { errorMessage = error.localizedDescription; showingSettings = true; return false }
        var next = document
        next.activeID = nil
        next.manuallyPaused = false
        if commit(next) {
            desktop.stop(); desktop.setManuallyPaused(false)
            return true
        }
        return false
    }

    func setLockScreenEnabled(_ enabled: Bool) async {
        guard !isQuitting, !isStopping else { return }
        if !enabled {
            do { try await lockScreen.restore() }
            catch { errorMessage = error.localizedDescription; return }
        }
        var next = document
        next.lockScreen = LockScreenPreferences(enabled: enabled)
        guard commit(next) else { return }
        if enabled, let active, !isApplying, !lockScreen.isBusy {
            await lockScreen.apply(source: repository.mediaURL(for: active), wallpaperID: active.id)
        } else if enabled && active == nil { lockScreen.waitForWallpaper() }
    }

    /// Persist an enabled switch immediately. A SwiftUI binding that only starts
    /// an async task can briefly read its old value and send a second toggle.
    func requestLockScreenEnabled(_ enabled: Bool) {
        guard !isQuitting, !isStopping, !lockScreen.isBusy else { return }
        if enabled {
            var next = document
            next.lockScreen = LockScreenPreferences(enabled: true)
            guard commit(next) else { return }
            if let active {
                Task { await lockScreen.apply(source: repository.mediaURL(for: active), wallpaperID: active.id) }
            } else { lockScreen.waitForWallpaper() }
        } else {
            Task { await setLockScreenEnabled(false) }
        }
    }

    func prepareToQuit() async -> Bool {
        isQuitting = true
        do { try await lockScreen.restore(); desktop.stop(); return true }
        catch {
            isQuitting = false
            errorMessage = "SpaceWall is still open because the previous lock-screen video could not be restored. \(error.localizedDescription)"
            showingSettings = true
            return false
        }
    }

    func apply(_ wallpaper: Wallpaper) async {
        guard !isDesktopBusy, libraryAvailable else { return }
        isApplying = true
        defer { isApplying = false }
        let previous = document
        do {
            try await desktop.apply(repository.mediaURL(for: wallpaper), fit: document.fit)
            guard !isQuitting else { desktop.stop(); return }
            var next = document
            next.activeID = wallpaper.id
            next.selectedID = wallpaper.id
            next.manuallyPaused = false
            do { try repository.save(next) }
            catch {
                if let old = previous.wallpapers.first(where: { $0.id == previous.activeID }) {
                    try? await desktop.apply(repository.mediaURL(for: old), fit: previous.fit)
                    desktop.setManuallyPaused(previous.manuallyPaused)
                } else { desktop.stop() }
                throw error
            }
            document = next
            desktop.setManuallyPaused(false)
            isApplying = false
            if lockScreenEnabled && !isQuitting {
                await lockScreen.apply(source: repository.mediaURL(for: wallpaper), wallpaperID: wallpaper.id)
            }
        } catch is CancellationError {
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func chooseVideos() {
        guard !isBusy else { return }
        let panel = NSOpenPanel()
        panel.title = "Import videos"
        panel.prompt = "Import"
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.movie, .video] + ["mkv", "avi", "webm", "wmv", "flv", "m4v"].compactMap { UTType(filenameExtension: $0) }
        panel.allowsOtherFileTypes = true
        panel.begin { [weak self] response in
            guard response == .OK else { return }
            Task { @MainActor in await self?.importVideos(panel.urls) }
        }
    }

    func importVideos(_ urls: [URL]) async {
        guard !isBusy, !urls.isEmpty else { return }
        guard libraryAvailable else {
            errorMessage = "Your library could not be opened. Check the library file and reopen SpaceWall before importing."
            return
        }
        importProgress = "Preparing your videos…"
        defer { importProgress = nil }
        var failures: [String] = []
        var firstImported: Wallpaper?
        for (index, source) in urls.enumerated() {
            let id = UUID()
            var staged: URL?
            let access = source.startAccessingSecurityScopedResource()
            defer { if access { source.stopAccessingSecurityScopedResource() } }
            do {
                importProgress = "Importing \(index + 1) of \(urls.count) · \(source.lastPathComponent)"
                let repository = self.repository
                let copied = try await Task.detached(priority: .userInitiated) {
                    try repository.stageCopy(from: source, id: id)
                }.value
                staged = copied
                let info = try await inspector.inspect(copied)
                let thumbnail = try repository.storeThumbnail(info.thumbnail, id: id)
                let attributes = try FileManager.default.attributesOfItem(atPath: copied.path)
                let wallpaper = Wallpaper(id: id, title: source.deletingPathExtension().lastPathComponent,
                    originalFilename: source.lastPathComponent, mediaFilename: copied.lastPathComponent,
                    thumbnailFilename: thumbnail, width: info.width, height: info.height, duration: info.duration,
                    byteCount: (attributes[.size] as? NSNumber)?.int64Value ?? 0, importedAt: Date())
                var next = document
                next.wallpapers.insert(wallpaper, at: 0)
                if firstImported == nil { next.selectedID = wallpaper.id }
                try repository.save(next)
                document = next
                if firstImported == nil { firstImported = wallpaper }
            } catch {
                repository.discardStaged(id: id, mediaURL: staged)
                failures.append("\(source.lastPathComponent): \(error.localizedDescription)")
            }
        }
        if firstImported != nil { previewPaused = false; page = .home }
        if !failures.isEmpty { errorMessage = failures.joined(separator: "\n\n") }
    }

    func delete(_ wallpaper: Wallpaper) async {
        guard !isBusy else { return }
        if document.activeID == wallpaper.id, !(await stopWallpaper()) { return }
        var next = document
        next.wallpapers.removeAll { $0.id == wallpaper.id }
        if next.selectedID == wallpaper.id { next.selectedID = next.wallpapers.first?.id }
        if next.activeID == wallpaper.id { next.activeID = nil; next.manuallyPaused = false }
        guard commit(next) else { return }
        if document.activeID == nil { desktop.stop() }
        do { try repository.removeFiles(for: wallpaper) }
        catch { errorMessage = "The video was removed from your library, but some copied files could not be deleted. \(error.localizedDescription)" }
    }

    @discardableResult
    private func commit(_ next: LibraryDocument) -> Bool {
        guard libraryAvailable else {
            errorMessage = "The library is unavailable. Reopen SpaceWall after fixing the library file."
            return false
        }
        do { try repository.save(next); document = next; return true }
        catch { errorMessage = "Your change could not be saved. \(error.localizedDescription)"; return false }
    }
}
