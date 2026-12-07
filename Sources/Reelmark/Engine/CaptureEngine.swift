@preconcurrency import AVFoundation
import CoreMedia
import ScreenCaptureKit
import os

enum CaptureError: LocalizedError {
    case noFrames
    case writerFailed(String)
    case unavailable(String)

    var errorDescription: String? {
        switch self {
        case .noFrames: "Nothing was recorded. Check that Reelmark has Screen Recording permission."
        case .writerFailed(let reason): "The recording couldn't be saved. \(reason)"
        case .unavailable(let reason): reason
        }
    }
}

/// Everything the engine needs to know about one recording.
struct CaptureRequest {
    let filter: SCContentFilter
    /// Area to capture, in display points with a top-left origin. `nil` captures the whole filter.
    let sourceRect: CGRect?
    let plan: EncodingPlan
    let fileType: AVFileType
    let outputURL: URL
    let showsCursor: Bool
    let showsClicks: Bool
    let captureSystemAudio: Bool
    let captureMicrophone: Bool
    let microphoneID: String?
    /// System audio is captured but silent until unmuted from the control bar.
    var systemAudioStartsMuted = false
    /// Same for the microphone, when it's captured but "Microphone" was off.
    var microphoneStartsMuted = false
}

/// Captures with ScreenCaptureKit and encodes with AVAssetWriter, so bitrate and codec are under our control.
/// The file is written in 2-second fragments, so a crash only loses the last moment of the recording.
/// All mutable state is only touched on `queue`, which is why it is marked `@unchecked Sendable`.
final class CaptureEngine: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private let request: CaptureRequest
    private let queue = DispatchQueue(label: "dev.satheez.reelmark.capture", qos: .userInteractive)

    private var stream: SCStream?
    private var writer: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var systemAudioInput: AVAssetWriterInput?
    private var micInput: AVAssetWriterInput?

    // Only touched on `queue`.
    private var sessionStarted = false
    private var sessionStart: CMTime = .invalid
    private var lastVideoBuffer: CMSampleBuffer?
    private var lastVideoTime: CMTime = .invalid
    private var isStopping = false
    private var reportedFailure = false

    /// Live audio levels for the control bar's meters.
    let levels = AudioLevelTap()

    /// Muted sources are written as silence, so the audio track keeps running and can be unmuted any time.
    private struct Mutes { var system = false; var microphone = false }
    private let mutes = OSAllocatedUnfairLock(initialState: Mutes())

    func setMuted(_ muted: Bool, _ source: AudioLevelTap.Source) {
        mutes.withLock { m in
            switch source {
            case .system: m.system = muted
            case .microphone: m.microphone = muted
            }
        }
    }

    /// Called on the main queue if capture stops unexpectedly (e.g. the window closed or permission was revoked).
    var onUnexpectedStop: ((Error) -> Void)?

    init(request: CaptureRequest) {
        self.request = request
        super.init()
        setMuted(request.systemAudioStartsMuted, .system)
        setMuted(request.microphoneStartsMuted, .microphone)
    }

    /// Swaps the capture filter while recording, e.g. to let in a window that opened after the start.
    func updateFilter(_ filter: SCContentFilter) async {
        try? await stream?.updateContentFilter(filter)
    }

    // MARK: - Start

    func start() async throws {
        try setUpWriter()
        do {
            try await startStream()
        } catch {
            writer?.cancelWriting()
            try? FileManager.default.removeItem(at: request.outputURL)
            throw error
        }
    }

    private func startStream() async throws {
        let plan = request.plan
        let config = SCStreamConfiguration()
        config.width = Int(plan.pixelSize.width)
        config.height = Int(plan.pixelSize.height)
        if let rect = request.sourceRect { config.sourceRect = rect }
        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(plan.fps))
        config.queueDepth = 6
        config.pixelFormat = kCVPixelFormatType_32BGRA
        // Convert to sRGB so the video looks the same in every player (tagged Rec. 709 below).
        config.colorSpaceName = CGColorSpace.sRGB
        config.showsCursor = request.showsCursor
        config.showMouseClicks = request.showsClicks

        config.capturesAudio = request.captureSystemAudio
        config.excludesCurrentProcessAudio = true
        config.sampleRate = 48_000
        config.channelCount = 2

        config.captureMicrophone = request.captureMicrophone
        if request.captureMicrophone, let id = request.microphoneID {
            config.microphoneCaptureDeviceID = id
        }

        let stream = SCStream(filter: request.filter, configuration: config, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        if request.captureSystemAudio {
            try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
        }
        if request.captureMicrophone {
            try stream.addStreamOutput(self, type: .microphone, sampleHandlerQueue: queue)
        }
        self.stream = stream
        try await stream.startCapture()
    }

    private func setUpWriter() throws {
        let plan = request.plan
        try? FileManager.default.removeItem(at: request.outputURL)
        let writer = try AVAssetWriter(outputURL: request.outputURL, fileType: request.fileType)
        writer.movieFragmentInterval = CMTime(seconds: 2, preferredTimescale: 600)
        writer.shouldOptimizeForNetworkUse = false

        var compression: [String: Any] = [
            AVVideoAverageBitRateKey: plan.bitrate,
            AVVideoExpectedSourceFrameRateKey: plan.fps,
            AVVideoMaxKeyFrameIntervalKey: plan.fps * 2,
            AVVideoAllowFrameReorderingKey: false,
        ]
        if plan.codec == .h264 {
            compression[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel
        }
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: plan.codec.rawValue,
            AVVideoWidthKey: Int(plan.pixelSize.width),
            AVVideoHeightKey: Int(plan.pixelSize.height),
            AVVideoCompressionPropertiesKey: compression,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
        ]
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        video.expectsMediaDataInRealTime = true
        guard writer.canAdd(video) else { throw CaptureError.writerFailed("The video format isn't supported.") }
        writer.add(video)
        videoInput = video

        if request.captureSystemAudio {
            let input = Self.makeAudioInput()
            if writer.canAdd(input) { writer.add(input); systemAudioInput = input }
        }
        if request.captureMicrophone {
            let input = Self.makeAudioInput()
            if writer.canAdd(input) { writer.add(input); micInput = input }
        }

        guard writer.startWriting() else {
            throw CaptureError.writerFailed(writer.error?.localizedDescription ?? "")
        }
        self.writer = writer
    }

    static func aacSettings() -> [String: Any] {
        [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 48_000,
            AVNumberOfChannelsKey: 2,
            AVEncoderBitRateKey: 192_000,
        ]
    }

    private static func makeAudioInput() -> AVAssetWriterInput {
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: aacSettings())
        input.expectsMediaDataInRealTime = true
        return input
    }

    // MARK: - Samples

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard sampleBuffer.isValid, !isStopping, let writer, writer.status == .writing else {
            reportWriterFailureIfNeeded()
            return
        }

        switch type {
        case .screen:
            guard Self.isCompleteFrame(sampleBuffer), let videoInput else { return }
            let pts = sampleBuffer.presentationTimeStamp
            if !sessionStarted {
                writer.startSession(atSourceTime: pts)
                sessionStart = pts
                sessionStarted = true
            }
            if videoInput.isReadyForMoreMediaData, videoInput.append(sampleBuffer) {
                lastVideoBuffer = sampleBuffer
                lastVideoTime = pts
            }
        case .audio:
            handleAudio(sampleBuffer, from: .system, to: systemAudioInput)
        case .microphone:
            handleAudio(sampleBuffer, from: .microphone, to: micInput)
        @unknown default:
            break
        }
    }

    private func handleAudio(_ buffer: CMSampleBuffer, from source: AudioLevelTap.Source, to input: AVAssetWriterInput?) {
        let muted = mutes.withLock { m in source == .system ? m.system : m.microphone }
        if muted {
            if let silence = Self.silenced(buffer) { appendAudio(silence, to: input) }
        } else {
            levels.measure(buffer, from: source)
            appendAudio(buffer, to: input)
        }
    }

    /// The buffer with every sample set to zero, keeping its format and timing so the track stays continuous.
    /// Zeroes the samples in place, which works for any layout; makes a silent copy if that isn't possible.
    private static func silenced(_ buffer: CMSampleBuffer) -> CMSampleBuffer? {
        if let data = CMSampleBufferGetDataBuffer(buffer),
           CMBlockBufferFillDataBytes(with: 0, blockBuffer: data, offsetIntoDestination: 0,
                                      dataLength: CMBlockBufferGetDataLength(data)) == noErr {
            return buffer
        }
        return silentCopy(of: buffer)
    }

    /// Same format, length and timing as `buffer`, but every sample is zero.
    private static func silentCopy(of buffer: CMSampleBuffer) -> CMSampleBuffer? {
        guard let format = CMSampleBufferGetFormatDescription(buffer),
              let source = CMSampleBufferGetDataBuffer(buffer) else { return nil }
        let length = CMBlockBufferGetDataLength(source)
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: length,
                                                 blockAllocator: kCFAllocatorDefault, customBlockSource: nil,
                                                 offsetToData: 0, dataLength: length,
                                                 flags: kCMBlockBufferAssureMemoryNowFlag,
                                                 blockBufferOut: &block) == noErr,
              let block,
              CMBlockBufferFillDataBytes(with: 0, blockBuffer: block, offsetIntoDestination: 0,
                                         dataLength: length) == noErr else { return nil }
        var copy: CMSampleBuffer?
        guard CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: kCFAllocatorDefault, dataBuffer: block, formatDescription: format,
            sampleCount: CMSampleBufferGetNumSamples(buffer),
            presentationTimeStamp: CMSampleBufferGetPresentationTimeStamp(buffer),
            packetDescriptions: nil, sampleBufferOut: &copy) == noErr else { return nil }
        return copy
    }

    private func appendAudio(_ buffer: CMSampleBuffer, to input: AVAssetWriterInput?) {
        guard sessionStarted, let input, input.isReadyForMoreMediaData,
              CMTimeCompare(buffer.presentationTimeStamp, sessionStart) >= 0 else { return }
        _ = input.append(buffer)
    }

    private static func isCompleteFrame(_ buffer: CMSampleBuffer) -> Bool {
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]],
              let raw = attachments.first?[SCStreamFrameInfo.status] as? Int,
              let status = SCFrameStatus(rawValue: raw) else { return false }
        return status == .complete
    }

    private func reportWriterFailureIfNeeded() {
        guard let writer, writer.status == .failed, !reportedFailure, !isStopping else { return }
        reportedFailure = true
        let error = CaptureError.writerFailed(writer.error?.localizedDescription ?? "")
        DispatchQueue.main.async { self.onUnexpectedStop?(error) }
    }

    // MARK: - Stream delegate

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        queue.async {
            guard !self.isStopping else { return }
            DispatchQueue.main.async { self.onUnexpectedStop?(error) }
        }
    }

    // MARK: - Stop

    /// Stops capture and finalises the file. Returns the URL of the finished recording.
    func stop() async throws -> URL {
        let endTime = CMClockGetTime(CMClockGetHostTimeClock())
        try? await stream?.stopCapture()
        stream = nil

        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            queue.async { self.finish(at: endTime, continuation: cont) }
        }

        if request.captureSystemAudio && request.captureMicrophone {
            // System audio and mic arrive as two streams; combine them into one track so every player hears both.
            try await AudioMixer.mergeAudioTracks(in: request.outputURL, fileType: request.fileType)
        }
        return request.outputURL
    }

    private func finish(at endTime: CMTime, continuation: CheckedContinuation<Void, Error>) {
        isStopping = true
        guard let writer, sessionStarted, writer.status == .writing else {
            let failure = writer?.error
            writer?.cancelWriting()
            try? FileManager.default.removeItem(at: request.outputURL)
            continuation.resume(throwing: failure.map { CaptureError.writerFailed($0.localizedDescription) } ?? CaptureError.noFrames)
            return
        }

        // ScreenCaptureKit only sends frames when something changes. Repeat the last frame at the
        // stop time so a still screen at the end isn't cut off.
        if let last = lastVideoBuffer, let videoInput, CMTimeCompare(endTime, lastVideoTime) > 0,
           videoInput.isReadyForMoreMediaData {
            var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: endTime, decodeTimeStamp: .invalid)
            var copy: CMSampleBuffer?
            CMSampleBufferCreateCopyWithNewTiming(allocator: kCFAllocatorDefault, sampleBuffer: last,
                                                  sampleTimingEntryCount: 1, sampleTimingArray: &timing,
                                                  sampleBufferOut: &copy)
            if let copy { _ = videoInput.append(copy) }
        }
        lastVideoBuffer = nil

        videoInput?.markAsFinished()
        systemAudioInput?.markAsFinished()
        micInput?.markAsFinished()
        writer.endSession(atSourceTime: endTime)
        writer.finishWriting {
            if writer.status == .completed {
                continuation.resume()
            } else {
                continuation.resume(throwing: CaptureError.writerFailed(writer.error?.localizedDescription ?? ""))
            }
        }
    }

    /// Stops capture and deletes the partial file.
    func cancel() async {
        try? await stream?.stopCapture()
        stream = nil
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            queue.async {
                self.isStopping = true
                self.lastVideoBuffer = nil
                if self.writer?.status == .writing { self.writer?.cancelWriting() }
                try? FileManager.default.removeItem(at: self.request.outputURL)
                cont.resume()
            }
        }
    }
}
