import AppKit
import AVFoundation

#if DEBUG
@MainActor
enum LockScreenSmokeTest {
    static func runFullPreparation(model: AppModel) async {
        guard let fixturePath = ProcessInfo.processInfo.environment["SPACEWALL_FIXTURE_DIR"],
              ProcessInfo.processInfo.environment["SPACEWALL_DATA_DIR"] != nil else {
            NSApp.terminate(nil); return
        }
        let source = URL(fileURLWithPath: fixturePath).appendingPathComponent("Aurora Drift.mp4")
        let preparer = LockScreenVideoPreparer(
            directory: model.repository.root.appendingPathComponent("LockScreen/Prepared"))
        let result = model.repository.root.appendingPathComponent("full-preparation-result.json")
        do {
            let sourceDigest = try FileDigest.sha256(source)
            let start = Date()
            let output = try await preparer.prepare(source: source, wallpaperID: UUID()) { print($0) }
            try await preparer.validate(output)
            let duration = try await AVURLAsset(url: output).load(.duration).seconds
            let groupsPresent = try TemporalVideoEncoder.hasTemporalGroups(output)
            let sourceUnchanged = try FileDigest.sha256(source) == sourceDigest
            let bytes = try output.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            let details: [String: Any] = [
                "passed": duration >= 299.9 && groupsPresent && sourceUnchanged,
                "duration": duration, "secondsToPrepare": Date().timeIntervalSince(start),
                "bytes": bytes
            ]
            try JSONSerialization.data(withJSONObject: details, options: [.prettyPrinted, .sortedKeys])
                .write(to: result)
            print("Full preparation check: \(details)")
        } catch {
            try? JSONSerialization.data(withJSONObject: ["passed": false, "error": error.localizedDescription])
                .write(to: result)
            print("Full preparation failed: \(error.localizedDescription)")
        }
        NSApp.terminate(nil)
    }

    static func run(model: AppModel, window: NSWindow) async {
        guard let path = ProcessInfo.processInfo.environment["SPACEWALL_FIXTURE_DIR"],
              ProcessInfo.processInfo.environment["SPACEWALL_DATA_DIR"] != nil else { NSApp.terminate(nil); return }
        let fixtures = URL(fileURLWithPath: path)
        let root = model.repository.root
        let fakeSystem = model.lockScreen.store.resolver.wallpaperRoot
        guard fakeSystem.path.hasPrefix(root.path + "/") else { fatalError("Lock-screen smoke test requires an isolated wallpaper root") }
        var checks: [String: Bool] = [:]
        func record(_ name: String, _ passed: Bool) { checks[name] = passed; print("\(passed ? "PASS" : "FAIL") \(name)") }
        do {
            let assetID = UUID().uuidString
            let resolver = model.lockScreen.store.resolver
            try FileManager.default.createDirectory(at: resolver.videoDirectory, withIntermediateDirectories: true)
            let target = resolver.videoDirectory.appendingPathComponent(assetID + ".mov")
            let source = fixtures.appendingPathComponent("Aurora Drift.mp4")
            try FileManager.default.copyItem(at: source, to: target)
            let originalChecksum = try FileDigest.sha256(target)
            let config = try PropertyListSerialization.data(fromPropertyList: ["assetID": assetID], format: .binary, options: 0)
            let index: [String: Any] = ["AllSpacesAndDisplays": ["Type": "linked", "Linked": ["Content": ["Choices": [["Provider": "com.apple.wallpaper.choice.aerials", "Configuration": config]]]]]]
            let directory = fakeSystem.appendingPathComponent("Store")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try PropertyListSerialization.data(fromPropertyList: index, format: .binary, options: 0).write(to: directory.appendingPathComponent("Index.plist"))
            try await Task.sleep(for: .milliseconds(300))
            record("feature initially off", !model.lockScreenEnabled)
            let names = ["Aurora Drift.mp4", "Portrait.mov", "Solar Tide HEVC.mp4", "Nebula.webm"]
            await model.importVideos(names.map { fixtures.appendingPathComponent($0) })
            guard let first = model.document.wallpapers.first(where: { $0.originalFilename == names[0] }) else { throw LockScreenError.unsupported }
            await model.apply(first)
            record("desktop only leaves system video untouched", try FileDigest.sha256(target) == originalChecksum)
            await model.setLockScreenEnabled(true)
            record("H264 lock-screen install", model.lockScreen.hasInstallation && model.lockScreen.lastError == nil)
            let initial = try model.lockScreen.store.read()!
            let backup = model.lockScreen.store.backups.appendingPathComponent(initial.backupFilename)
            record("exact baseline backup", try FileDigest.sha256(backup) == originalChecksum)
            let preparedDirectory = model.lockScreen.recoveryDirectory.appendingPathComponent("Prepared")
            let prepared = try FileManager.default.contentsOfDirectory(at: preparedDirectory, includingPropertiesForKeys: nil).first { $0.pathExtension == "mov" }!
            let preparer = LockScreenVideoPreparer(directory: preparedDirectory, minimumDuration: 8)
            try await preparer.validate(prepared)
            record("silent HEVC output with temporal groups", try TemporalVideoEncoder.hasTemporalGroups(prepared))
            let outputDate = try prepared.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            await model.apply(first)
            record("validated prepared file reused", try prepared.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate == outputDate)
            record("imported original unchanged", try FileDigest.sha256(source) == originalChecksum)

            let solar = model.document.wallpapers.first { $0.originalFilename == "Solar Tide HEVC.mp4" }!
            let portrait = model.document.wallpapers.first { $0.originalFilename == "Portrait.mov" }!
            let firstSwitch = Task { await model.apply(solar) }
            for _ in 0..<200 {
                if model.document.activeID == solar.id && !model.isApplying && model.lockScreen.isBusy { break }
                try await Task.sleep(for: .milliseconds(20))
            }
            let wasPreparing = model.lockScreen.isBusy
            let secondSwitch = Task { await model.apply(portrait) }
            for _ in 0..<200 {
                if model.document.activeID == portrait.id { break }
                try await Task.sleep(for: .milliseconds(20))
            }
            record("desktop switches while lock video prepares", wasPreparing && model.document.activeID == portrait.id && model.desktop.allSurfacesPlaying)
            await secondSwitch.value
            await firstSwitch.value
            record("latest wallpaper owns lock installation", try model.lockScreen.store.read()?.wallpaperID == portrait.id)

            for name in ["Portrait.mov", "Solar Tide HEVC.mp4"] {
                guard let item = model.document.wallpapers.first(where: { $0.originalFilename == name }) else { throw LockScreenError.unsupported }
                await model.apply(item)
                record("lock-screen preparation \(name)", model.lockScreen.lastError == nil && model.lockScreen.hasInstallation)
                record("baseline backup retained for \(name)", try model.lockScreen.store.read()?.backupFilename == initial.backupFilename)
            }
            let lastGoodChecksum = try FileDigest.sha256(target)
            let unsupported = model.document.wallpapers.first { $0.originalFilename == "Nebula.webm" }!
            await model.apply(unsupported)
            record("unsupported format still plays on desktop", model.document.activeID == unsupported.id && model.desktop.allSurfacesPlaying)
            record("unsupported lock format preserves previous video", try FileDigest.sha256(target) == lastGoodChecksum)
            record("unsupported lock format explained", model.lockScreen.lastError != nil)
            let stopSource = fixtures.appendingPathComponent("Stop During Preparation \(UUID().uuidString).mp4")
            try FileManager.default.copyItem(at: fixtures.appendingPathComponent("Solar Tide HEVC.mp4"), to: stopSource)
            await model.importVideos([stopSource])
            let stopItem = model.document.wallpapers.first { $0.originalFilename == stopSource.lastPathComponent }!
            let preparing = Task { await model.apply(stopItem) }
            for _ in 0..<200 {
                if model.document.activeID == stopItem.id && !model.isApplying && model.lockScreen.isBusy { break }
                try await Task.sleep(for: .milliseconds(20))
            }
            let stopDuringPreparation = model.lockScreen.isBusy
            let stopStart = Date()
            let stopped = await model.stopWallpaper()
            await preparing.value
            record("Stop cancels active conversion promptly", stopDuringPreparation && stopped && Date().timeIntervalSince(stopStart) < 15)
            record("Stop restores previous video", try FileDigest.sha256(target) == originalChecksum)
            record("Stop removes desktop surfaces", model.desktop.surfaceCount == 0)
            await model.setLockScreenEnabled(false)
            record("disable preference saved", try model.repository.load().lockScreen?.enabled == false)
            await model.apply(first)
            let activation = Task { await model.setLockScreenEnabled(true) }
            for _ in 0..<100 {
                if model.lockScreen.isBusy { break }
                try await Task.sleep(for: .milliseconds(10))
            }
            await model.setLockScreenEnabled(false)
            await activation.value
            record("disable cancels preparation safely", try FileDigest.sha256(target) == originalChecksum)
            record("cancelled operation leaves no live installation", !model.lockScreen.hasInstallation && !model.lockScreenEnabled)
            await model.setLockScreenEnabled(true)
            let installedBytes = try Data(contentsOf: target)
            try Data("a different app changed this video".utf8).write(to: target)
            let couldQuit = await model.prepareToQuit()
            record("Quit waits when restoration cannot be verified", !couldQuit)
            record("conflicting external change preserved", try Data(contentsOf: target) == Data("a different app changed this video".utf8))
            record("conflict keeps baseline backup", try FileDigest.sha256(backup) == originalChecksum)
            // Repair only this test-owned fixture, then exercise real AppDelegate termination.
            try installedBytes.write(to: target, options: .atomic)
            model.errorMessage = nil
            model.showingSettings = true
            try await Task.sleep(for: .milliseconds(500))
            if let view = window.contentView, let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: bitmap)
                try bitmap.representation(using: .png, properties: [:])?.write(to: fixtures.appendingPathComponent("lock-screen-settings.png"))
            }
            try JSONSerialization.data(withJSONObject: ["target": target.path, "originalChecksum": originalChecksum, "record": model.lockScreen.store.recordURL.path])
                .write(to: fixtures.appendingPathComponent("lock-screen-quit-fixture.json"))
        } catch { print(error); record("integration completes without exception", false) }
        try? JSONSerialization.data(withJSONObject: checks, options: [.prettyPrinted, .sortedKeys])
            .write(to: fixtures.appendingPathComponent("lock-screen-results.json"))
        print("Lock-screen preparation checks: \(checks.values.filter { $0 }.count)/\(checks.count)")
        (NSApp.delegate as? AppDelegate)?.quit()
    }
}
#endif
