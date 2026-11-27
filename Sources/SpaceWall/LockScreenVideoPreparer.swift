import AVFoundation
import Foundation

struct LockScreenPreparedVideo: Codable {
    let version: Int
    let sourceChecksum: String
    let outputChecksum: String
    let minimumDuration: Double
}

struct LockScreenVideoPreparer {
    let directory: URL
    var minimumDuration: Double = 300

    func hasCached(wallpaperID: UUID) -> Bool {
        let prefix = "\(wallpaperID.uuidString)-"
        let suffix = "-v2-\(Int(minimumDuration)).json"
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil),
              let metadata = files.first(where: { $0.lastPathComponent.hasPrefix(prefix) && $0.lastPathComponent.hasSuffix(suffix) }) else {
            return false
        }
        let output = metadata.deletingPathExtension().appendingPathExtension("mov")
        return FileManager.default.fileExists(atPath: output.path)
    }

    func prepare(source: URL, wallpaperID: UUID, progress: @escaping (String) -> Void) async throws -> URL {
        guard ["mp4", "mov"].contains(source.pathExtension.lowercased()) else { throw LockScreenError.unsupported }
        progress("Checking video compatibility…")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let prefix = "\(wallpaperID.uuidString)-"
        let suffix = "-v2-\(Int(minimumDuration)).json"
        if let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil),
           let metadata = files.first(where: { $0.lastPathComponent.hasPrefix(prefix) && $0.lastPathComponent.hasSuffix(suffix) }),
           let data = try? Data(contentsOf: metadata),
           let cached = try? JSONDecoder().decode(LockScreenPreparedVideo.self, from: data),
           cached.version == 2, cached.minimumDuration == minimumDuration {
            let output = metadata.deletingPathExtension().appendingPathExtension("mov")
            FileDigest.seed(cached.sourceChecksum, for: source, notNewerThan: metadata)
            FileDigest.seed(cached.outputChecksum, for: output, notNewerThan: metadata)
            if (try? await Task.detached { try FileDigest.sha256(source) }.value) == cached.sourceChecksum,
               (try? await Task.detached { try FileDigest.sha256(output) }.value) == cached.outputChecksum {
                progress("Using the prepared lock-screen video…")
                return output
            }
        }
        let sourceChecksum = try await Task.detached { try FileDigest.sha256(source) }.value
        try Task.checkCancellation()
        let stem = "\(wallpaperID.uuidString)-\(sourceChecksum.prefix(20))-v2-\(Int(minimumDuration))"
        let output = directory.appendingPathComponent(stem + ".mov")
        let metadata = directory.appendingPathComponent(stem + ".json")
        if let data = try? Data(contentsOf: metadata),
           let cached = try? JSONDecoder().decode(LockScreenPreparedVideo.self, from: data),
           cached.version == 2, cached.sourceChecksum == sourceChecksum, cached.minimumDuration == minimumDuration,
           (try? await Task.detached { try FileDigest.sha256(output) }.value) == cached.outputChecksum {
            try await validate(output)
            progress("Using the prepared lock-screen video…")
            return output
        }

        let asset = AVURLAsset(url: source)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw LockScreenError.unsupported }
        let duration = try await asset.load(.duration)
        guard duration.seconds.isFinite, duration.seconds > 0.1 else { throw LockScreenError.unsupported }
        let naturalSize = try await track.load(.naturalSize)
        let transform = try await track.load(.preferredTransform)
        let frameRate = try await track.load(.nominalFrameRate)
        guard naturalSize.width >= 16, naturalSize.height >= 16 else { throw LockScreenError.unsupported }

        let loops = TemporalVideoEncoder.loopCount(forDuration: duration.seconds, minimumDuration: minimumDuration)
        let clipSeconds = loops == 1 && minimumDuration + 0.5 < duration.seconds
            ? min(duration.seconds, max(minimumDuration + 0.25, 2.25))
            : duration.seconds
        let expectedDuration = clipSeconds * Double(loops)

        let stage = directory.appendingPathComponent(".preparing-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: stage) }
        progress("Preparing lock-screen video · 0%")
        let encoder = Task.detached(priority: .userInitiated) {
            try TemporalVideoEncoder.encode(asset: asset, track: track, duration: duration,
                size: naturalSize, transform: transform, frameRate: frameRate,
                minimumDuration: minimumDuration, destination: stage) { fraction in
                    progress("Preparing lock-screen video · \(Int(fraction * 100))%")
                }
        }
        try await withTaskCancellationHandler {
            try await encoder.value
        } onCancel: {
            encoder.cancel()
        }
        progress("Checking the prepared video…")
        try await validate(stage, expectedDuration: expectedDuration)
        try Task.checkCancellation()
        progress("Saving the prepared video…")
        let outputChecksum = try await Task.detached { try FileDigest.sha256(stage) }.value
        if FileManager.default.fileExists(atPath: output.path) {
            _ = try FileManager.default.replaceItemAt(output, withItemAt: stage)
        } else { try FileManager.default.moveItem(at: stage, to: output) }
        let entry = LockScreenPreparedVideo(version: 2, sourceChecksum: sourceChecksum,
            outputChecksum: outputChecksum, minimumDuration: minimumDuration)
        try JSONEncoder().encode(entry).write(to: metadata, options: .atomic)
        return output
    }

    func validate(_ url: URL, expectedDuration: Double? = nil) async throws {
        let invalid = SpaceWallError.message("The prepared video is not compatible with the Mac lock screen. Your previous lock-screen wallpaper is unchanged.")
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration)
        let audio = try await asset.loadTracks(withMediaType: .audio)
        let video = try await asset.loadTracks(withMediaType: .video)
        let requiredDuration = expectedDuration ?? min(minimumDuration, 2.0)
        guard duration.seconds.isFinite, duration.seconds >= requiredDuration - 0.2,
              audio.isEmpty, video.count == 1, try await asset.load(.isPlayable) else { throw invalid }
        let formats = try await video[0].load(.formatDescriptions)
        guard let format = formats.first, CMFormatDescriptionGetMediaSubType(format) == kCMVideoCodecType_HEVC,
              try TemporalVideoEncoder.hasTemporalGroups(url) else { throw invalid }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 320, height: 320)
        _ = try await generator.image(at: .zero)
        _ = try await generator.image(at: CMTime(seconds: max(0, duration.seconds - 0.2), preferredTimescale: 600))
    }
}
