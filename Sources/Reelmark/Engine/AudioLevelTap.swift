import CoreAudio
import Foundation
import CoreMedia
import os

/// Measures how loud the recorded audio is, for the meters in the control bar.
/// Written from the capture queue, read from the main thread, so the values sit behind a lock.
final class AudioLevelTap: @unchecked Sendable {
    enum Source { case system, microphone }

    private struct Peaks { var system: Float = 0; var microphone: Float = 0 }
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

    /// Loudest level (0...1) per source since the last call, then resets.
    func take() -> (system: Float, microphone: Float) {
        peaks.withLock { p in
            defer { p = Peaks() }
            return (p.system, p.microphone)
        }
    }

    /// RMS level of the buffer mapped from -55 dBFS...-6 dBFS to 0...1, so speech fills the meter nicely.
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
        guard rms > 0 else { return 0 }
        let db = 20 * log10(rms)
        let floor: Float = -55, ceiling: Float = -6
        return min(max((db - floor) / (ceiling - floor), 0), 1)
    }
}
