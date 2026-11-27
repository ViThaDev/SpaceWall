import XCTest
@testable import SpaceWall

final class LockScreenTests: XCTestCase {
    func testTemporalGroupScannerRequiresBothGroupKinds() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        defer { try? FileManager.default.removeItem(at: file) }
        func box(_ name: String, _ kind: String) -> Data {
            var data = Data([0, 0, 0, 16])
            data.append(contentsOf: name.utf8)
            data.append(contentsOf: [0, 0, 0, 0])
            data.append(contentsOf: kind.utf8)
            return data
        }
        try (box("sgpd", "tscl") + box("sgpd", "tsas") + box("csgm", "tscl")).write(to: file)
        XCTAssertFalse(try TemporalVideoEncoder.hasTemporalGroups(file))
        try (Data(contentsOf: file) + box("csgm", "tsas")).write(to: file)
        XCTAssertTrue(try TemporalVideoEncoder.hasTemporalGroups(file))
    }

    func testLoopCountFollowsVideoDurationBuckets() {
        XCTAssertEqual(TemporalVideoEncoder.loopCount(forDuration: 20, minimumDuration: 300), 3)
        XCTAssertEqual(TemporalVideoEncoder.loopCount(forDuration: 59.9, minimumDuration: 300), 3)
        XCTAssertEqual(TemporalVideoEncoder.loopCount(forDuration: 60.0, minimumDuration: 300), 2)
        XCTAssertEqual(TemporalVideoEncoder.loopCount(forDuration: 180.0, minimumDuration: 300), 2)
        XCTAssertEqual(TemporalVideoEncoder.loopCount(forDuration: 299.9, minimumDuration: 300), 2)
        XCTAssertEqual(TemporalVideoEncoder.loopCount(forDuration: 300.0, minimumDuration: 300), 1)
        XCTAssertEqual(TemporalVideoEncoder.loopCount(forDuration: 600.0, minimumDuration: 300), 1)
        XCTAssertEqual(TemporalVideoEncoder.loopCount(forDuration: 20.0, minimumDuration: 2.0), 1)
    }
    private var directory: URL!
    private var wallpaperRoot: URL!
    private var store: LockScreenInstallationStore!
    private var assetID: String!
    private var target: URL!
    private let original = Data("the exact previous wallpaper".utf8)

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath()
        wallpaperRoot = directory.appendingPathComponent("macOS")
        let resolver = AerialTargetResolver(wallpaperRoot: wallpaperRoot)
        try FileManager.default.createDirectory(at: resolver.videoDirectory, withIntermediateDirectories: true)
        assetID = UUID().uuidString
        target = resolver.videoDirectory.appendingPathComponent(assetID + ".mov")
        try original.write(to: target)
        store = LockScreenInstallationStore(root: directory.appendingPathComponent("SpaceWall/LockScreen"), resolver: resolver)
        try select(assetID)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: directory) }

    func testResolvesSelectedAerialInsteadOfFirstDownloadedVideo() throws {
        let other = UUID().uuidString
        try Data("another video".utf8).write(to: store.resolver.videoDirectory.appendingPathComponent(other + ".mov"))
        XCTAssertEqual(try store.resolver.selectedAssetID(), assetID)
        try select(other)
        XCTAssertEqual(try store.resolver.selectedAssetID(), other)
    }

    func testRejectsMissingAndAmbiguousConfiguration() throws {
        try select(UUID().uuidString)
        XCTAssertThrowsError(try store.resolver.selectedAssetID())
        try select(assetID, secondID: UUID().uuidString)
        XCTAssertThrowsError(try store.resolver.selectedAssetID())
        try select(assetID, provider: "com.apple.wallpaper.choice.image")
        XCTAssertThrowsError(try store.resolver.selectedAssetID())
    }

    func testNeverUsesStaleSystemDefaultAsCurrentSelection() throws {
        try writeIndex(["SystemDefault": node(assetID)])
        XCTAssertThrowsError(try store.resolver.selectedAssetID())
    }

    func testBackupSurvivesMultipleInstallsAndRestoreIsIdempotent() throws {
        let first = try prepared("first")
        let second = try prepared("second")
        let initial = try store.install(prepared: first, wallpaperID: UUID())
        let updated = try store.install(prepared: second, wallpaperID: UUID())
        XCTAssertEqual(initial.backupFilename, updated.backupFilename)
        XCTAssertEqual(try Data(contentsOf: store.backups.appendingPathComponent(initial.backupFilename)), original)
        XCTAssertEqual(try Data(contentsOf: target), Data("second".utf8))
        try store.restore()
        try store.restore()
        XCTAssertEqual(try Data(contentsOf: target), original)
        XCTAssertEqual(try store.read()?.phase, .restored)
        XCTAssertEqual(try Data(contentsOf: second), Data("second".utf8))
    }

    func testFailedReplacementLeavesOriginalAndRecoverableRecord() throws {
        var failing = store!
        failing.replace = { _, _ in throw CocoaError(.fileWriteNoPermission) }
        XCTAssertThrowsError(try failing.install(prepared: prepared("candidate"), wallpaperID: UUID()))
        XCTAssertEqual(try Data(contentsOf: target), original)
        XCTAssertEqual(try store.read()?.phase, .installing)
        XCTAssertEqual(try store.recover()?.phase, .restored)
    }

    func testRecoversCrashAfterReplacementBeforeRecordCommit() throws {
        var interrupted = store!
        interrupted.replace = { source, target in
            try LockScreenInstallationStore.atomicCopy(source, target)
            throw CocoaError(.fileWriteUnknown)
        }
        XCTAssertThrowsError(try interrupted.install(prepared: prepared("candidate"), wallpaperID: UUID()))
        XCTAssertEqual(try store.read()?.phase, .installing)
        XCTAssertEqual(try store.recover()?.phase, .installed)
        try store.restore()
        XCTAssertEqual(try Data(contentsOf: target), original)
    }

    func testRecoversInterruptedUpdateAndRestoration() throws {
        _ = try store.install(prepared: prepared("first"), wallpaperID: UUID())
        var failing = store!
        failing.replace = { _, _ in throw CocoaError(.fileWriteNoPermission) }
        XCTAssertThrowsError(try failing.install(prepared: prepared("second"), wallpaperID: UUID()))
        XCTAssertEqual(try store.recover()?.phase, .installed)
        XCTAssertEqual(try Data(contentsOf: target), Data("first".utf8))
        var interruptedRestore = store!
        interruptedRestore.replace = { source, target in
            try LockScreenInstallationStore.atomicCopy(source, target)
            throw CocoaError(.fileWriteUnknown)
        }
        XCTAssertThrowsError(try interruptedRestore.restore())
        XCTAssertEqual(try store.read()?.phase, .restoring)
        XCTAssertEqual(try store.recover()?.phase, .restored)
        XCTAssertEqual(try Data(contentsOf: target), original)
    }

    func testExternalChangesArePreservedDuringRestoreAndInstall() throws {
        let record = try store.install(prepared: prepared("ours"), wallpaperID: UUID())
        let external = Data("changed by another app".utf8)
        try external.write(to: target)
        XCTAssertThrowsError(try store.restore())
        XCTAssertThrowsError(try store.install(prepared: prepared("next"), wallpaperID: UUID()))
        XCTAssertEqual(try Data(contentsOf: target), external)
        XCTAssertEqual(try Data(contentsOf: store.backups.appendingPathComponent(record.backupFilename)), original)
    }

    func testMissingOrDamagedBackupNeverOverwritesCurrentVideo() throws {
        let record = try store.install(prepared: prepared("ours"), wallpaperID: UUID())
        try Data("damaged".utf8).write(to: store.backups.appendingPathComponent(record.backupFilename))
        XCTAssertThrowsError(try store.restore())
        XCTAssertEqual(try Data(contentsOf: target), Data("ours".utf8))
    }

    func testRejectsUnsafeRecordsAndTargetSymlinks() throws {
        var record = try store.install(prepared: prepared("ours"), wallpaperID: UUID())
        let unsafe = LockScreenInstallation(assetID: record.assetID, backupFilename: "../escape.original.mov",
            originalChecksum: record.originalChecksum, phase: .installed)
        try store.write(unsafe)
        XCTAssertThrowsError(try store.read())
        record.version = 2
        try store.write(record)
        XCTAssertThrowsError(try store.read())
        try FileManager.default.removeItem(at: target)
        let other = try prepared("external")
        try FileManager.default.createSymbolicLink(at: target, withDestinationURL: other)
        XCTAssertThrowsError(try store.resolver.selectedAssetID())
    }

    func testOldLibraryLoadsWithFeatureOffAndNewPreferencesRoundTrip() throws {
        let repository = LibraryRepository(root: directory.appendingPathComponent("LegacyLibrary"))
        var document = LibraryDocument()
        try repository.save(document)
        let raw = try JSONSerialization.jsonObject(with: Data(contentsOf: repository.documentURL)) as! [String: Any]
        XCTAssertNil(raw["lockScreen"])
        XCTAssertNil(try repository.load().lockScreen)
        document.lockScreen = LockScreenPreferences(enabled: true)
        try repository.save(document)
        XCTAssertEqual(try repository.load(), document)
    }

    @MainActor func testRendererNeverRefreshesWhileLockedAndResetsOnUnlock() async throws {
        var calls: [Bool] = []
        let renderer = LockScreenRendererRefresher(observeSystem: false, initiallyLocked: true, refreshAction: { calls.append($0) })
        renderer.installationActive = true
        try renderer.refresh(full: true)
        XCTAssertTrue(calls.isEmpty)
        renderer.screenLockChanged(false)
        XCTAssertEqual(calls, [true])
        renderer.screenLockChanged(true)
        renderer.screenLockChanged(false)
        let restartAgent = ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27
        XCTAssertEqual(calls, [true, restartAgent])
        renderer.installationActive = false
        renderer.screenLockChanged(true)
        renderer.screenLockChanged(false)
        XCTAssertEqual(calls, [true, restartAgent])
    }

    private func prepared(_ contents: String) throws -> URL {
        let url = directory.appendingPathComponent(UUID().uuidString + ".mov")
        try Data(contents.utf8).write(to: url)
        return url
    }
    private func node(_ id: String, provider: String = "com.apple.wallpaper.choice.aerials") throws -> [String: Any] {
        let data = try PropertyListSerialization.data(fromPropertyList: ["assetID": id], format: .binary, options: 0)
        return ["Type": "linked", "Linked": ["Content": ["Choices": [["Provider": provider, "Configuration": data]]]]]
    }
    private func select(_ id: String, secondID: String? = nil, provider: String = "com.apple.wallpaper.choice.aerials") throws {
        var root: [String: Any] = ["AllSpacesAndDisplays": try node(id, provider: provider)]
        if let secondID { root["Displays"] = ["Display-2": try node(secondID)] }
        try writeIndex(root)
    }
    private func writeIndex(_ value: [String: Any]) throws {
        let store = wallpaperRoot.appendingPathComponent("Store")
        try FileManager.default.createDirectory(at: store, withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0)
            .write(to: store.appendingPathComponent("Index.plist"))
    }
}
