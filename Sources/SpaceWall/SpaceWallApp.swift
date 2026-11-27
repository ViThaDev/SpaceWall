import AppKit
import SwiftUI
import Combine

@main
enum SpaceWallMain {
    @MainActor static func main() {
        let application = NSApplication.shared
        let delegate = AppDelegate()
        application.delegate = delegate
        application.setActivationPolicy(.regular)
        withExtendedLifetime(delegate) { application.run() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var model: AppModel!
    private var mainWindow: NSWindow!
    private var statusItem: NSStatusItem!
    private var subscriptions: Set<AnyCancellable> = []
    private var pendingOpenURLs: [URL] = []
    private var terminationPending = false
    private var terminationReady = false
    private var explicitQuitRequested = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        if (ProcessInfo.processInfo.arguments.contains("--lock-screen-smoke-test") ||
            ProcessInfo.processInfo.arguments.contains("--full-preparation-check")),
           ProcessInfo.processInfo.environment["SPACEWALL_DATA_DIR"] != nil {
            let repository = LibraryRepository.applicationDefault
            let root = repository.root.appendingPathComponent("FakeSystemWallpaper").resolvingSymlinksInPath()
            model = AppModel(repository: repository,
                lockScreen: LockScreenService(libraryRoot: repository.root, wallpaperRoot: root, refreshSystem: false))
        } else { model = AppModel() }
        #else
        model = AppModel()
        #endif
        configureStatusItem()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1140, height: 790),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = "SpaceWall"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 860, height: 640)
        window.backgroundColor = NSColor(red: 0.055, green: 0.065, blue: 0.085, alpha: 1)
        window.contentView = NSHostingView(rootView: SpaceWallView(model: model))
        window.delegate = self
        if ProcessInfo.processInfo.environment["SPACEWALL_DATA_DIR"] == nil {
            window.setFrameAutosaveName("SpaceWallMainWindow")
            if !window.setFrameUsingName("SpaceWallMainWindow") { window.center() }
        } else { window.center() }
        mainWindow = window
        configureMainMenu()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        model.$document.sink { [weak self] _ in DispatchQueue.main.async { self?.refreshStatusMenu() } }.store(in: &subscriptions)
        model.$isApplying.sink { [weak self] _ in DispatchQueue.main.async { self?.refreshStatusMenu() } }.store(in: &subscriptions)
        Task {
            await model.restorePlayback()
            if !pendingOpenURLs.isEmpty {
                let urls = pendingOpenURLs
                pendingOpenURLs = []
                await model.importVideos(urls)
            }
        }
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--smoke-test") {
            Task { await SmokeTest.run(model: model, window: window) }
        }
        if ProcessInfo.processInfo.arguments.contains("--restore-smoke-test") {
            Task { await SmokeTest.verifyRelaunch(model: model) }
        }
        if ProcessInfo.processInfo.arguments.contains("--lock-screen-smoke-test") {
            Task { await LockScreenSmokeTest.run(model: model, window: window) }
        }
        if ProcessInfo.processInfo.arguments.contains("--full-preparation-check") {
            Task { await LockScreenSmokeTest.runFullPreparation(model: model) }
        }
        #endif
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { showWindow(); return true }
    func applicationWillTerminate(_ notification: Notification) {
        model?.desktop.stop()
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard model != nil else { return .terminateNow }
        if terminationReady { return .terminateNow }
        if !explicitQuitRequested,
           ProcessInfo.processInfo.environment["SPACEWALL_DATA_DIR"] == nil,
           mainWindow != nil,
           (mainWindow.isVisible || NSApp.activationPolicy() == .regular) {
            hideToBackground()
            return .terminateCancel
        }
        guard !terminationPending else { return .terminateCancel }
        terminationPending = true
        Task {
            let restored = await model.prepareToQuit()
            terminationPending = false
            if restored {
                terminationReady = true
                DispatchQueue.main.async { NSApp.terminate(nil) }
            } else {
                explicitQuitRequested = false
                showWindow()
            }
        }
        // Let the current main-actor task return before restoration runs.
        // AppKit's terminateLater nested loop can otherwise block that task.
        return .terminateCancel
    }
    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        guard model != nil else { return nil }
        let menu = NSMenu()
        menu.addItem(item("Run in Background", action: #selector(hideToBackground)))
        let toggle = item(model.document.manuallyPaused ? "Resume Desktop" : "Pause Desktop", action: #selector(togglePlayback))
        toggle.isEnabled = model.active != nil && !model.isApplying
        menu.addItem(toggle)
        let stop = item("Stop Wallpaper", action: #selector(stopWallpaper))
        stop.isEnabled = model.active != nil && !model.isApplying
        menu.addItem(stop)
        menu.autoenablesItems = false
        return menu
    }
    func application(_ application: NSApplication, open urls: [URL]) {
        guard model != nil, mainWindow != nil else { pendingOpenURLs.append(contentsOf: urls); return }
        showWindow()
        Task {
            while model.isBusy { try? await Task.sleep(for: .milliseconds(100)) }
            await model.importVideos(urls)
        }
    }
    func windowWillClose(_ notification: Notification) {
        model.windowVisible = false
        // Closing the UI turns SpaceWall into a status-item app. Playback stays alive.
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.mainWindow.isVisible else { return }
            NSApp.setActivationPolicy(.accessory)
        }
    }
    func windowDidMiniaturize(_ notification: Notification) { model.windowVisible = false }
    func windowDidDeminiaturize(_ notification: Notification) { model.windowVisible = true }
    func windowDidBecomeKey(_ notification: Notification) { model.windowVisible = true }
    func windowDidChangeOcclusionState(_ notification: Notification) {
        model.previewWindowExposed = mainWindow.occlusionState.contains(.visible)
    }
    func applicationDidBecomeActive(_ notification: Notification) { model?.applicationActive = true }
    func applicationDidResignActive(_ notification: Notification) { model?.applicationActive = false }

    @objc func showWindow() {
        guard mainWindow != nil else { return }
        NSApp.setActivationPolicy(.regular)
        model.windowVisible = true
        mainWindow.deminiaturize(nil)
        mainWindow.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
    @objc func hideToBackground() {
        guard mainWindow != nil else { return }
        model?.showingSettings = false
        if let sheet = mainWindow.attachedSheet {
            mainWindow.endSheet(sheet)
            sheet.orderOut(nil)
        }
        model?.windowVisible = false
        mainWindow.close()
        NSApp.setActivationPolicy(.accessory)
    }
    @objc private func importVideo() { showWindow(); model.page = .importVideo; model.chooseVideos() }
    @objc private func togglePlayback() { model.togglePlayback() }
    @objc private func stopWallpaper() { Task { await model.stopWallpaper() } }
    @objc private func showSettings() { showWindow(); model.showingSettings = true }
    @objc func quit() {
        explicitQuitRequested = true
        model.showingSettings = false
        if let sheet = mainWindow.attachedSheet {
            mainWindow.endSheet(sheet)
            sheet.orderOut(nil)
        }
        DispatchQueue.main.async { NSApp.terminate(nil) }
    }

    private func configureMainMenu() {
        let menu = NSMenu()
        let application = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(item("About SpaceWall", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), target: NSApp))
        appMenu.addItem(.separator())
        appMenu.addItem(item("Settings…", action: #selector(showSettings), key: ","))
        appMenu.addItem(.separator())
        appMenu.addItem(item("Hide SpaceWall", action: #selector(NSApplication.hide(_:)), target: NSApp, key: "h"))
        appMenu.addItem(item("Run in Background", action: #selector(hideToBackground), key: "q"))
        application.submenu = appMenu
        menu.addItem(application)
        let file = NSMenuItem(title: "File", action: nil, keyEquivalent: "")
        let fileMenu = NSMenu(title: "File")
        fileMenu.addItem(item("Import Videos…", action: #selector(importVideo), key: "o"))
        fileMenu.addItem(item("Close Window", action: #selector(NSWindow.performClose(_:)), target: mainWindow, key: "w"))
        file.submenu = fileMenu
        menu.addItem(file)
        let edit = NSMenuItem(title: "Edit", action: nil, keyEquivalent: "")
        let editMenu = NSMenu(title: "Edit")
        for (title, selector, key) in [("Copy", #selector(NSText.copy(_:)), "c"), ("Paste", #selector(NSText.paste(_:)), "v"), ("Select All", #selector(NSText.selectAll(_:)), "a")] {
            editMenu.addItem(NSMenuItem(title: title, action: selector, keyEquivalent: key))
        }
        edit.submenu = editMenu
        menu.addItem(edit)
        NSApp.mainMenu = menu
    }

    private func configureStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "sparkle", accessibilityDescription: "SpaceWall")
        statusItem.button?.toolTip = "SpaceWall"
        refreshStatusMenu()
    }
    private func refreshStatusMenu() {
        let menu = NSMenu()
        menu.addItem(item("Open SpaceWall", action: #selector(showWindow)))
        menu.addItem(item("Import Videos…", action: #selector(importVideo)))
        menu.addItem(.separator())
        let active = NSMenuItem(title: model.active?.title ?? "No active wallpaper", action: nil, keyEquivalent: "")
        active.isEnabled = false
        menu.addItem(active)
        let toggle = item(model.document.manuallyPaused ? "Resume Desktop" : "Pause Desktop", action: #selector(togglePlayback))
        toggle.isEnabled = model.active != nil && !model.isApplying
        menu.addItem(toggle)
        let stop = item("Stop Wallpaper", action: #selector(stopWallpaper))
        stop.isEnabled = model.active != nil && !model.isApplying
        menu.addItem(stop)
        menu.addItem(.separator())
        menu.addItem(item("Quit SpaceWall", action: #selector(quit)))
        menu.autoenablesItems = false
        statusItem.menu = menu
    }
    private func item(_ title: String, action: Selector, target: AnyObject? = nil, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = target ?? self
        return item
    }
}
