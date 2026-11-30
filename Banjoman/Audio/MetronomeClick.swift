import AVFoundation

/// Synthesises the two metronome click sounds at runtime, so the app ships no
/// WAV resources (and no bundle-loading failure mode). Short percussive tones
/// with a fast attack and exponential decay — no external dependencies.
public enum MetronomeClickFactory {
    /// Length of one click sample, in seconds. Well inside the shortest click
    /// interval the engine can produce at 300 BPM sixteenths (50 ms).
    public static let duration: TimeInterval = 0.035

    /// Accented (downbeat) click pitch.
    public static let accentFrequency: Double = 1568.0   // G6
    /// Unaccented click pitch — a lower, duller tick.
    public static let normalFrequency: Double = 1046.5   // C6

    /// Builds a mono float buffer in `format` containing one click.
    /// Returns nil only if the format is not a standard deinterleaved float format
    /// or the buffer allocation fails.
    public static func clickBuffer(
        format: AVAudioFormat,
        accented: Bool,
        sampleRate: Double? = nil
    ) -> AVAudioPCMBuffer? {
        let rate = sampleRate ?? format.sampleRate
        guard rate > 0, format.commonFormat == .pcmFormatFloat32, !format.isInterleaved else {
            return nil
        }
        let frameCount = AVAudioFrameCount((duration * rate).rounded())
        guard frameCount > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount),
              let channel = buffer.floatChannelData?[0] else { return nil }

        buffer.frameLength = frameCount

        let frequency = accented ? accentFrequency : normalFrequency
        let peak: Float = accented ? 0.9 : 0.55
        // 1.5 ms attack ramp kills the click-pop at buffer edges.
        let attackFrames = max(1.0, 0.0015 * rate)
        let decayRate = 250.0   // e^{-250t}: ~-90 dB by the end of the buffer

        for frame in 0..<Int(frameCount) {
            let t = Double(frame) / rate
            let attack = min(1.0, Double(frame) / attackFrames)
            let envelope = attack * exp(-decayRate * t)
            // Fundamental plus a quiet octave partial for a woodier tick.
            let sample = sin(2 * .pi * frequency * t) + 0.25 * sin(4 * .pi * frequency * t)
            channel[frame] = peak * Float(sample * envelope) / 1.25
        }

        return buffer
    }
}
