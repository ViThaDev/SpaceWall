import XCTest
@testable import SpaceWall

final class LibraryTests: XCTestCase {
    private var root: URL!
    private var repository: LibraryRepository!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        repository = LibraryRepository(root: root.appendingPathComponent("Library"))
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    func testImportCopyAndDeletionPreserveOriginal() throws {
        let original = root.appendingPathComponent("clip.MKV")
        let contents = Data(repeating: 31, count: 2048)
        try contents.write(to: original)
        let id = UUID()
        let copy = try repository.stageCopy(from: original, id: id)
        XCTAssertEqual(try Data(contentsOf: copy), contents)
        XCTAssertNotEqual(copy, original)
        let thumbnail = try repository.storeThumbnail(Data([1, 2, 3]), id: id)
        let wallpaper = sample(id: id, media: copy.lastPathComponent, thumbnail: thumbnail)
        try repository.removeFiles(for: wallpaper)
        XCTAssertEqual(try Data(contentsOf: original), contents)
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy.path))
    }

    func testLibraryAndPlaybackPreferencesRoundTrip() throws {
        var document = LibraryDocument()
        let wallpaper = sample()
        document.wallpapers = [wallpaper]
        document.activeID = wallpaper.id
        document.selectedID = wallpaper.id
        document.fit = .fit
        document.manuallyPaused = true
        document.optimization = PlaybackOptimizationPreferences(pauseOnFullScreen: true, pauseOnVisibleWindow: true)
        try repository.save(document)
        XCTAssertEqual(try repository.load(), document)
    }

    @MainActor
    func testLockScreenSwitchSavesEnabledStateImmediately() throws {
        let wallpaperRoot = repository.root.appendingPathComponent("FakeWallpaper")
        let lockScreen = LockScreenService(libraryRoot: repository.root, wallpaperRoot: wallpaperRoot, refreshSystem: false)
        let model = AppModel(repository: repository, lockScreen: lockScreen)
        model.requestLockScreenEnabled(true)
        XCTAssertTrue(model.lockScreenEnabled)
        XCTAssertEqual(try repository.load().lockScreen?.enabled, true)
    }

    func testBrokenMetadataIsNotReplaced() throws {
        try repository.prepare()
        let contents = Data("broken json".utf8)
        try contents.write(to: repository.documentURL)
        XCTAssertThrowsError(try repository.load())
        XCTAssertEqual(try Data(contentsOf: repository.documentURL), contents)
    }

    func testRejectsTraversalAndFutureVersion() throws {
        var document = LibraryDocument()
        document.wallpapers = [sample(media: "../../outside.mp4")]
        try repository.save(document)
        XCTAssertThrowsError(try repository.load())
        document.wallpapers = []
        document.version = 2
        try repository.save(document)
        XCTAssertThrowsError(try repository.load())
    }

    func testEmptyFilesAndDirectoriesAreRejectedAndStagingCanBeDiscarded() throws {
        let file = root.appendingPathComponent("empty.mp4")
        try Data().write(to: file)
        XCTAssertThrowsError(try repository.stageCopy(from: file, id: UUID()))
        XCTAssertThrowsError(try repository.stageCopy(from: root, id: UUID()))
        try Data([1, 2]).write(to: file)
        let id = UUID()
        let staged = try repository.stageCopy(from: file, id: id)
        let thumbnail = try repository.storeThumbnail(Data([3]), id: id)
        repository.discardStaged(id: id, mediaURL: staged)
        XCTAssertFalse(FileManager.default.fileExists(atPath: staged.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: repository.thumbnailDirectory.appendingPathComponent(thumbnail).path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }

    func testSystemResumeDoesNotOverrideManualPause() {
        var policy = PlaybackPolicy()
        policy.systemSuspended = true
        XCTAssertTrue(policy.shouldPause)
        policy.manuallyPaused = true
        policy.systemSuspended = false
        XCTAssertTrue(policy.shouldPause)
        policy.manuallyPaused = false
        XCTAssertFalse(policy.shouldPause)
    }

    func testWindowOptimizationPoliciesPauseAndResumeIndependently() {
        var policy = PlaybackPolicy()
        policy.windowVisible = true
        policy.windowFullScreen = false
        XCTAssertFalse(policy.shouldPause)

        policy.pauseOnFullScreen = true
        XCTAssertFalse(policy.shouldPause)
        policy.windowFullScreen = true
        XCTAssertTrue(policy.shouldPause)
        policy.windowFullScreen = false
        XCTAssertFalse(policy.shouldPause)

        policy.pauseOnVisibleWindow = true
        XCTAssertTrue(policy.shouldPause)
        policy.windowVisible = false
        XCTAssertFalse(policy.shouldPause)
    }

    private func sample(id: UUID = UUID(), media: String = "clip.mp4", thumbnail: String = "preview.jpg") -> Wallpaper {
        Wallpaper(id: id, title: "A video", originalFilename: "A video.mp4", mediaFilename: media,
            thumbnailFilename: thumbnail, width: 1920, height: 1080, duration: 3,
            byteCount: 2048, importedAt: Date(timeIntervalSince1970: 100))
    }
}
