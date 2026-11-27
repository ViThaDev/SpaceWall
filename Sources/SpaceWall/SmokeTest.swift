import AppKit

#if DEBUG

/// Runs only when explicitly invoked with an isolated data folder and generated test fixtures.
@MainActor
enum SmokeTest {
    static func run(model: AppModel, window: NSWindow) async {
        let env = ProcessInfo.processInfo.environment
        guard let fixturePath = env["SPACEWALL_FIXTURE_DIR"], env["SPACEWALL_DATA_DIR"] != nil else {
            print("Smoke tests require SPACEWALL_FIXTURE_DIR and SPACEWALL_DATA_DIR.")
            NSApp.terminate(nil)
            return
        }
        let fixtures = URL(fileURLWithPath: fixturePath)
        var checks: [String: Bool] = [:]
        func record(_ name: String, _ passed: Bool) { checks[name] = passed; print("\(passed ? "PASS" : "FAIL") \(name)") }
        do {
            try await Task.sleep(for: .milliseconds(800))
            capture(window, as: "empty-home", in: fixtures)
            model.page = .importVideo
            try await Task.sleep(for: .milliseconds(400))
            capture(window, as: "import", in: fixtures)
            let names = ["Aurora Drift.mp4", "Portrait.mov", "Orbit.mkv", "Motion.avi", "Nebula.webm", "Solar Tide HEVC.mp4"]
            for name in names {
                let url = fixtures.appendingPathComponent(name)
                guard FileManager.default.fileExists(atPath: url.path) else { record("fixture \(name)", false); continue }
                let before = model.document.wallpapers.count
                await model.importVideos([url])
                record("decode and import \(name)", model.document.wallpapers.count == before + 1)
                if let imported = model.document.wallpapers.first, model.document.wallpapers.count == before + 1 {
                    await model.apply(imported)
                    record("desktop playback \(name)", model.document.activeID == imported.id && model.desktop.allSurfacesPlaying)
                    if name.contains("HEVC") { record("4K metadata", imported.width == 3840 && imported.height == 2160) }
                }
                model.errorMessage = nil
            }
            record("original preserved", FileManager.default.fileExists(atPath: fixtures.appendingPathComponent(names[0]).path))
            record("metadata persisted", try model.repository.load() == model.document)
            if let first = model.document.wallpapers.last {
                model.select(first)
                model.page = .home
                try await Task.sleep(for: .seconds(1))
                capture(window, as: "home", in: fixtures)
                await model.apply(first)
                record("apply desktop", model.document.activeID == first.id && model.desktop.surfaceCount == NSScreen.screens.count)
                record("desktop click-through", NSApp.windows.filter { $0 is DesktopWindow }.allSatisfy { $0.ignoresMouseEvents && !$0.canBecomeKey })

                record("loop after video ends", await isStillPlaying(model: model))
                model.togglePlayback()
                try await Task.sleep(for: .milliseconds(200))
                let reloadedPause = try model.repository.load().manuallyPaused
                record("manual pause persisted", model.document.manuallyPaused && reloadedPause)
                record("manual pause stops playback", !model.desktop.allSurfacesPlaying)
                NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
                try await Task.sleep(for: .milliseconds(150))
                NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
                try await Task.sleep(for: .milliseconds(200))
                record("system wake preserves manual pause", model.document.manuallyPaused && !model.desktop.allSurfacesPlaying)
                model.togglePlayback()
                try await Task.sleep(for: .milliseconds(200))
                record("manual resume restarts playback", model.desktop.allSurfacesPlaying)
                NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
                try await Task.sleep(for: .milliseconds(200))
                record("display sleep suspends playback", model.systemSuspended && !model.desktop.allSurfacesPlaying)
                NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
                try await Task.sleep(for: .milliseconds(200))
                record("display wake resumes playback", !model.systemSuspended && model.desktop.allSurfacesPlaying)
                model.setFit(.fit)
                record("fit setting", try model.repository.load().fit == .fit)
                model.setFit(.fill)
                let corrupt = fixtures.appendingPathComponent("Broken.mp4")
                try Data("this is not a video".utf8).write(to: corrupt)
                let count = model.document.wallpapers.count
                await model.importVideos([corrupt])
                record("reject corrupt import", model.document.wallpapers.count == count && model.errorMessage != nil)
                record("failed import keeps wallpaper", model.document.activeID == first.id && model.desktop.currentURL == model.repository.mediaURL(for: first))
                model.errorMessage = nil
                let saved = model.repository.mediaURL(for: first)
                let hidden = saved.appendingPathExtension("test-backup")
                try FileManager.default.moveItem(at: saved, to: hidden)
                await model.apply(first)
                record("failed apply keeps wallpaper", model.document.activeID == first.id && model.errorMessage != nil && model.desktop.surfaceCount > 0)
                try FileManager.default.moveItem(at: hidden, to: saved)
                model.errorMessage = nil
                window.close()
                record("closing window keeps wallpaper", model.desktop.surfaceCount > 0 && !model.windowVisible)
                try await Task.sleep(for: .milliseconds(150))
                record("closing window hides Dock icon", NSApp.activationPolicy() == .accessory)
                (NSApp.delegate as? AppDelegate)?.showWindow()
                record("reopening restores Dock icon", NSApp.activationPolicy() == .regular && model.windowVisible)
                model.page = .library
                try await Task.sleep(for: .milliseconds(600))
                capture(window, as: "library", in: fixtures)
                window.setContentSize(NSSize(width: 860, height: 600))
                try await Task.sleep(for: .milliseconds(500))
                capture(window, as: "library-compact", in: fixtures)
                await model.stopWallpaper()
                record("stop removes desktop surfaces", model.desktop.surfaceCount == 0 && model.document.activeID == nil)
                await model.delete(first)
                record("delete only local copy", !FileManager.default.fileExists(atPath: saved.path) && FileManager.default.fileExists(atPath: fixtures.appendingPathComponent(names[0]).path))
                record("delete persisted", try model.repository.load() == model.document)
                if let remaining = model.document.wallpapers.first {
                    await model.apply(remaining)
                    model.togglePlayback()
                    record("active wallpaper saved for relaunch", model.document.activeID == remaining.id && model.document.manuallyPaused)
                }
            }
        } catch { print(error); record("test completed without exception", false) }
        let data = try? JSONSerialization.data(withJSONObject: checks, options: [.prettyPrinted, .sortedKeys])
        try? data?.write(to: fixtures.appendingPathComponent("smoke-results.json"))
        model.desktop.stop()
        print("Smoke test finished: \(checks.values.filter { $0 }.count)/\(checks.count) passed")
        NSApp.terminate(nil)
    }

    static func verifyRelaunch(model: AppModel) async {
        guard let directory = ProcessInfo.processInfo.environment["SPACEWALL_FIXTURE_DIR"],
              ProcessInfo.processInfo.environment["SPACEWALL_DATA_DIR"] != nil else { NSApp.terminate(nil); return }
        for _ in 0..<240 {
            if !model.isApplying && model.desktop.surfaceCount > 0 { break }
            try? await Task.sleep(for: .milliseconds(50))
        }
        let checks = [
            "active wallpaper restored on relaunch": model.active != nil && model.desktop.surfaceCount == NSScreen.screens.count,
            "pause restored on relaunch": model.document.manuallyPaused && !model.desktop.allSurfacesPlaying,
            "library restored on relaunch": !model.document.wallpapers.isEmpty && model.errorMessage == nil
        ]
        let data = try? JSONSerialization.data(withJSONObject: checks, options: [.prettyPrinted, .sortedKeys])
        try? data?.write(to: URL(fileURLWithPath: directory).appendingPathComponent("relaunch-results.json"))
        for (name, passed) in checks { print("\(passed ? "PASS" : "FAIL") \(name)") }
        await model.stopWallpaper()
        NSApp.terminate(nil)
    }

    private static func isStillPlaying(model: AppModel) async -> Bool {
        try? await Task.sleep(for: .seconds(9))
        print("Loop check: \(model.desktop.playbackDiagnostics)")
        return model.desktop.allSurfacesPlaying && model.desktop.playbackTimes.allSatisfy { $0 >= 0 && $0 < 4000 } && model.errorMessage == nil
    }

    private static func capture(_ window: NSWindow, as name: String, in directory: URL) {
        guard let view = window.contentView,
              let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: image)
        if let data = image.representation(using: .png, properties: [:]) {
            try? data.write(to: directory.appendingPathComponent("\(name).png"))
        }
    }
}
#endif
