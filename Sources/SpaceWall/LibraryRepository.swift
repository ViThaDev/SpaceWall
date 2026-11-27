import Foundation

/// Owns local files and commits metadata atomically. Original videos are never moved or changed.
struct LibraryRepository {
    let root: URL
    private let fm = FileManager.default
    var mediaDirectory: URL { root.appendingPathComponent("Media", isDirectory: true) }
    var thumbnailDirectory: URL { root.appendingPathComponent("Thumbnails", isDirectory: true) }
    var documentURL: URL { root.appendingPathComponent("library.json") }

    static var applicationDefault: LibraryRepository {
        let override = ProcessInfo.processInfo.environment["SPACEWALL_DATA_DIR"]
        let root = override.map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("SpaceWall", isDirectory: true)
        return LibraryRepository(root: root)
    }

    func prepare() throws {
        try fm.createDirectory(at: mediaDirectory, withIntermediateDirectories: true)
        try fm.createDirectory(at: thumbnailDirectory, withIntermediateDirectories: true)
    }

    func load() throws -> LibraryDocument {
        try prepare()
        guard fm.fileExists(atPath: documentURL.path) else { return LibraryDocument() }
        let document = try JSONDecoder().decode(LibraryDocument.self, from: Data(contentsOf: documentURL))
        guard document.version == 1 else {
            throw SpaceWallError.message("This library was created by a newer version of SpaceWall.")
        }
        // Never allow a damaged metadata file to address files outside this library.
        guard document.wallpapers.allSatisfy({ safeFilename($0.mediaFilename) && safeFilename($0.thumbnailFilename) }) else {
            throw SpaceWallError.message("The library contains an invalid file reference. Your videos have not been changed.")
        }
        return document
    }

    func save(_ document: LibraryDocument) throws {
        try prepare()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(document).write(to: documentURL, options: .atomic)
    }

    func mediaURL(for wallpaper: Wallpaper) -> URL { mediaDirectory.appendingPathComponent(wallpaper.mediaFilename) }
    func thumbnailURL(for wallpaper: Wallpaper) -> URL { thumbnailDirectory.appendingPathComponent(wallpaper.thumbnailFilename) }

    func stageCopy(from source: URL, id: UUID) throws -> URL {
        try prepare()
        let attributes = try fm.attributesOfItem(atPath: source.resolvingSymlinksInPath().path)
        guard source.isFileURL, attributes[.type] as? FileAttributeType == .typeRegular,
              (attributes[.size] as? NSNumber)?.int64Value ?? 0 > 0 else {
            throw SpaceWallError.message("Choose a readable video file stored on your Mac.")
        }
        let suffix = source.pathExtension.lowercased().filter { $0.isASCII && $0.isLetter || $0.isNumber }
        let destination = mediaDirectory.appendingPathComponent(id.uuidString + (suffix.isEmpty ? "" : ".\(suffix)"))
        try fm.copyItem(at: source, to: destination)
        return destination
    }

    func storeThumbnail(_ data: Data, id: UUID) throws -> String {
        let filename = id.uuidString + ".jpg"
        try data.write(to: thumbnailDirectory.appendingPathComponent(filename), options: .atomic)
        return filename
    }

    func removeFiles(for wallpaper: Wallpaper) throws {
        for url in [mediaURL(for: wallpaper), thumbnailURL(for: wallpaper)] where fm.fileExists(atPath: url.path) {
            try fm.removeItem(at: url)
        }
    }

    func discardStaged(id: UUID, mediaURL: URL?) {
        if let mediaURL { try? fm.removeItem(at: mediaURL) }
        try? fm.removeItem(at: thumbnailDirectory.appendingPathComponent(id.uuidString + ".jpg"))
    }

    private func safeFilename(_ value: String) -> Bool {
        !value.isEmpty && value != "." && value != ".." && !value.contains("/") && !value.contains("\\")
    }
}
