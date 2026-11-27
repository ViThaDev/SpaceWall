import AppKit
import VLCKit

/// A decoded VLC thumbnail proves that the file contains a usable video track.
@MainActor
final class MediaInspector: NSObject, VLCMediaThumbnailerDelegate {
    private var thumbnailer: VLCMediaThumbnailer?
    private var continuation: CheckedContinuation<MediaInspection, Error>?
    private var watchdog: Task<Void, Never>?

    func inspect(_ url: URL) async throws -> MediaInspection {
        guard continuation == nil else { throw SpaceWallError.message("Another video is being inspected.") }
        return try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            let media = VLCMedia(url: url)
            media.addOptions(["no-audio": true, "no-spu": true, "no-video-title-show": true])
            let worker = VLCMediaThumbnailer(media: media, andDelegate: self)
            worker.thumbnailWidth = 960
            worker.thumbnailHeight = 540
            worker.snapshotPosition = 0.08
            thumbnailer = worker
            worker.fetchThumbnail()
            watchdog = Task { [weak self] in
                try? await Task.sleep(for: .seconds(20))
                guard !Task.isCancelled else { return }
                self?.finish(.failure(SpaceWallError.message("This video could not be decoded. Try another file or codec.")))
            }
        }
    }

    nonisolated func mediaThumbnailer(_ mediaThumbnailer: VLCMediaThumbnailer, didFinishThumbnail thumbnail: CGImage) {
        Task { @MainActor [weak self] in
            guard let self, self.thumbnailer === mediaThumbnailer else { return }
            let rep = NSBitmapImageRep(cgImage: thumbnail)
            guard let data = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.88]) else {
                self.finish(.failure(SpaceWallError.message("Could not create a preview for this video.")))
                return
            }
            let tracks = mediaThumbnailer.media.tracksInformation as? [[String: Any]] ?? []
            let video = tracks.first { ($0[VLCMediaTracksInformationVideoWidth] as? NSNumber)?.intValue ?? 0 > 0 }
            let width = (video?[VLCMediaTracksInformationVideoWidth] as? NSNumber)?.intValue ?? thumbnail.width
            let height = (video?[VLCMediaTracksInformationVideoHeight] as? NSNumber)?.intValue ?? thumbnail.height
            let milliseconds = mediaThumbnailer.media.length.intValue
            self.finish(.success(MediaInspection(width: width, height: height,
                duration: max(0, Double(milliseconds) / 1000), thumbnail: data)))
        }
    }

    nonisolated func mediaThumbnailerDidTimeOut(_ mediaThumbnailer: VLCMediaThumbnailer) {
        Task { @MainActor [weak self] in
            guard self?.thumbnailer === mediaThumbnailer else { return }
            self?.finish(.failure(SpaceWallError.message("This file has no decodable video, or took too long to open.")))
        }
    }

    private func finish(_ result: Result<MediaInspection, Error>) {
        watchdog?.cancel()
        watchdog = nil
        thumbnailer?.delegate = nil
        thumbnailer = nil
        let pending = continuation
        continuation = nil
        pending?.resume(with: result)
    }
}
