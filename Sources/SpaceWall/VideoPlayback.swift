import AppKit
import SwiftUI
import VLCKit

/// The pinned VLCKit 3.x implementation calls this Objective-C hook on position
/// updates to keep the display awake. Wallpapers must allow normal idle sleep.
/// Overriding the hook avoids changing VideoLAN's distributed framework.
final class WallpaperMediaPlayer: VLCMediaPlayer {
    @objc func delaySleep() { }
}

/// Size the native VLC output ourselves: VLCVideoView.fillScreen only affects
/// its OpenGL-layer output, while the macOS framework defaults to native output.
@MainActor
final class VideoCanvas: NSView {
    let videoView = VLCVideoView(frame: .zero)
    var fit: WallpaperFit = .fill { didSet { needsLayout = true } }
    var videoSize = CGSize(width: 16, height: 9) { didSet { if oldValue != videoSize { needsLayout = true } } }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        layer?.masksToBounds = true
        clipsToBounds = true
        videoView.fillScreen = false
        videoView.backColor = .black
        addSubview(videoView)
    }
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    override func layout() {
        super.layout()
        videoView.frame = Self.videoRect(in: bounds, videoSize: videoSize, fit: fit)
    }

    nonisolated static func videoRect(in bounds: CGRect, videoSize: CGSize, fit: WallpaperFit) -> CGRect {
        guard videoSize.width > 0, videoSize.height > 0 else { return bounds }
        let x = bounds.width / videoSize.width, y = bounds.height / videoSize.height
        let scale = fit == .fill ? max(x, y) : min(x, y)
        let size = CGSize(width: videoSize.width * scale, height: videoSize.height * scale)
        return CGRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2, width: size.width, height: size.height)
    }
}

@MainActor
final class VideoSession: NSObject, VLCMediaPlayerDelegate {
    let player = WallpaperMediaPlayer()
    var onFailure: (() -> Void)?
    private(set) var url: URL?
    private var wantsPlayback = true
    private var stopped = false
    private weak var canvas: VideoCanvas?

    override init() {
        super.init()
        player.delegate = self
    }

    func load(_ url: URL, into view: VideoCanvas, fit: WallpaperFit) {
        stopped = false
        wantsPlayback = true
        self.url = url
        canvas = view
        view.fit = fit
        view.layoutSubtreeIfNeeded()
        player.drawable = view.videoView
        startMedia(url)
    }

    private func startMedia(_ url: URL) {
        let media = VLCMedia(url: url)
        // VLCKit's macOS defaults deliberately pause at EOF. Disable that before
        // enabling input repeat, otherwise a wallpaper freezes on its last frame.
        media.addOptions(["no-play-and-pause": NSNull(), "input-repeat": "65535",
                          "no-audio": NSNull(), "no-spu": NSNull(),
                          "no-video-title-show": NSNull(),
                          "file-caching": 300])
        player.media = media
        player.play()
        player.audio?.isMuted = true
    }

    func setPaused(_ paused: Bool) {
        guard wantsPlayback != !paused else { return }
        wantsPlayback = !paused
        guard !stopped else { return }
        if paused { if player.isPlaying { player.pause() } }
        else if !player.isPlaying {
            if [.ended, .stopped, .error].contains(player.state), let url {
                startMedia(url)
            } else { player.play() }
        }
    }

    func stop() {
        stopped = true
        wantsPlayback = false
        player.delegate = nil
        player.stop()
        player.drawable = nil
    }

    func waitForVideo() async throws {
        for _ in 0..<200 {
            try Task.checkCancellation()
            if player.state == .error { throw SpaceWallError.message("VLC could not play this video. Your previous wallpaper is still active.") }
            if player.videoSize.width > 0 && player.videoSize.height > 0 && player.isPlaying {
                updateCanvasSize()
                return
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw SpaceWallError.message("Video playback did not start. Your previous wallpaper is still active.")
    }

    nonisolated func mediaPlayerStateChanged(_ aNotification: Notification) {
        let state = (aNotification.object as? VLCMediaPlayer)?.state
        Task { @MainActor [weak self] in
            guard let self, !self.stopped else { return }
            if ProcessInfo.processInfo.environment["SPACEWALL_TRACE"] != nil {
                print("VLC \(self.url?.lastPathComponent ?? "?") event=\(state?.rawValue ?? -1) current=\(self.player.state.rawValue) time=\(self.player.time.intValue) wantsPlayback=\(self.wantsPlayback)")
            }
            switch state {
            case .error: self.onFailure?()
            case .ended:
                if self.wantsPlayback, let url = self.url {
                    self.player.stop()
                    self.player.media = nil
                    self.startMedia(url)
                }
            case .playing:
                self.updateCanvasSize()
                self.player.audio?.isMuted = true
                if !self.wantsPlayback { self.player.pause() }
            default: break
            }
        }
    }

    nonisolated func mediaPlayerTimeChanged(_ aNotification: Notification) {
        Task { @MainActor [weak self] in self?.updateCanvasSize() }
    }

    private func updateCanvasSize() {
        let size = player.videoSize
        if size.width > 0 && size.height > 0 { canvas?.videoSize = size }
    }
}

struct VideoPreview: NSViewRepresentable {
    let url: URL
    let fit: WallpaperFit
    let paused: Bool
    let onFailure: () -> Void

    @MainActor final class Coordinator {
        let session = VideoSession()
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> VideoCanvas {
        let view = VideoCanvas(frame: .zero)
        context.coordinator.session.onFailure = onFailure
        context.coordinator.session.load(url, into: view, fit: fit)
        context.coordinator.session.setPaused(paused)
        return view
    }
    func updateNSView(_ view: VideoCanvas, context: Context) {
        let session = context.coordinator.session
        session.onFailure = onFailure
        if session.url != url { session.load(url, into: view, fit: fit) }
        view.fit = fit
        session.setPaused(paused)
    }
    static func dismantleNSView(_ nsView: VideoCanvas, coordinator: Coordinator) {
        coordinator.session.stop()
    }
}
