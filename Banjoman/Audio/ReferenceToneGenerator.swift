import AVFoundation
import Foundation

/// Generates sine reference tones for the tuner, one per banjo string.
///
/// Output-only: owns its own `AVAudioEngine` with an `AVAudioSourceNode` that
/// renders a phase-accumulated sine — it never touches the microphone input
/// node, so the tone path cannot feed itself. The caller (`TunerViewModel`)
/// pauses the mic engine while a tone plays and keeps it muted for
/// `micTailSeconds` afterwards so string/body ring-out is not mistaken for a
/// live pitch (ban-if3.2 feedback mitigation).
///
/// Lifecycle per press: `start(frequency:)` plays for `durationSeconds` with a
/// short linear fade in/out (click-free), then auto-stops. `stop()` fades out
/// early; `cancel()` tears down immediately and silently. `onFinished` fires on
/// the main queue after a natural or `stop()`-initiated finish.
final class ReferenceToneGenerator {

    // MARK: - Tunables

    /// Seconds to keep the mic muted after a tone ends (2s tail).
    static let micTailSeconds: Double = 2.0

    /// Default audible tone length per press.
    static let defaultDurationSeconds: Double = 3.0

    /// Render sample rate; the engine resamples to the output device.
    static let sampleRate: Double = 44100

    /// Linear fade-in / fade-out length, seconds.
    static let fadeSeconds: Double = 0.02

    /// Output amplitude (0…1) — comfortable speaker level, no clipping.
    static let amplitude: Double = 0.5

    /// Called on the main queue when a tone finishes (natural end or `stop()`).
    /// Not called for `cancel()`.
    var onFinished: (() -> Void)?

    private(set) var isPlaying = false
    private(set) var currentFrequency: Double?

    // MARK: - Pure math (unit-testable, no hardware)

    /// Reference tone frequency for a string at a given concert pitch.
    /// Single source of truth: `BanjoString.frequency` scaled by A4/440.
    static func toneFrequency(for string: BanjoString, a4: Double) -> Double {
        string.adjustedFrequency(a4: a4)
    }

    /// Phase advance per sample in cycles. Must stay < 1 (Nyquist) for the
    /// wraparound used in `SineRenderer`.
    static func phaseAdvance(frequency: Double, sampleRate: Double) -> Double {
        frequency / sampleRate
    }

    /// One sine sample for a phase in cycles: 0 → 0, 0.25 → +1, 0.75 → −1.
    static func sineSample(phase: Double) -> Double {
        sin(2 * Double.pi * phase)
    }

    /// Attack/release gain (0…`amplitude`) at absolute frame index.
    /// - rampFrames: linear 0→1 attack over frames [0, rampFrames).
    /// - fadeOutFrom: if set, linear 1→0 release over
    ///   [fadeOutFrom, fadeOutFrom + rampFrames), silence after.
    static func envelope(frame: Int, rampFrames: Int, fadeOutFrom: Int?, amplitude: Double) -> Double {
        var gain = 1.0
        if rampFrames > 0 {
            gain *= min(1.0, Double(frame) / Double(rampFrames))
            if let fadeOutFrom {
                let release = Double(fadeOutFrom + rampFrames - frame) / Double(rampFrames)
                gain *= max(0.0, min(1.0, release))
            }
        } else if let fadeOutFrom, frame >= fadeOutFrom {
            gain = 0.0
        }
        return gain * amplitude
    }

    /// Stateful phase accumulator — the exact math the realtime closure runs.
    struct SineRenderer {
        let advance: Double
        private(set) var phase: Double = 0

        init(frequency: Double, sampleRate: Double) {
            advance = ReferenceToneGenerator.phaseAdvance(frequency: frequency, sampleRate: sampleRate)
        }

        /// Current sample, then advance one frame.
        mutating func next() -> Double {
            defer {
                phase += advance
                if phase >= 1 { phase -= 1 }
            }
            return ReferenceToneGenerator.sineSample(phase: phase)
        }

        /// Offline convenience: `frameCount` unit-amplitude samples.
        mutating func render(frameCount: Int) -> [Float] {
            (0..<frameCount).map { _ in Float(next()) }
        }
    }

    /// Render `frameCount` sine samples at `frequency` — used by tests to
    /// verify zero-crossing frequency against the theoretical pitch.
    static func samples(frequency: Double, sampleRate: Double, frameCount: Int) -> [Float] {
        var renderer = SineRenderer(frequency: frequency, sampleRate: sampleRate)
        return renderer.render(frameCount: frameCount)
    }

    // MARK: - Playback

    /// Start a tone at `frequency` Hz. Returns false (state untouched) for
    /// invalid frequencies or when the audio engine cannot start.
    @discardableResult
    func start(frequency: Double, durationSeconds: Double = defaultDurationSeconds) -> Bool {
        cancel()  // one tone at a time

        guard frequency.isFinite, frequency > 0,
              Self.phaseAdvance(frequency: frequency, sampleRate: Self.sampleRate) < 1 else {
            return false
        }
        guard durationSeconds.isFinite, durationSeconds > 0 else { return false }

        let totalFrames = Int((durationSeconds * Self.sampleRate).rounded())
        let rampFrames = Int((Self.fadeSeconds * Self.sampleRate).rounded())
        let state = PlaybackState(id: UUID(), frequency: frequency,
                                  totalFrames: totalFrames, rampFrames: rampFrames)

        let source = AVAudioSourceNode { [weak self, weak state] _, _, frameCount, audioBufferList -> OSStatus in
            guard let state else { return noErr }
            let frames = Int(frameCount)
            Self.fill(audioBufferList, frameCount: frames, with: state.renderNext(frameCount: frames))
            if state.isFinished, let self {
                self.finishPlayback(sessionID: state.id)
            }
            return noErr
        }

        let format = AVAudioFormat(standardFormatWithSampleRate: Self.sampleRate, channels: 1)
        engine.attach(source)
        engine.connect(source, to: engine.mainMixerNode, format: format)
        do {
            try engine.start()
        } catch {
            engine.detach(source)
            return false
        }

        node = source
        playback = state
        isPlaying = true
        currentFrequency = frequency
        return true
    }

    /// Fade the current tone out over `fadeSeconds`; `onFinished` fires after.
    func stop() {
        playback?.requestFadeOut()
    }

    /// Tear down immediately without calling `onFinished` (view gone, session switch).
    func cancel() {
        isPlaying = false
        currentFrequency = nil
        playback = nil
        engine.stop()
        if let node {
            engine.detach(node)
            self.node = nil
        }
    }

    // MARK: - Realtime state

    /// Reference type: the render closure mutates phase/frame counters.
    /// All fields guarded by one lock (main thread calls `requestFadeOut`,
    /// the render thread calls `renderNext`).
    private final class PlaybackState {
        let id: UUID
        private var renderer: SineRenderer
        private let totalFrames: Int
        private let rampFrames: Int
        private let lock = NSLock()
        private var framesRendered = 0
        private var fadeOutFrom: Int?
        private(set) var isFinished = false

        init(id: UUID, frequency: Double, totalFrames: Int, rampFrames: Int) {
            self.id = id
            renderer = SineRenderer(frequency: frequency, sampleRate: ReferenceToneGenerator.sampleRate)
            self.totalFrames = totalFrames
            self.rampFrames = rampFrames
        }

        /// Request release at the current playback position (main thread).
        func requestFadeOut() {
            lock.lock()
            let frame = max(framesRendered, rampFrames)  // never cut the attack
            if fadeOutFrom == nil || frame < fadeOutFrom! { fadeOutFrom = frame }
            lock.unlock()
        }

        /// Produce the next `frameCount` amplitude-shaped samples.
        func renderNext(frameCount: Int) -> [Double] {
            lock.lock()
            defer { lock.unlock() }

            var out = [Double](repeating: 0, count: frameCount)
            for i in 0..<frameCount {
                let frame = framesRendered + i
                if fadeOutFrom == nil, frame >= totalFrames {
                    fadeOutFrom = frame  // natural end → release, then silence
                }
                let gain = ReferenceToneGenerator.envelope(frame: frame,
                                                           rampFrames: rampFrames,
                                                           fadeOutFrom: fadeOutFrom,
                                                           amplitude: ReferenceToneGenerator.amplitude)
                out[i] = renderer.next() * gain
            }
            framesRendered += frameCount
            if let fadeOutFrom, framesRendered >= fadeOutFrom + rampFrames {
                isFinished = true
            }
            return out
        }
    }

    private let engine = AVAudioEngine()
    private var node: AVAudioSourceNode?
    private var playback: PlaybackState?

    /// Copy rendered frames into every channel of the AudioBufferList.
    private static func fill(_ audioBufferList: UnsafeMutablePointer<AudioBufferList>,
                             frameCount: Int,
                             with samples: [Double]) {
        let buffers = UnsafeMutableAudioBufferListPointer(audioBufferList)
        for buffer in buffers {
            guard let data = buffer.mData else { continue }
            let ptr = data.assumingMemoryBound(to: Float.self)
            for frame in 0..<min(frameCount, samples.count) {
                ptr[frame] = Float(samples[frame])
            }
        }
    }

    /// Envelope closed — tear down on the main queue and notify. The session
    /// id prevents a stale finish from killing a tone started after `cancel()`.
    private func finishPlayback(sessionID: UUID) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isPlaying, self.playback?.id == sessionID else { return }
            let callback = self.onFinished
            self.cancel()          // flips isPlaying → repeat dispatches no-op
            callback?()
        }
    }
}
