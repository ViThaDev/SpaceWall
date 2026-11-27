import Foundation
import CryptoKit

enum LockScreenError: LocalizedError {
    case setup, ambiguous, unsupported, changed, missingBackup, invalidRecord
    var errorDescription: String? {
        switch self {
        case .setup: return "Select and download an animated Apple wallpaper in System Settings → Wallpaper, then try again."
        case .ambiguous: return "Your displays or Spaces use different wallpapers. Select the same animated Apple wallpaper for all displays and Spaces, then try again."
        case .unsupported: return "Lock-screen playback currently supports Mac-compatible MP4 and MOV videos. Your desktop wallpaper still works with VLC."
        case .changed: return "macOS or another app changed the wallpaper video. SpaceWall has preserved that change and your backup. Open Settings to review the recovery information."
        case .missingBackup: return "The previous wallpaper backup is missing or damaged. SpaceWall will not replace the current video."
        case .invalidRecord: return "The lock-screen recovery record could not be read safely. The current wallpaper and backup have been left unchanged."
        }
    }
}

enum FileDigest {
    private struct CacheKey: Hashable {
        let path: String
        let inode: UInt64
        let size: UInt64
        let modifiedNanoseconds: Int64
    }
    private static let lock = NSLock()
    private static var cache: [CacheKey: String] = [:]

    static func sha256(_ url: URL) throws -> String {
        if let key = cacheKey(for: url) {
            lock.lock()
            if let cached = cache[key] {
                lock.unlock()
                return cached
            }
            lock.unlock()
            let digest = try computeSHA256(url)
            lock.lock()
            cache[key] = digest
            lock.unlock()
            return digest
        }
        return try computeSHA256(url)
    }

    static func seed(_ digest: String, for url: URL, notNewerThan referenceURL: URL? = nil) {
        guard let key = cacheKey(for: url) else { return }
        if let referenceURL, let refKey = metadataTimestamp(for: referenceURL), key.modifiedNanoseconds > refKey {
            return
        }
        lock.lock()
        cache[key] = digest
        lock.unlock()
    }

    private static func cacheKey(for url: URL) -> CacheKey? {
        let resolved = url.resolvingSymlinksInPath()
        var st = stat()
        guard stat(resolved.path, &st) == 0, st.st_size > 1_048_576 else { return nil }
        let ns = Int64(st.st_mtimespec.tv_sec) * 1_000_000_000 + Int64(st.st_mtimespec.tv_nsec)
        return CacheKey(path: resolved.path, inode: UInt64(st.st_ino), size: UInt64(st.st_size), modifiedNanoseconds: ns)
    }

    private static func metadataTimestamp(for url: URL) -> Int64? {
        var st = stat()
        guard stat(url.resolvingSymlinksInPath().path, &st) == 0 else { return nil }
        return Int64(st.st_mtimespec.tv_sec) * 1_000_000_000 + Int64(st.st_mtimespec.tv_nsec)
    }

    private static func computeSHA256(_ url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var digest = SHA256()
        while let data = try handle.read(upToCount: 1_048_576), !data.isEmpty { digest.update(data: data) }
        return digest.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

struct AerialTargetResolver {
    let wallpaperRoot: URL
    static var systemRoot: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/com.apple.wallpaper")
    }
    var videoDirectory: URL { wallpaperRoot.appendingPathComponent("aerials/videos", isDirectory: true) }

    func targetURL(assetID: String) throws -> URL {
        guard let uuid = UUID(uuidString: assetID) else { throw LockScreenError.invalidRecord }
        let url = videoDirectory.appendingPathComponent(uuid.uuidString + ".mov")
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true,
              videoDirectory.standardizedFileURL == videoDirectory.resolvingSymlinksInPath().standardizedFileURL else {
            throw LockScreenError.setup
        }
        return url
    }

    func selectedAssetID() throws -> String {
        let index = wallpaperRoot.appendingPathComponent("Store/Index.plist")
        guard let data = try? Data(contentsOf: index),
              let root = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            throw LockScreenError.setup
        }
        var ids = Set<String>()
        var invalid = false
        func inspect(_ value: Any) {
            if let object = value as? [String: Any] {
                if let choices = object["Choices"] as? [[String: Any]] {
                    if choices.count != 1 { invalid = true }
                    for choice in choices {
                        guard choice["Provider"] as? String == "com.apple.wallpaper.choice.aerials",
                              let config = choice["Configuration"] as? Data,
                              let decoded = try? PropertyListSerialization.propertyList(from: config, format: nil) as? [String: Any],
                              let id = decoded["assetID"] as? String, let uuid = UUID(uuidString: id) else {
                            invalid = true; continue
                        }
                        ids.insert(uuid.uuidString)
                    }
                }
                for (key, child) in object where key != "Choices" { inspect(child) }
            } else if let array = value as? [Any] { for child in array { inspect(child) } }
        }
        // SystemDefault may be stale and is not evidence of the user's selection.
        for key in ["AllSpacesAndDisplays", "Displays", "Spaces"] {
            if let value = root[key] { inspect(value) }
        }
        guard !invalid, ids.count == 1, let id = ids.first else {
            if ids.isEmpty { throw LockScreenError.setup }
            throw LockScreenError.ambiguous
        }
        let target = try targetURL(assetID: id)
        guard FileManager.default.isReadableFile(atPath: target.path), FileManager.default.isWritableFile(atPath: target.path) else {
            throw LockScreenError.setup
        }
        return id
    }
}

struct LockScreenInstallation: Codable, Equatable {
    enum Phase: String, Codable { case installing, installed, restoring, restored }
    var version = 1
    let assetID: String
    let backupFilename: String
    let originalChecksum: String
    var installedChecksum: String?
    var pendingChecksum: String?
    var wallpaperID: UUID?
    var phase: Phase
}

/// A write-ahead record and checksums make replacement and recovery independent
/// of process lifetime. All paths are derived from validated IDs and local roots.
struct LockScreenInstallationStore {
    let root: URL
    let resolver: AerialTargetResolver
    var replace: (URL, URL) throws -> Void = Self.atomicCopy
    var recordURL: URL { root.appendingPathComponent("installation.json") }
    var backups: URL { root.appendingPathComponent("Backups", isDirectory: true) }

    func read() throws -> LockScreenInstallation? {
        guard FileManager.default.fileExists(atPath: recordURL.path) else { return nil }
        let record: LockScreenInstallation
        do { record = try JSONDecoder().decode(LockScreenInstallation.self, from: Data(contentsOf: recordURL)) }
        catch { throw LockScreenError.invalidRecord }
        guard record.version == 1, UUID(uuidString: record.assetID) != nil,
              record.backupFilename == (record.backupFilename as NSString).lastPathComponent,
              record.backupFilename.hasSuffix(".original.mov"), !record.backupFilename.contains("\\"),
              Self.isDigest(record.originalChecksum),
              record.installedChecksum.map(Self.isDigest) ?? true,
              record.pendingChecksum.map(Self.isDigest) ?? true else { throw LockScreenError.invalidRecord }
        return record
    }

    func write(_ record: LockScreenInstallation) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(record).write(to: recordURL, options: .atomic)
    }

    @discardableResult
    func recover() throws -> LockScreenInstallation? {
        guard var record = try read(), record.phase != .restored else { return try read() }
        try verifyBackup(record)
        let checksum = try FileDigest.sha256(resolver.targetURL(assetID: record.assetID))
        if checksum == record.originalChecksum {
            record.phase = .restored; record.installedChecksum = nil; record.pendingChecksum = nil
        } else if checksum == record.pendingChecksum {
            record.installedChecksum = checksum; record.pendingChecksum = nil; record.phase = .installed
        } else if checksum == record.installedChecksum {
            record.pendingChecksum = nil; record.phase = .installed
        } else { throw LockScreenError.changed }
        try write(record)
        return record
    }

    @discardableResult
    func install(prepared: URL, wallpaperID: UUID) throws -> LockScreenInstallation {
        var prior = try recover()
        let assetID = try resolver.selectedAssetID()
        let target = try resolver.targetURL(assetID: assetID)
        let current = try FileDigest.sha256(target)
        let candidate = try FileDigest.sha256(prepared)
        if let prior, prior.phase == .installed {
            guard prior.assetID == assetID, current == prior.installedChecksum else { throw LockScreenError.changed }
            if current == candidate { return prior }
        }
        if prior?.assetID != assetID || prior?.originalChecksum != current && prior?.phase == .restored {
            prior = nil
        }
        var record: LockScreenInstallation
        if let prior {
            try verifyBackup(prior)
            record = prior
        } else {
            try FileManager.default.createDirectory(at: backups, withIntermediateDirectories: true)
            let filename = UUID().uuidString + ".original.mov"
            let backup = backups.appendingPathComponent(filename)
            try Self.atomicCopy(target, backup)
            guard try FileDigest.sha256(backup) == current, try FileDigest.sha256(target) == current else {
                throw LockScreenError.changed
            }
            record = LockScreenInstallation(assetID: assetID, backupFilename: filename,
                originalChecksum: current, wallpaperID: wallpaperID, phase: .installing)
        }
        record.pendingChecksum = candidate
        record.wallpaperID = wallpaperID
        record.phase = .installing
        try write(record) // Durable before any change to macOS's video.
        guard try FileDigest.sha256(target) == current else { throw LockScreenError.changed }
        try replace(prepared, target)
        guard try FileDigest.sha256(target) == candidate else { throw LockScreenError.changed }
        record.installedChecksum = candidate
        record.pendingChecksum = nil
        record.phase = .installed
        try write(record)
        return record
    }

    func restore() throws {
        guard var record = try recover(), record.phase != .restored else { return }
        try verifyBackup(record)
        let target = try resolver.targetURL(assetID: record.assetID)
        guard try FileDigest.sha256(target) == record.installedChecksum else { throw LockScreenError.changed }
        record.phase = .restoring
        try write(record)
        // Recheck after journaling, immediately before replacing the target.
        guard try FileDigest.sha256(target) == record.installedChecksum else { throw LockScreenError.changed }
        try replace(backups.appendingPathComponent(record.backupFilename), target)
        guard try FileDigest.sha256(target) == record.originalChecksum else { throw LockScreenError.changed }
        record.phase = .restored; record.pendingChecksum = nil; record.installedChecksum = nil
        try write(record)
    }

    private func verifyBackup(_ record: LockScreenInstallation) throws {
        let backup = backups.appendingPathComponent(record.backupFilename)
        guard (try? FileDigest.sha256(backup)) == record.originalChecksum else { throw LockScreenError.missingBackup }
    }

    func touchInstalledTarget() {
        guard let record = try? read(),
              let target = try? resolver.targetURL(assetID: record.assetID) else { return }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: target.path)
        if let digest = record.installedChecksum {
            FileDigest.seed(digest, for: target)
        }
    }

    static func atomicCopy(_ source: URL, _ destination: URL) throws {
        let fm = FileManager.default
        let sourceDigest = try? FileDigest.sha256(source)
        let staged = destination.deletingLastPathComponent().appendingPathComponent(".spacewall-\(UUID().uuidString).mov")
        defer { try? fm.removeItem(at: staged) }
        try fm.copyItem(at: source, to: staged)
        let now = Date()
        try? fm.setAttributes([.modificationDate: now], ofItemAtPath: staged.path)
        if fm.fileExists(atPath: destination.path) { _ = try fm.replaceItemAt(destination, withItemAt: staged) }
        else { try fm.moveItem(at: staged, to: destination) }
        try? fm.setAttributes([.modificationDate: now], ofItemAtPath: destination.path)
        if let sourceDigest { FileDigest.seed(sourceDigest, for: destination) }
    }

    private static func isDigest(_ value: String) -> Bool {
        value.count == 64 && value.allSatisfy { "0123456789abcdef".contains($0) }
    }
}
