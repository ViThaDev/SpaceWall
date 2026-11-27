import AppKit
import AVFoundation

let directory = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

func makeVideo(name: String, width: Int, height: Int, type: AVFileType, codec: AVVideoCodecType = .h264, pulse: Bool = false) throws {
    let url = directory.appendingPathComponent(name)
    try? FileManager.default.removeItem(at: url)
    let writer = try AVAssetWriter(outputURL: url, fileType: type)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
        AVVideoCodecKey: codec, AVVideoWidthKey: width, AVVideoHeightKey: height,
        AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 3_000_000]
    ])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
        kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
        kCVPixelBufferCGImageCompatibilityKey as String: true,
        kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
    ])
    writer.add(input)
    guard writer.startWriting() else { throw writer.error! }
    writer.startSession(atSourceTime: .zero)
    for frame in 0..<96 {
        while !input.isReadyForMoreMediaData { Thread.sleep(forTimeInterval: 0.005) }
        var buffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &buffer)
        let pixelBuffer = buffer!
        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        let ctx = CGContext(data: CVPixelBufferGetBaseAddress(pixelBuffer), width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pixelBuffer),
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue)!
        let w = CGFloat(width), h = CGFloat(height)
        let t = CGFloat(frame) / 96 * .pi * 2
        let colors = [CGColor(red: 0.025, green: 0.04, blue: 0.09, alpha: 1), CGColor(red: 0.12, green: 0.22, blue: 0.35, alpha: 1)]
        ctx.drawLinearGradient(CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: [0, 1])!, start: .zero, end: CGPoint(x: w, y: h), options: [])
        let glow = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [
            CGColor(red: 0.3, green: 0.65, blue: 0.85, alpha: 0.6), CGColor(red: 0.12, green: 0.23, blue: 0.4, alpha: 0)
        ] as CFArray, locations: [0, 1])!
        let center = CGPoint(x: w * (0.65 + 0.04 * sin(t)), y: h * 0.57)
        ctx.drawRadialGradient(glow, startCenter: center, startRadius: 10, endCenter: center, endRadius: w * 0.4, options: [])
        ctx.setLineWidth(2)
        for line in 0..<14 {
            let shift = CGFloat(line) * 10 + sin(t + CGFloat(line) / 8) * 10
            ctx.setStrokeColor(CGColor(red: 0.35, green: 0.7, blue: 0.9, alpha: 0.09 + CGFloat(line) * 0.015))
            ctx.strokeEllipse(in: CGRect(x: center.x - w * 0.3 + shift / 3, y: center.y - h * 0.18 - shift / 2, width: w * 0.6, height: h * 0.36 + shift))
        }
        for star in 0..<120 {
            let x = CGFloat((star * 137 + 91) % width)
            let y = CGFloat((star * 83 + 17) % height)
            ctx.setFillColor(CGColor(gray: 1, alpha: 0.2 + Double(star % 5) / 10))
            ctx.fillEllipse(in: CGRect(x: x, y: y, width: star % 7 == 0 ? 2 : 1, height: star % 7 == 0 ? 2 : 1))
        }
        if pulse {
            ctx.setFillColor(frame < 48 ? NSColor.red.cgColor : NSColor.blue.cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
        CVPixelBufferUnlockBaseAddress(pixelBuffer, [])
        guard adaptor.append(pixelBuffer, withPresentationTime: CMTime(value: Int64(frame), timescale: 24)) else { throw writer.error! }
    }
    input.markAsFinished()
    let semaphore = DispatchSemaphore(value: 0)
    writer.finishWriting { semaphore.signal() }
    semaphore.wait()
    guard writer.status == .completed else { throw writer.error! }
    print("Created \(name)")
}
try makeVideo(name: "Aurora Drift.mp4", width: 1280, height: 720, type: .mp4)
try makeVideo(name: "Portrait.mov", width: 360, height: 640, type: .mov)
try makeVideo(name: "Solar Tide HEVC.mp4", width: 3840, height: 2160, type: .mp4, codec: .hevc)

try makeVideo(name: "Tint Pulse.mp4", width: 640, height: 360, type: .mp4, pulse: true)
