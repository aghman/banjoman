import AVFoundation
import Foundation

/// Sample-accurate metronome built on `AVAudioPlayerNode`.
///
/// How drift is prevented
/// ----------------------
/// Every click is scheduled at an absolute sample frame derived from its index:
/// `originFrame + round(index * secondsPerClick * sampleRate)`. The scheduler
/// never adds an interval to the previous click, so rounding error is bounded at
/// half a sample for the whole run and cannot accumulate. A look-ahead timer
/// (50 ms) queues clips up to 1 s in advance, which keeps the player's queue
/// full without scheduling anything behind the render head.
///
/// Threading
/// ---------
/// All mutable state is guarded by `lock`. Every call into AVFoundation (engine
/// start/stop, buffer scheduling, volume) happens on the private serial
/// `queue`. `onBeat`/`onError` are delivered on the main queue.
///
/// Typical use:
/// ```swift
/// let metronome = MetronomeEngine()
/// metronome.timeSignature = .threeFour
/// metronome.subdivision = .triplet
/// metronome.bpm = 96
/// try metronome.start()
/// ...
/// metronome.stop()
/// ```
public final class MetronomeEngine {

    // MARK: - Tunables

    /// How far ahead of the render head clicks are scheduled.
    public static let lookAhead: TimeInterval = 1.0
    /// Scheduler wake-up interval.
    public static let schedulerInterval: TimeInterval = 0.05
    /// Silence between pressing start and the first click.
    public static let startLead: TimeInterval = 0.06

    // MARK: - Public configuration

    /// Tempo in beats per minute, clamped to `MetronomeTiming.bpmRange` (20–300).
    /// Changing this while running re-anchors the click grid at the next click.
    public var bpm: Double {
        get { locked { _timing.bpm } }
        set { updateTiming { current in MetronomeTiming(bpm: newValue, timeSignature: current.timeSignature, subdivision: current.subdivision) } }
    }

    public var timeSignature: MetronomeTimeSignature {
        get { locked { _timing.timeSignature } }
        set { updateTiming { current in MetronomeTiming(bpm: current.bpm, timeSignature: newValue, subdivision: current.subdivision) } }
    }

    public var subdivision: MetronomeSubdivision {
        get { locked { _timing.subdivision } }
        set { updateTiming { current in MetronomeTiming(bpm: current.bpm, timeSignature: current.timeSignature, subdivision: newValue) } }
    }

    /// When false every click uses the unaccented sample.
    public var accentDownbeat: Bool {
        get { locked { _accentDownbeat } }
        set {
            locked { _accentDownbeat = newValue }
            queue.async { [weak self] in self?.reanchorIfRunning() }
        }
    }

    /// 0…1 output level.
    public var volume: Float {
        get { locked { _volume } }
        set {
            let clamped = min(max(newValue, 0), 1)
            locked { _volume = clamped }
            queue.async { [weak self] in
                guard let self else { return }
                self.player.volume = self.locked { self._volume }
            }
        }
    }

    public var isRunning: Bool { locked { _isRunning } }

    /// Current timing model (clamped, ready for display).
    public var timing: MetronomeTiming { locked { _timing } }

    /// The position that is sounding right now, or nil when stopped / not yet
    /// rendered. Safe to poll from a UI timer.
    public var currentPosition: MetronomePosition? {
        guard let playhead = currentPlayheadFrame() else { return nil }
        return locked { () -> MetronomePosition? in
            guard _isRunning, _originFrame >= 0, playhead >= _originFrame else { return nil }
            let elapsed = Double(playhead - _originFrame) / sampleRate
            return _timing.position(forClickIndex: _timing.clickIndex(atTime: elapsed))
        }
    }

    /// Called on the main queue once per click boundary with the click that
    /// just became current. Drive the beat indicator from this, not from a
    /// free-running `Timer`.
    public var onBeat: ((MetronomePosition) -> Void)? {
        get { locked { _onBeat } }
        set { locked { _onBeat = newValue } }
    }

    // MARK: - Audio

    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let queue = DispatchQueue(label: "com.banjoman.metronome.scheduler", qos: .userInteractive)
    private let lock = NSLock()

    private let sampleRate: Double
    private let format: AVAudioFormat
    private let accentBuffer: AVAudioPCMBuffer
    private let normalBuffer: AVAudioPCMBuffer

    // MARK: - Lock-guarded state

    private var _timing: MetronomeTiming
    private var _accentDownbeat = true
    private var _volume: Float = 0.8
    private var _isRunning = false
    /// Sample frame (player timeline) of click index 0. -1 until the first render.
    private var _originFrame: Int64 = -1
    private var _nextClickIndex: Int64 = 0
    private var _lastReportedClickIndex: Int64 = -1
    private var _onBeat: ((MetronomePosition) -> Void)?
    private var _timer: DispatchSourceTimer?

    // MARK: - Lifecycle

    /// - Parameter sampleRate: omit to use the output device's rate.
    public init(
        bpm: Double = 120,
        timeSignature: MetronomeTimeSignature = .fourFour,
        subdivision: MetronomeSubdivision = .quarter,
        sampleRate: Double? = nil
    ) {
        let hardwareRate = sampleRate ?? engine.mainMixerNode.outputFormat(forBus: 0).sampleRate
        let rate = hardwareRate > 0 ? hardwareRate : 44_100
        guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
              let accent = MetronomeClickFactory.clickBuffer(format: format, accented: true, sampleRate: rate),
              let normal = MetronomeClickFactory.clickBuffer(format: format, accented: false, sampleRate: rate) else {
            preconditionFailure("MetronomeEngine: could not build click buffers at \(rate) Hz")
        }
        self.sampleRate = rate
        self.format = format
        self.accentBuffer = accent
        self.normalBuffer = normal
        self._timing = MetronomeTiming(bpm: bpm, timeSignature: timeSignature, subdivision: subdivision)
        self._accentDownbeat = true

        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        player.volume = _volume
    }

    deinit {
        _timer?.cancel()
        player.stop()
        engine.stop()
    }

    // MARK: - Transport

    public func start() throws {
        var shouldStart = false
        locked {
            if !_isRunning {
                _isRunning = true
                _originFrame = -1
                _nextClickIndex = 0
                _lastReportedClickIndex = -1
                shouldStart = true
            }
        }
        guard shouldStart else { return }

        do {
            try queue.sync { try self.beginPlayback() }
        } catch {
            locked { _isRunning = false }
            throw error
        }
    }

    public func stop() {
        let wasRunning = locked { () -> Bool in
            let running = _isRunning
            _isRunning = false
            _originFrame = -1
            _nextClickIndex = 0
            _lastReportedClickIndex = -1
            return running
        }
        guard wasRunning else { return }
        queue.sync {
            self._timer?.cancel()
            self._timer = nil
            self.player.stop()
            self.engine.stop()
        }
    }

    /// Starts when stopped, stops when running.
    public func toggle() throws {
        if isRunning { stop() } else { try start() }
    }

    // MARK: - Scheduling (queue only)

    private func beginPlayback() throws {
        if !engine.isRunning {
            engine.prepare()
            try engine.start()
        }
        player.volume = locked { _volume }
        player.play()
        startTimer()
    }

    private func startTimer() {
        _timer?.cancel()
        let timer = DispatchSource.makeTimerSource(flags: [], queue: queue)
        timer.schedule(deadline: .now(), repeating: Self.schedulerInterval, leeway: .milliseconds(5))
        timer.setEventHandler { [weak self] in self?.tick() }
        _timer = timer
        timer.resume()
    }

    private func tick() {
        guard locked({ _isRunning }) else { return }
        guard let playhead = currentPlayheadFrame() else { return }

        let (origin, timing, accentDownbeat, nextIndex) = locked {
            if _originFrame < 0 {
                // Clocks exist now: anchor the grid just after the render head.
                _originFrame = playhead + Int64(Self.startLead * sampleRate)
            }
            return (_originFrame, _timing, _accentDownbeat, _nextClickIndex)
        }

        let horizon = playhead + Int64(Self.lookAhead * sampleRate)
        var index = nextIndex
        // Terminates because the click interval is bounded below (300 BPM
        // sixteenths = 50 ms) and the horizon is fixed for this tick.
        while origin + timing.frameOffset(forClickIndex: index, sampleRate: sampleRate) <= horizon {
            let frame = origin + timing.frameOffset(forClickIndex: index, sampleRate: sampleRate)
            if frame >= playhead {
                let accented = accentDownbeat && timing.isAccent(clickIndex: index)
                player.scheduleBuffer(
                    accented ? accentBuffer : normalBuffer,
                    at: AVAudioTime(sampleTime: frame, atRate: sampleRate),
                    options: [],
                    completionHandler: nil
                )
            }
            index += 1
        }
        locked { _nextClickIndex = index }

        reportPosition(playhead: playhead, origin: origin, timing: timing)
    }

    private func reportPosition(playhead: Int64, origin: Int64, timing: MetronomeTiming) {
        guard playhead >= origin else { return }
        let elapsed = Double(playhead - origin) / sampleRate
        let playedIndex = timing.clickIndex(atTime: elapsed)
        let lastReported = locked { _lastReportedClickIndex }
        guard playedIndex > lastReported else { return }
        let handler = locked { () -> ((MetronomePosition) -> Void)? in
            _lastReportedClickIndex = playedIndex
            return _onBeat
        }
        guard let handler else { return }
        let position = timing.position(forClickIndex: playedIndex)
        DispatchQueue.main.async { handler(position) }
    }

    /// Re-anchors the click grid after a configuration change without losing the
    /// current bar/beat. Clicks already queued in the player are discarded — the
    /// look-ahead is only one second, so the musical restart is immediate.
    private func reanchorIfRunning() {
        guard locked({ _isRunning }), let playhead = currentPlayheadFrame() else { return }
        let (origin, timing) = locked { (_originFrame, _timing) }
        var nextIndex: Int64 = 0
        if origin >= 0, playhead >= origin {
            let elapsed = Double(playhead - origin) / sampleRate
            let position = timing.position(forClickIndex: timing.clickIndex(atTime: elapsed))
            nextIndex = timing.continuingIndex(after: position)
        }
        player.stop()      // clears queued buffers
        player.play()
        locked {
            _originFrame = -1              // re-established on the next tick
            _nextClickIndex = nextIndex
            _lastReportedClickIndex = nextIndex - 1
        }
    }

    private func updateTiming(_ mutate: (MetronomeTiming) -> MetronomeTiming) {
        let changed = locked { () -> Bool in
            let next = mutate(_timing)
            guard next != _timing else { return false }
            _timing = next
            return true
        }
        guard changed else { return }
        queue.async { [weak self] in self?.reanchorIfRunning() }
    }

    // MARK: - Helpers

    private func currentPlayheadFrame() -> Int64? {
        guard let nodeTime = player.lastRenderTime, nodeTime.isSampleTimeValid,
              let playerTime = player.playerTime(forNodeTime: nodeTime) else { return nil }
        return playerTime.sampleTime
    }

    @discardableResult
    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }
}
