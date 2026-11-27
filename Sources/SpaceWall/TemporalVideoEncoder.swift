import AVFoundation
import VideoToolbox

/// The system aerial renderer requires temporal HEVC sample groups during its
/// lock-to-desktop transition. AVAssetExportSession does not create them.
enum TemporalVideoEncoder {
    private static var failed: SpaceWallError {
        .message("This Mac could not prepare a compatible HEVC lock-screen video. The previous lock-screen wallpaper is unchanged; desktop playback still works.")
    }

    static func loopCount(forDuration seconds: Double, minimumDuration: Double) -> Int {
        guard seconds.isFinite, seconds > 0 else { return 1 }
        if minimumDuration <= 2.5 { return 1 }
        if seconds < 60 { return 3 }
        if seconds < 300 { return 2 }
        return 1
    }

    static func encode(asset: AVURLAsset, track: AVAssetTrack, duration: CMTime,
                       size: CGSize, transform: CGAffineTransform, frameRate: Float,
                       minimumDuration: Double, destination: URL,
                       progress: @escaping (Double) -> Void) throws {
        let fps = frameRate >= 2 && frameRate <= 120 ? Double(frameRate) : 24
        let loops = loopCount(forDuration: duration.seconds, minimumDuration: minimumDuration)
        let width = Int32(size.width.rounded()), height = Int32(size.height.rounded())
        let writer = SampleWriter(destination: destination, transform: transform, recordForLooping: loops > 1, fallbackFPS: fps)
        let callback: VTCompressionOutputCallback = { refcon, _, status, _, sample in
            guard let refcon else { return }
            Unmanaged<SampleWriter>.fromOpaque(refcon).takeUnretainedValue().receive(status: status, sample: sample)
        }
        var session: VTCompressionSession?
        let specification: [CFString: Any] = [kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder: true]
        let created = VTCompressionSessionCreate(allocator: kCFAllocatorDefault, width: width, height: height,
            codecType: kCMVideoCodecType_HEVC, encoderSpecification: specification as CFDictionary,
            imageBufferAttributes: nil, compressedDataAllocator: nil, outputCallback: callback,
            refcon: Unmanaged.passUnretained(writer).toOpaque(), compressionSessionOut: &session)
        guard created == noErr, let session else { throw failed }
        defer { VTCompressionSessionInvalidate(session) }

        func required(_ key: CFString, _ value: CFTypeRef) throws {
            guard VTSessionSetProperty(session, key: key, value: value) == noErr else { throw failed }
        }
        try required(kVTCompressionPropertyKey_RealTime, kCFBooleanTrue)
        try required(kVTCompressionPropertyKey_ProfileLevel, kVTProfileLevel_HEVC_Main10_AutoLevel)
        try required(kVTCompressionPropertyKey_AllowFrameReordering, kCFBooleanTrue)
        try required(kVTCompressionPropertyKey_AllowTemporalCompression, kCFBooleanTrue)
        try required(kVTCompressionPropertyKey_ExpectedFrameRate, NSNumber(value: fps))
        try required(kVTCompressionPropertyKey_BaseLayerFrameRate, NSNumber(value: fps / 2))
        try required(kVTCompressionPropertyKey_MaxKeyFrameInterval, NSNumber(value: Int(fps * 5)))
        let bitrate = max(3_000_000, min(12_000_000, Int(Double(width) * Double(height) * fps * 0.06)))
        try required(kVTCompressionPropertyKey_AverageBitRate, NSNumber(value: bitrate))
        // The color tags make the output match Apple's normal aerial presentation.
        _ = VTSessionSetProperty(session, key: kVTCompressionPropertyKey_ColorPrimaries,
                                 value: kCVImageBufferColorPrimaries_ITU_R_709_2)
        _ = VTSessionSetProperty(session, key: kVTCompressionPropertyKey_TransferFunction,
                                 value: kCVImageBufferTransferFunction_ITU_R_709_2)
        _ = VTSessionSetProperty(session, key: kVTCompressionPropertyKey_YCbCrMatrix,
                                 value: kCVImageBufferYCbCrMatrix_ITU_R_709_2)
        guard VTCompressionSessionPrepareToEncodeFrames(session) == noErr else { throw failed }

        let clipSeconds = loops == 1 && minimumDuration + 0.5 < duration.seconds
            ? min(duration.seconds, max(minimumDuration + 0.25, 2.25))
            : duration.seconds
        var frames = 0
        try Task.checkCancellation()
        let reader = try AVAssetReader(asset: asset)
        if clipSeconds < duration.seconds {
            reader.timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: clipSeconds, preferredTimescale: 600))
        }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw failed }
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? failed }
        while let sample = output.copyNextSampleBuffer() {
            if frames % 60 == 0 { try Task.checkCancellation() }
            guard let pixelBuffer = CMSampleBufferGetImageBuffer(sample) else { continue }
            let pts = CMSampleBufferGetPresentationTimeStamp(sample)
            var frameDuration = CMSampleBufferGetDuration(sample)
            if !frameDuration.isValid || frameDuration == .zero {
                frameDuration = CMTime(seconds: 1 / fps, preferredTimescale: 600)
            }
            guard VTCompressionSessionEncodeFrame(session, imageBuffer: pixelBuffer,
                presentationTimeStamp: pts, duration: frameDuration, frameProperties: nil,
                sourceFrameRefcon: nil, infoFlagsOut: nil) == noErr else { throw failed }
            frames += 1
            if frames % 60 == 0 {
                let sourceTime = CMSampleBufferGetPresentationTimeStamp(sample).seconds
                let fraction = sourceTime.isFinite ? min(1, max(0, sourceTime / clipSeconds)) : 0
                progress(min(0.95, fraction * 0.95))
            }
            if writer.hasFailed { reader.cancelReading(); throw failed }
        }
        guard reader.status == .completed else { throw reader.error ?? failed }
        guard frames > 0, VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid) == noErr else {
            throw failed
        }
        progress(0.97)
        try writer.finish(loops: loops, nominalDuration: CMTime(seconds: clipSeconds, preferredTimescale: 600))
        progress(0.99)
    }

    /// Check the sample-group boxes used by macOS's aerial renderer without
    /// loading a multi-hundred-megabyte movie into memory.
    static func hasTemporalGroups(_ url: URL) throws -> Bool {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var groups = Set<String>()
        var tail = Data()
        while let chunk = try handle.read(upToCount: 1_048_576), !chunk.isEmpty {
            let bytes = [UInt8](tail + chunk)
            if bytes.count >= 16 {
                for index in 0..<(bytes.count - 15) {
                    let box = String(bytes: bytes[(index + 4)..<(index + 8)], encoding: .ascii)
                    guard box == "sgpd" || box == "csgm" else { continue }
                    let kind = String(bytes: bytes[(index + 12)..<(index + 16)], encoding: .ascii)
                    if kind == "tscl" || kind == "tsas" { groups.insert("\(box!):\(kind!)") }
                }
            }
            tail = Data(bytes.suffix(16))
        }
        return ["sgpd:tscl", "sgpd:tsas", "csgm:tscl", "csgm:tsas"].allSatisfy(groups.contains)
    }

    private final class SampleWriter {
        let destination: URL
        let transform: CGAffineTransform
        let recordForLooping: Bool
        let fallbackFPS: Double
        let lock = NSLock()
        var writer: AVAssetWriter?
        var input: AVAssetWriterInput?
        var error: Error?
        var sampleCount = 0
        var recordedSamples: [CMSampleBuffer] = []
        var minTimestamp = CMTime.invalid
        var maxEndTimestamp = CMTime.invalid
        var hasFailed: Bool { lock.lock(); defer { lock.unlock() }; return error != nil }

        init(destination: URL, transform: CGAffineTransform, recordForLooping: Bool, fallbackFPS: Double) {
            self.destination = destination
            self.transform = transform
            self.recordForLooping = recordForLooping
            self.fallbackFPS = fallbackFPS
        }

        func receive(status: OSStatus, sample: CMSampleBuffer?) {
            lock.lock()
            defer { lock.unlock() }
            guard error == nil else { return }
            guard status == noErr, let sample, CMSampleBufferDataIsReady(sample) else {
                error = TemporalVideoEncoder.failed; return
            }
            do {
                if writer == nil {
                    guard let format = CMSampleBufferGetFormatDescription(sample) else { throw TemporalVideoEncoder.failed }
                    let writer = try AVAssetWriter(outputURL: destination, fileType: .mov)
                    let input = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: format)
                    input.expectsMediaDataInRealTime = false
                    input.transform = transform
                    guard writer.canAdd(input) else { throw TemporalVideoEncoder.failed }
                    writer.add(input)
                    guard writer.startWriting() else { throw writer.error ?? TemporalVideoEncoder.failed }
                    writer.startSession(atSourceTime: CMSampleBufferGetPresentationTimeStamp(sample))
                    self.writer = writer
                    self.input = input
                }
                guard let writer, let input else { throw TemporalVideoEncoder.failed }
                while !input.isReadyForMoreMediaData {
                    if writer.status == .failed { throw writer.error ?? TemporalVideoEncoder.failed }
                    usleep(500)
                }
                guard input.append(sample) else { throw writer.error ?? TemporalVideoEncoder.failed }
                sampleCount += 1
                if recordForLooping {
                    recordedSamples.append(sample)
                    let pts = CMSampleBufferGetPresentationTimeStamp(sample)
                    let dts = CMSampleBufferGetDecodeTimeStamp(sample)
                    var dur = CMSampleBufferGetDuration(sample)
                    if !dur.isValid || dur <= .zero {
                        dur = CMTime(seconds: 1.0 / fallbackFPS, preferredTimescale: 600)
                    }
                    if pts.isValid {
                        minTimestamp = minTimestamp.isValid ? CMTimeMinimum(minTimestamp, pts) : pts
                        let end = pts + dur
                        maxEndTimestamp = maxEndTimestamp.isValid ? CMTimeMaximum(maxEndTimestamp, end) : end
                    }
                    if dts.isValid {
                        minTimestamp = minTimestamp.isValid ? CMTimeMinimum(minTimestamp, dts) : dts
                        let end = dts + dur
                        maxEndTimestamp = maxEndTimestamp.isValid ? CMTimeMaximum(maxEndTimestamp, end) : end
                    }
                }
            } catch { self.error = error }
        }

        func finish(loops: Int, nominalDuration: CMTime) throws {
            lock.lock()
            let failure = error, writer = writer, input = input, count = sampleCount
            let recorded = recordedSamples
            let minTS = minTimestamp
            let maxEndTS = maxEndTimestamp
            recordedSamples.removeAll(keepingCapacity: false)
            lock.unlock()
            if let failure { throw failure }
            guard let writer, let input, count > 0 else { throw TemporalVideoEncoder.failed }
            if loops > 1, !recorded.isEmpty {
                let measuredSpan = (minTS.isValid && maxEndTS.isValid) ? (maxEndTS - minTS) : nominalDuration
                let stride = CMTimeMaximum(nominalDuration, measuredSpan)
                for loop in 1..<loops {
                    let offset = CMTimeMultiply(stride, multiplier: Int32(loop))
                    for sample in recorded {
                        var entryCount: CMItemCount = 0
                        CMSampleBufferGetSampleTimingInfoArray(sample, entryCount: 0, arrayToFill: nil, entriesNeededOut: &entryCount)
                        var timings = Array(repeating: CMSampleTimingInfo(), count: max(1, entryCount))
                        guard CMSampleBufferGetSampleTimingInfoArray(sample, entryCount: timings.count, arrayToFill: &timings, entriesNeededOut: &entryCount) == noErr else {
                            throw TemporalVideoEncoder.failed
                        }
                        for i in 0..<timings.count {
                            if timings[i].presentationTimeStamp.isValid {
                                timings[i].presentationTimeStamp = timings[i].presentationTimeStamp + offset
                            }
                            if timings[i].decodeTimeStamp.isValid {
                                timings[i].decodeTimeStamp = timings[i].decodeTimeStamp + offset
                            }
                        }
                        var copy: CMSampleBuffer?
                        guard CMSampleBufferCreateCopyWithNewTiming(
                            allocator: kCFAllocatorDefault,
                            sampleBuffer: sample,
                            sampleTimingEntryCount: timings.count,
                            sampleTimingArray: &timings,
                            sampleBufferOut: &copy
                        ) == noErr, let copy else {
                            throw TemporalVideoEncoder.failed
                        }
                        while !input.isReadyForMoreMediaData {
                            if writer.status == .failed { throw writer.error ?? TemporalVideoEncoder.failed }
                            usleep(500)
                        }
                        guard input.append(copy) else { throw writer.error ?? TemporalVideoEncoder.failed }
                    }
                }
            }
            input.markAsFinished()
            let semaphore = DispatchSemaphore(value: 0)
            writer.finishWriting { semaphore.signal() }
            semaphore.wait()
            guard writer.status == .completed else { throw writer.error ?? TemporalVideoEncoder.failed }
        }
    }
}
