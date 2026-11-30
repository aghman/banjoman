import Foundation

/// View model behind `MetronomeView` (ban-959.2).
///
/// Ownership matters here: `BanjomanApp` holds this model, not the view, so
/// switching to another sidebar module and back cannot stop the click track
/// or reset the settings. Settings additionally mirror into `UserDefaults`,
/// so even a freshly created model restores the last state.
///
/// All audio is delegated to `MetronomeEngine` (ban-959.1). This class only
/// translates UI intent into engine configuration, clamps inputs, and
/// republishes the engine's `onBeat` callback as observable state. The
/// engine is created lazily on first start, so pure state (tap tempo,
/// persistence, clamping) is testable without touching audio hardware.
@MainActor
@Observable
final class MetronomeViewModel {

    // MARK: - Observable state

    private(set) var bpm: Double
    private(set) var timeSignature: MetronomeTimeSignature
    private(set) var subdivision: MetronomeSubdivision
    private(set) var accentDownbeat: Bool
    /// Output level 0…1.
    private(set) var volume: Double
    private(set) var isRunning = false
    /// Beat currently sounding while running; nil when stopped.
    private(set) var currentPosition: MetronomePosition?
    private(set) var errorMessage: String?

    // MARK: - View conveniences

    var beatCount: Int { timeSignature.beats }
    var displayBPM: Int { Int(bpm.rounded()) }
    /// Beat number (1-based) the indicator should light, nil when stopped.
    var activeBeat: Int? { isRunning ? currentPosition?.beat : nil }
    var isDownbeatActive: Bool { isRunning && (currentPosition?.isDownbeat ?? false) }

    // MARK: - Dependencies

    private let defaults: UserDefaults
    private let engineFactory: () -> MetronomeEngine
    private var engine: MetronomeEngine?
    private var tapTempo = TapTempo()

    /// Namespaced keys — UserDefaults is process-global.
    private enum Keys {
        static let bpm = "Metronome.bpm"
        static let timeSignature = "Metronome.timeSignature"
        static let subdivision = "Metronome.subdivision"
        static let accentDownbeat = "Metronome.accentDownbeat"
        static let volume = "Metronome.volume"
    }

    init(
        defaults: UserDefaults = .standard,
        engineFactory: @escaping () -> MetronomeEngine = { MetronomeEngine() }
    ) {
        self.defaults = defaults
        self.engineFactory = engineFactory

        // Restore persisted settings; fall back to 120 BPM, 4/4, quarters,
        // accent on, 80% volume.
        let storedBPM = defaults.double(forKey: Keys.bpm)
        bpm = storedBPM > 0 ? MetronomeTiming.clamp(storedBPM) : 120
        timeSignature = (defaults.string(forKey: Keys.timeSignature).flatMap(Self.decodeSignature)) ?? .fourFour
        let storedSub = defaults.object(forKey: Keys.subdivision) as? Int
        subdivision = storedSub.flatMap(MetronomeSubdivision.init(rawValue:)) ?? .quarter
        accentDownbeat = defaults.object(forKey: Keys.accentDownbeat) as? Bool ?? true
        let storedVolume = defaults.object(forKey: Keys.volume) as? Double
        volume = min(max(storedVolume ?? 0.8, 0), 1)
    }

    // NOTE: no deinit teardown — the model is app-owned and lives for the
    // process lifetime, and Swift 5.9 forbids touching MainActor-isolated
    // stored properties from a nonisolated deinit. `stop()` is the teardown.

    // MARK: - Transport

    /// Backs the Start/Stop button and the Space keyboard shortcut.
    func toggleRunning() {
        if isRunning { stop() } else { start() }
    }

    func start() {
        guard !isRunning else { return }
        let metronome = engine ?? engineFactory()
        engine = metronome
        metronome.bpm = bpm
        metronome.timeSignature = timeSignature
        metronome.subdivision = subdivision
        metronome.accentDownbeat = accentDownbeat
        metronome.volume = Float(volume)
        metronome.onBeat = { [weak self] position in
            // onBeat arrives on the main queue; hop into the MainActor.
            Task { @MainActor in self?.handleBeat(position) }
        }
        do {
            try metronome.start()
            isRunning = true
            errorMessage = nil
        } catch {
            metronome.onBeat = nil
            isRunning = false
            currentPosition = nil
            errorMessage = "Metronome audio unavailable — check the output device."
        }
    }

    func stop() {
        engine?.stop()
        engine?.onBeat = nil
        isRunning = false
        currentPosition = nil
    }

    private func handleBeat(_ position: MetronomePosition) {
        guard isRunning else { return }
        currentPosition = position
    }

    // MARK: - Configuration

    /// Manual tempo change (slider, stepper). Invalidates the tap sequence:
    /// the next estimate must come from taps after the change.
    func setBPM(_ value: Double) {
        applyBPM(value)
        tapTempo.reset()
    }

    private func applyBPM(_ value: Double) {
        let clamped = MetronomeTiming.clamp(value)
        bpm = clamped
        engine?.bpm = clamped
        persist()
    }

    func setTimeSignature(_ signature: MetronomeTimeSignature) {
        guard signature != timeSignature else { return }
        timeSignature = signature
        engine?.timeSignature = signature
        persist()
    }

    func setSubdivision(_ newSubdivision: MetronomeSubdivision) {
        guard newSubdivision != subdivision else { return }
        subdivision = newSubdivision
        engine?.subdivision = newSubdivision
        persist()
    }

    func setAccentDownbeat(_ on: Bool) {
        accentDownbeat = on
        engine?.accentDownbeat = on
        persist()
    }

    func setVolume(_ value: Double) {
        let clamped = min(max(value, 0), 1)
        volume = clamped
        engine?.volume = Float(clamped)
        persist()
    }

    // MARK: - Tap tempo

    /// Registers a tap (the time parameter exists for deterministic tests).
    /// A steady tap yields an estimate within ±2 BPM; the first tap of a
    /// sequence yields nothing and leaves the tempo alone.
    func registerTap(at date: Date = Date()) {
        if let estimate = tapTempo.tap(at: date.timeIntervalSinceReferenceDate) {
            // Deliberately applyBPM, not setBPM: tapping must not reset the
            // sequence that just produced the estimate.
            applyBPM(estimate)
        }
    }

    // MARK: - Persistence

    private func persist() {
        defaults.set(bpm, forKey: Keys.bpm)
        defaults.set("\(timeSignature.beats)/\(timeSignature.beatUnit)", forKey: Keys.timeSignature)
        defaults.set(subdivision.rawValue, forKey: Keys.subdivision)
        defaults.set(accentDownbeat, forKey: Keys.accentDownbeat)
        defaults.set(volume, forKey: Keys.volume)
    }

    private static func decodeSignature(_ string: String) -> MetronomeTimeSignature? {
        let parts = string.split(separator: "/")
        guard parts.count == 2,
              let beats = Int(parts[0]),
              let beatUnit = Int(parts[1]) else { return nil }
        return MetronomeTimeSignature(beats: beats, beatUnit: beatUnit)
    }
}
