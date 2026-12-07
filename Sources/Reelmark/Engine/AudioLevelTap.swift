import CoreAudio
import Foundation
import CoreMedia
import os

/// Measures how loud the recorded audio is, for the meters in the control bar.
/// Written from the capture queue, read from the main thread, so the values sit behind a lock.
final class AudioLevelTap: @unchecked Sendable {
    enum Source { case system, microphone }

    /// Reported for a source that sent nothing, or only digital silence, since the last read.
    static let silence: Float = -120

    private struct Peaks { var system: Float = -120; var microphone: Float = -120 }
    private let peaks = OSAllocatedUnfairLock(initialState: Peaks())

    /// Called on the capture queue for every audio buffer.
    func measure(_ buffer: CMSampleBuffer, from source: Source) {
        guard let level = Self.level(of: buffer) else { return }
        peaks.withLock { p in
            switch source {
            case .system: p.system = max(p.system, level)
            case .microphone: p.microphone = max(p.microphone, level)
            }
        }
    }

    /// Loudest level per source since the last call, in dBFS (0 is full scale), then resets.
    func take() -> (system: Float, microphone: Float) {
        peaks.withLock { p in
            defer { p = Peaks() }
            return (p.system, p.microphone)
        }
    }

    /// RMS level of the buffer in dBFS.
    private static func level(of buffer: CMSampleBuffer) -> Float? {
        guard let description = buffer.formatDescription,
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee else { return nil }
        let isFloat = asbd.mFormatFlags & kAudioFormatFlagIsFloat != 0
        let bits = asbd.mBitsPerChannel

        let meanSquare: Float? = try? buffer.withAudioBufferList { list, _ in
            var sum: Float = 0
            var count = 0
            for audioBuffer in list {
                guard let data = audioBuffer.mData else { continue }
                let bytes = Int(audioBuffer.mDataByteSize)
                if isFloat && bits == 32 {
                    let samples = data.assumingMemoryBound(to: Float.self)
                    let n = bytes / MemoryLayout<Float>.size
                    for i in 0..<n { sum += samples[i] * samples[i] }
                    count += n
                } else if !isFloat && bits == 16 {
                    let samples = data.assumingMemoryBound(to: Int16.self)
                    let n = bytes / MemoryLayout<Int16>.size
                    for i in 0..<n {
                        let s = Float(samples[i]) / Float(Int16.max)
                        sum += s * s
                    }
                    count += n
                }
            }
            return count > 0 ? sum / Float(count) : 0
        }
        guard let meanSquare else { return nil }

        let rms = meanSquare.squareRoot()
        guard rms > 0 else { return silence }
        return max(20 * log10(rms), silence)
    }
}
