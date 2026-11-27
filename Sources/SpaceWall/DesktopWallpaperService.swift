import AppKit
import VLCKit

final class DesktopWindow: NSWindow {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    // Borderless desktop surfaces must cover the menu-bar strip as well as the
    // visible desktop when the user opts into a transparent system menu bar.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

struct PlaybackPolicy {
    var manuallyPaused = false
    var systemSuspended = false
    var pauseOnFullScreen = false
    var pauseOnVisibleWindow = false
    var windowFullScreen = false
    var windowVisible = false

    var autoPausedByWindow: Bool {
        (pauseOnFullScreen && windowFullScreen) || (pauseOnVisibleWindow && windowVisible)
    }

    var shouldPause: Bool {
        manuallyPaused || systemSuspended || autoPausedByWindow
    }
}

@MainActor
final class DesktopWallpaperService {
    private struct Surface {
        let window: DesktopWindow
        let view: VideoCanvas
        let session: VideoSession
    }
    private var surfaces: [Surface] = []
    private var generation = UUID()
    private(set) var currentURL: URL?
    private var currentFit: WallpaperFit = .fill
    private var policy = PlaybackPolicy()
    private var workspaceObservers: [NSObjectProtocol] = []
    private var distributedObservers: [NSObjectProtocol] = []
    private var screenObserver: NSObjectProtocol?
    private var windowMonitorTimer: Timer?
    private var isSleeping = false
    private var displaysAsleep = false
    private var isLocked = false
    var onFailure: ((String) -> Void)?
    var onSuspensionChanged: ((Bool) -> Void)?
    var onWindowAutoPauseChanged: ((Bool) -> Void)?
    var isSuspended: Bool { policy.systemSuspended }
    var isAutoPausedByWindow: Bool { policy.autoPausedByWindow }
    var surfaceCount: Int { surfaces.count }
    var allSurfacesPlaying: Bool { !surfaces.isEmpty && surfaces.allSatisfy { $0.session.player.isPlaying } }
    var playbackTimes: [Int32] { surfaces.map { $0.session.player.time.intValue } }
    var playbackDiagnostics: String {
        surfaces.map { "state=\($0.session.player.state.rawValue) time=\($0.session.player.time.intValue) playing=\($0.session.player.isPlaying)" }.joined(separator: "; ")
    }

    init() {
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification,
                     NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification] {
            workspaceObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                Task { @MainActor in
                    guard let self else { return }
                    switch note.name {
                    case NSWorkspace.willSleepNotification: self.isSleeping = true
                    case NSWorkspace.didWakeNotification: self.isSleeping = false
                    case NSWorkspace.screensDidSleepNotification: self.displaysAsleep = true
                    default: self.displaysAsleep = false
                    }
                    self.updateSuspension()
                }
            })
        }
        let appEvents: [Notification.Name] = [
            NSWorkspace.didActivateApplicationNotification,
            NSWorkspace.didDeactivateApplicationNotification,
            NSWorkspace.didHideApplicationNotification,
            NSWorkspace.didUnhideApplicationNotification,
            NSWorkspace.didLaunchApplicationNotification,
            NSWorkspace.didTerminateApplicationNotification,
            NSWorkspace.activeSpaceDidChangeNotification
        ]
        for name in appEvents {
            workspaceObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    self.refreshWindowOptimizationState()
                    try? await Task.sleep(for: .milliseconds(220))
                    self.refreshWindowOptimizationState()
                }
            })
        }
        for (name, locked) in [("com.apple.screenIsLocked", true), ("com.apple.screenIsUnlocked", false)] {
            distributedObservers.append(DistributedNotificationCenter.default().addObserver(
                forName: Notification.Name(name), object: nil, queue: .main) { [weak self] _ in
                    Task { @MainActor in self?.isLocked = locked; self?.updateSuspension() }
                })
        }
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    guard let self, let url = self.currentURL else { return }
                    do { try await self.apply(url, fit: self.currentFit) }
                    catch is CancellationError { }
                    catch { self.onFailure?(error.localizedDescription) }
                }
            }
    }

    /// New surfaces decode offscreen before replacing the currently working wallpaper.
    func apply(_ url: URL, fit: WallpaperFit) async throws {
        guard FileManager.default.isReadableFile(atPath: url.path) else {
            throw SpaceWallError.message("The saved video is missing or unreadable. Import it again to use it.")
        }
        let token = UUID()
        generation = token
        var pending: [Surface] = []
        do {
            guard !NSScreen.screens.isEmpty else { throw SpaceWallError.message("No display is available.") }
            for screen in NSScreen.screens {
                let desktopFrame = NSRect(
                    x: screen.frame.minX,
                    y: screen.frame.minY,
                    width: screen.frame.width,
                    height: max(1, screen.frame.height - 1)
                )
                let window = DesktopWindow(contentRect: desktopFrame, styleMask: .borderless, backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 1)
                window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
                window.ignoresMouseEvents = true
                window.hidesOnDeactivate = false
                window.hasShadow = false
                window.backgroundColor = .black
                let view = VideoCanvas(frame: NSRect(origin: .zero, size: desktopFrame.size))
                view.autoresizingMask = [.width, .height]
                window.contentView = view
                // A hidden surface can decode without presenting a black intermediate wallpaper.
                let session = VideoSession()
                session.load(url, into: view, fit: fit)
                pending.append(Surface(window: window, view: view, session: session))
            }
            for surface in pending { try await surface.session.waitForVideo() }
            guard generation == token else { throw CancellationError() }
            let old = surfaces
            surfaces = pending
            currentURL = url
            currentFit = fit
            dispose(old)
            refreshWindowOptimizationState()
            updateWindowMonitorTimer()
            for surface in surfaces {
                surface.session.onFailure = { [weak self] in self?.onFailure?("Wallpaper playback stopped unexpectedly. Try applying the video again.") }
                surface.session.setPaused(policy.shouldPause)
                surface.window.orderFrontRegardless()
            }
        } catch {
            dispose(pending)
            throw error
        }
    }

    func setFit(_ fit: WallpaperFit) {
        currentFit = fit
        for surface in surfaces { surface.view.fit = fit }
    }

    func setManuallyPaused(_ paused: Bool) {
        policy.manuallyPaused = paused
        updatePlayback()
    }

    func setOptimization(pauseOnFullScreen: Bool, pauseOnVisibleWindow: Bool) {
        let previousAutoPause = policy.autoPausedByWindow
        policy.pauseOnFullScreen = pauseOnFullScreen
        policy.pauseOnVisibleWindow = pauseOnVisibleWindow
        refreshWindowOptimizationState()
        updateWindowMonitorTimer()
        if policy.autoPausedByWindow != previousAutoPause {
            onWindowAutoPauseChanged?(policy.autoPausedByWindow)
        }
        updatePlayback()
    }

    func stop() {
        generation = UUID()
        currentURL = nil
        dispose(surfaces)
        surfaces = []
        updateWindowMonitorTimer()
        if policy.windowFullScreen || policy.windowVisible {
            policy.windowFullScreen = false
            policy.windowVisible = false
            onWindowAutoPauseChanged?(false)
        }
    }

    private func updateSuspension() {
        policy.systemSuspended = isSleeping || displaysAsleep || isLocked
        updateWindowMonitorTimer()
        if !policy.systemSuspended {
            refreshWindowOptimizationState()
        }
        updatePlayback()
        onSuspensionChanged?(policy.systemSuspended)
    }

    private func updateWindowMonitorTimer() {
        let shouldMonitor = (policy.pauseOnFullScreen || policy.pauseOnVisibleWindow) && !surfaces.isEmpty && !policy.systemSuspended
        if shouldMonitor {
            guard windowMonitorTimer == nil else { return }
            let timer = Timer.scheduledTimer(withTimeInterval: 0.75, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.refreshWindowOptimizationState() }
            }
            timer.tolerance = 0.15
            windowMonitorTimer = timer
        } else {
            windowMonitorTimer?.invalidate()
            windowMonitorTimer = nil
        }
    }

    private func refreshWindowOptimizationState() {
        let previousAutoPause = policy.autoPausedByWindow
        if !policy.pauseOnFullScreen && !policy.pauseOnVisibleWindow {
            policy.windowFullScreen = false
            policy.windowVisible = false
        } else {
            let detected = Self.detectScreenWindowState()
            policy.windowFullScreen = detected.fullScreen
            policy.windowVisible = detected.visibleWindow
        }
        if policy.autoPausedByWindow != previousAutoPause {
            onWindowAutoPauseChanged?(policy.autoPausedByWindow)
            updatePlayback()
        }
    }

    private static func detectScreenWindowState() -> (fullScreen: Bool, visibleWindow: Bool) {
        guard !NSScreen.screens.isEmpty,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return (false, false)
        }
        var stageManagerOverlays: [CGRect] = []
        for entry in list {
            let owner = entry[kCGWindowOwnerName as String] as? String ?? ""
            let name = entry[kCGWindowName as String] as? String ?? ""
            if owner == "WindowManager", name == "Gesture Blocking Overlay",
               let rawBounds = entry[kCGWindowBounds as String] as? NSDictionary,
               let rect = CGRect(dictionaryRepresentation: rawBounds) {
                stageManagerOverlays.append(rect)
            }
        }
        let mainHeight = NSScreen.screens.first?.frame.height ?? 0
        let screens: [(full: CGRect, visible: CGRect)] = NSScreen.screens.map { screen in
            let full = CGRect(
                x: screen.frame.minX,
                y: mainHeight - screen.frame.maxY,
                width: screen.frame.width,
                height: screen.frame.height
            )
            let visible = CGRect(
                x: screen.visibleFrame.minX,
                y: mainHeight - screen.visibleFrame.maxY,
                width: screen.visibleFrame.width,
                height: screen.visibleFrame.height
            )
            return (full, visible)
        }
        let selfPID = ProcessInfo.processInfo.processIdentifier
        var hasFullScreen = false
        var hasVisible = false
        for entry in list {
            guard (entry[kCGWindowLayer as String] as? Int) == 0,
                  (entry[kCGWindowAlpha as String] as? Double ?? 1.0) > 0.01,
                  (entry[kCGWindowIsOnscreen as String] as? Bool ?? true),
                  let pid = entry[kCGWindowOwnerPID as String] as? pid_t,
                  NSRunningApplication(processIdentifier: pid)?.activationPolicy == .regular,
                  let rawBounds = entry[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: rawBounds),
                  rect.width >= 200, rect.height >= 140 else { continue }
            let isStageStripThumbnail = stageManagerOverlays.contains { overlay in
                abs(overlay.minX - rect.minX) <= 4 &&
                abs(overlay.minY - rect.minY) <= 4 &&
                abs(overlay.width - rect.width) <= 4 &&
                abs(overlay.height - rect.height) <= 4
            }
            guard !isStageStripThumbnail else { continue }
            let coversFullScreen = screens.contains { screen in
                let visInter = rect.intersection(screen.visible)
                let fullInter = rect.intersection(screen.full)
                return (visInter.width >= screen.visible.width * 0.94 && visInter.height >= screen.visible.height * 0.90) ||
                       (fullInter.width >= screen.full.width * 0.94 && fullInter.height >= screen.full.height * 0.90)
            }
            if coversFullScreen {
                hasFullScreen = true
                hasVisible = true
                break
            }
            if pid != selfPID {
                let onAnyScreen = screens.contains { screen in
                    let inter = rect.intersection(screen.visible)
                    return inter.width >= 200 && inter.height >= 140
                }
                if onAnyScreen {
                    hasVisible = true
                }
            }
        }
        return (hasFullScreen, hasVisible)
    }

    private func updatePlayback() { for surface in surfaces { surface.session.setPaused(policy.shouldPause) } }
    private func dispose(_ items: [Surface]) {
        for item in items { item.window.orderOut(nil); item.session.stop(); item.window.close() }
    }
}
