import AppKit
import Darwin

@MainActor
final class LockScreenRendererRefresher {
    private(set) var isLocked = false
    var installationActive = false
    var onError: ((String) -> Void)?
    private var pendingFullRefresh = false
    private var observers: [NSObjectProtocol] = []
    private let performRefresh: (Bool) throws -> Void
    private let observeSystem: Bool
    private struct LockedDuringRefresh: Error {}

    init(observeSystem: Bool = true, initiallyLocked: Bool = false, refreshAction: ((Bool) throws -> Void)? = nil) {
        performRefresh = refreshAction ?? Self.refreshUserProcesses
        self.observeSystem = observeSystem
        isLocked = initiallyLocked
        guard observeSystem else { return }
        isLocked = (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool ?? false
        for (name, locked) in [("com.apple.screenIsLocked", true), ("com.apple.screenIsUnlocked", false)] {
            observers.append(DistributedNotificationCenter.default().addObserver(
                forName: Notification.Name(name), object: nil, queue: .main) { [weak self] _ in
                    Task { @MainActor in
                        guard let self else { return }
                        self.screenLockChanged(locked)
                    }
                })
        }
    }

    func refresh(full: Bool = true) throws {
        if observeSystem { isLocked = Self.sessionIsLocked }
        pendingFullRefresh = pendingFullRefresh || full
        guard !isLocked else { return }
        do { try performRefresh(pendingFullRefresh) }
        catch is LockedDuringRefresh { isLocked = true; return }
        pendingFullRefresh = false
    }

    func screenLockChanged(_ locked: Bool) {
        isLocked = locked
        if !locked && (installationActive || pendingFullRefresh) {
            // On macOS 27 the agent can keep a dead XPC connection when only
            // its aerial extension is restarted. Refresh them together there.
            let restartAgent = ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27
            do { try refresh(full: pendingFullRefresh || restartAgent) }
            catch { onError?(error.localizedDescription) }
        }
    }

    private static func refreshUserProcesses(full: Bool) throws {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/ps")
        process.arguments = ["-u", String(getuid()), "-o", "pid=,comm="]
        process.standardOutput = pipe
        process.standardError = Pipe()
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw SpaceWallError.message("The video is saved, but macOS's wallpaper renderer could not be refreshed. Try Restore or reopen SpaceWall.")
        }
        let renderer = "/System/Library/ExtensionKit/Extensions/WallpaperAerialsExtension.appex/Contents/MacOS/WallpaperAerialsExtension"
        let agent = "/System/Library/CoreServices/WallpaperAgent.app/Contents/MacOS/WallpaperAgent"
        let allowed = full ? [renderer, agent] : [renderer]
        for target in allowed {
            for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
                let fields = line.split(maxSplits: 1, whereSeparator: { $0.isWhitespace })
                guard fields.count == 2, String(fields[1]).trimmingCharacters(in: .whitespaces) == target,
                      let pid = Int32(fields[0]), pid > 1 else { continue }
                guard !sessionIsLocked else { throw LockedDuringRefresh() }
                if kill(pid, SIGTERM) != 0 && errno != ESRCH {
                    throw SpaceWallError.message("macOS could not refresh its wallpaper renderer. Your recovery backup is available in SpaceWall's library.")
                }
            }
        }
    }

    private static var sessionIsLocked: Bool {
        (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool ?? false
    }

    static func openWallpaperSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Wallpaper-Settings.extension") { NSWorkspace.shared.open(url) }
    }
}

@MainActor
final class LockScreenService: ObservableObject {
    @Published private(set) var status = "Off · your desktop works independently"
    @Published private(set) var lastError: String?
    @Published private(set) var isBusy = false
    @Published private(set) var hasInstallation = false
    let store: LockScreenInstallationStore
    private let preparer: LockScreenVideoPreparer
    private let refresher: LockScreenRendererRefresher
    private let refreshSystem: Bool
    private var work: Task<Void, Error>?
    private var restoration: Task<Void, Error>?
    private var operation = UUID()
    private var rendererNeedsRefresh = false
    private var lastRefreshTime: ContinuousClock.Instant?
    var supported: Bool { ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 26 }
    var needsRecovery: Bool { hasInstallation || FileManager.default.fileExists(atPath: store.recordURL.path) }
    var recoveryDirectory: URL { store.root }

    init(libraryRoot: URL, wallpaperRoot: URL = AerialTargetResolver.systemRoot, refreshSystem: Bool = true) {
        let root = libraryRoot.appendingPathComponent("LockScreen", isDirectory: true)
        store = LockScreenInstallationStore(root: root, resolver: AerialTargetResolver(wallpaperRoot: wallpaperRoot))
        var duration = 300.0
        #if DEBUG
        if wallpaperRoot.path.hasPrefix(libraryRoot.path + "/"),
           let value = ProcessInfo.processInfo.environment["SPACEWALL_LOCK_TEST_DURATION"].flatMap(Double.init),
           value >= 2 { duration = value }
        #endif
        preparer = LockScreenVideoPreparer(directory: root.appendingPathComponent("Prepared", isDirectory: true), minimumDuration: duration)
        self.refreshSystem = refreshSystem
        refresher = LockScreenRendererRefresher(observeSystem: refreshSystem)
        refresher.onError = { [weak self] message in self?.lastError = message }
    }

    func recover(enabled: Bool, hasDesktop: Bool) async {
        isBusy = true
        defer { isBusy = false }
        do {
            let store = self.store
            let record = try await Task.detached { try store.recover() }.value
            hasInstallation = record?.phase == .installed
            refresher.installationActive = hasInstallation
            if hasInstallation && (!enabled || !hasDesktop) {
                try await restoreFiles()
            }
            if enabled { status = hasInstallation ? "Prepared · test with Lock Screen" : "Ready when you apply a compatible wallpaper" }
        } catch { lastError = error.localizedDescription; status = "Recovery needs attention"; hasInstallation = true }
    }

    func apply(source: URL, wallpaperID: UUID) async {
        guard supported else { lastError = "Live lock screen requires macOS 26 or later."; return }
        let token = UUID()
        operation = token
        let previous = work
        previous?.cancel()
        if let previous { _ = try? await previous.value }
        if let restoration { _ = try? await restoration.value }
        guard operation == token else { return }
        isBusy = true
        lastError = nil
        let job = Task { [self] in
            let store = self.store
            _ = try await Task.detached { try store.recover() }.value
            _ = try await Task.detached { try store.resolver.selectedAssetID() }.value
            if refreshSystem && preparer.minimumDuration > 10 && !preparer.hasCached(wallpaperID: wallpaperID) {
                var quickPreparer = preparer
                quickPreparer.minimumDuration = 2
                if let quick = try? await quickPreparer.prepare(source: source, wallpaperID: wallpaperID, progress: { _ in }) {
                    try Task.checkCancellation()
                    _ = try? await Task.detached { try store.install(prepared: quick, wallpaperID: wallpaperID) }.value
                    hasInstallation = true
                    refresher.installationActive = true
                    try? await performPacedRefresh()
                }
            }
            let prepared = try await preparer.prepare(source: source, wallpaperID: wallpaperID) { [weak self] message in
                Task { @MainActor in if self?.operation == token { self?.status = message } }
            }
            try Task.checkCancellation()
            status = "Preserving the previous video and installing…"
            _ = try await Task.detached { try store.install(prepared: prepared, wallpaperID: wallpaperID) }.value
            hasInstallation = true
            refresher.installationActive = true
            try Task.checkCancellation()
            if refreshSystem {
                rendererNeedsRefresh = true
                try await performPacedRefresh()
                rendererNeedsRefresh = false
            }
            status = refresher.isLocked ? "Prepared · refresh pending until unlock" : "Prepared · test with Lock Screen"
        }
        work = job
        do { try await job.value }
        catch is CancellationError {
            if operation == token { status = "Preparation cancelled" }
        }
        catch {
            if operation == token { lastError = error.localizedDescription; status = "Desktop applied · lock screen needs attention" }
        }
        if operation == token { work = nil; isBusy = false }
    }

    private func performPacedRefresh() async throws {
        if let lastRefreshTime {
            let elapsed = ContinuousClock.now - lastRefreshTime
            let minimumInterval = Duration.milliseconds(650)
            if elapsed < minimumInterval {
                try await Task.sleep(for: minimumInterval - elapsed)
            }
        }
        try Task.checkCancellation()
        store.touchInstalledTarget()
        try refresher.refresh()
        lastRefreshTime = ContinuousClock.now
    }

    func restore() async throws {
        if let restoration { try await restoration.value; return }
        operation = UUID()
        let pending = work
        pending?.cancel()
        let task = Task { [self] in
            if let pending { _ = try? await pending.value }
            work = nil
            isBusy = true
            defer { isBusy = false }
            status = "Restoring the previous lock-screen video…"
            do {
                try await restoreFiles()
                lastError = nil
                status = "Previous lock-screen video restored"
            } catch {
                lastError = error.localizedDescription
                status = "Restore needs attention · backup preserved"
                throw error
            }
        }
        restoration = task
        defer { restoration = nil }
        try await task.value
    }

    func waitForWallpaper() { status = "Apply a compatible desktop wallpaper to prepare the lock screen" }

    private func restoreFiles() async throws {
        let store = self.store
        let record = try await Task.detached { try store.read() }.value
        guard let record else { hasInstallation = false; refresher.installationActive = false; return }
        try await Task.detached { try store.restore() }.value
        hasInstallation = false
        refresher.installationActive = false
        if refreshSystem && (record.phase != .restored || rendererNeedsRefresh) {
            rendererNeedsRefresh = true
            try refresher.refresh()
            rendererNeedsRefresh = false
        }
    }
}
