import Foundation

enum WallpaperFit: String, Codable, CaseIterable, Identifiable {
    case fill, fit
    var id: Self { self }
    var title: String { rawValue.capitalized }
}

struct Wallpaper: Codable, Identifiable, Equatable {
    let id: UUID
    let title: String
    let originalFilename: String
    let mediaFilename: String
    let thumbnailFilename: String
    let width: Int
    let height: Int
    let duration: Double
    let byteCount: Int64
    let importedAt: Date

    var resolution: String { "\(width) × \(height)" }
    var sizeLabel: String { ByteCountFormatter.string(fromByteCount: byteCount, countStyle: .file) }
    var durationLabel: String {
        let seconds = max(0, Int(duration))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
    var formatLabel: String { (originalFilename as NSString).pathExtension.uppercased() }
}

struct LibraryDocument: Codable, Equatable {
    var version = 1
    var wallpapers: [Wallpaper] = []
    var selectedID: UUID?
    var activeID: UUID?
    var fit: WallpaperFit = .fill
    var manuallyPaused = false
    // Optional so pre-lock-screen libraries continue to decode without migration.
    var lockScreen: LockScreenPreferences?
    var optimization: PlaybackOptimizationPreferences?
}

struct LockScreenPreferences: Codable, Equatable {
    var enabled = true
}

struct PlaybackOptimizationPreferences: Codable, Equatable {
    var pauseOnFullScreen = false
    var pauseOnVisibleWindow = false
}

enum SpaceWallError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self { case .message(let message): return message }
    }
}

struct MediaInspection {
    let width: Int
    let height: Int
    let duration: Double
    let thumbnail: Data
}
