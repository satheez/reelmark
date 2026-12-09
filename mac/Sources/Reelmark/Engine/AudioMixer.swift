@preconcurrency import AVFoundation

/// After a recording with both system audio and the microphone, the file holds two audio tracks.
/// Many players only play the first one, so this mixes them into a single AAC track.
/// Video is copied without re-encoding, so this takes a few seconds even for long recordings.
enum AudioMixer {
    static func mergeAudioTracks(in url: URL, fileType: AVFileType) async throws {
        let asset = AVURLAsset(url: url)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        guard audioTracks.count > 1,
              let videoTrack = try await asset.loadTracks(withMediaType: .video).first else { return }
        let videoFormat = try await videoTrack.load(.formatDescriptions).first

        let reader = try AVAssetReader(asset: asset)
        let videoOut = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: nil)
        videoOut.alwaysCopiesSampleData = false
        reader.add(videoOut)

        let pcm: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 48_000,
            AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
        let audioOut = AVAssetReaderAudioMixOutput(audioTracks: audioTracks, audioSettings: pcm)
        audioOut.alwaysCopiesSampleData = false
        reader.add(audioOut)

        let tempURL = url.deletingLastPathComponent()
            .appendingPathComponent(".reelmark-\(UUID().uuidString).\(url.pathExtension)")
        let writer = try AVAssetWriter(outputURL: tempURL, fileType: fileType)
        let videoIn = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: videoFormat)
        let audioIn = AVAssetWriterInput(mediaType: .audio, outputSettings: CaptureEngine.aacSettings())
        writer.add(videoIn)
        writer.add(audioIn)

        guard reader.startReading() else { throw reader.error ?? CaptureError.writerFailed("Couldn't read the recording.") }
        guard writer.startWriting() else { throw writer.error ?? CaptureError.writerFailed("Couldn't write the recording.") }
        writer.startSession(atSourceTime: .zero)

        await withTaskGroup(of: Void.self) { group in
            group.addTask { await Self.pump(from: videoOut, to: videoIn, label: "video") }
            group.addTask { await Self.pump(from: audioOut, to: audioIn, label: "audio") }
        }

        if reader.status == .failed {
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: tempURL)
            throw reader.error ?? CaptureError.writerFailed("Couldn't mix the audio.")
        }

        await writer.finishWriting()
        guard writer.status == .completed else {
            try? FileManager.default.removeItem(at: tempURL)
            throw writer.error ?? CaptureError.writerFailed("Couldn't mix the audio.")
        }
        _ = try FileManager.default.replaceItemAt(url, withItemAt: tempURL)
    }

    private static func pump(from output: AVAssetReaderOutput, to input: AVAssetWriterInput, label: String) async {
        let queue = DispatchQueue(label: "dev.satheez.reelmark.mix.\(label)")
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            var finished = false
            input.requestMediaDataWhenReady(on: queue) {
                guard !finished else { return }
                while input.isReadyForMoreMediaData {
                    guard let buffer = output.copyNextSampleBuffer(), input.append(buffer) else {
                        finished = true
                        input.markAsFinished()
                        cont.resume()
                        return
                    }
                }
            }
        }
    }
}
