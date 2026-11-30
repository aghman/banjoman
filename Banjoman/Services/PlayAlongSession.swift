import Foundation

/// Collects pitch readings for one play-along run and scores them.
///
/// The class is an actor because readings arrive on the pitch engine's own
/// queue while the UI polls for a running score. Times are recorded relative to
/// the moment the run started, so the scorer never sees wall-clock dates.
actor PlayAlongSession {

    let notes: [PlayAlongNote]
    let configuration: PlayAlongScoringConfiguration

    private let startedAt: Date
    private let clock: @Sendable () -> Date
    private var observations: [PlayAlongObservation] = []
    /// Last score and the observation count it was computed from, so polling
    /// between pitch readings does not re-run the matcher.
    private var cachedScore: PlayAlongScore?
    private var cachedObservationCount = 0

    /// - Parameter clock: source of "now". Tests inject a moved-by-hand clock;
    ///   production uses `Date.init`.
    init(
        notes: [PlayAlongNote],
        configuration: PlayAlongScoringConfiguration = PlayAlongScoringConfiguration(),
        startedAt: Date = Date(),
        clock: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.notes = notes
        self.configuration = configuration
        self.startedAt = startedAt
        self.clock = clock
    }

    /// Records a reading at a time relative to the run start.
    func record(frequency: Double, at time: TimeInterval) {
        guard frequency > 0 else { return }
        observations.append(PlayAlongObservation(time: time, frequency: frequency))
    }

    /// Records a reading stamped from the injected clock.
    func record(frequency: Double) {
        record(frequency: frequency, at: clock().timeIntervalSince(startedAt))
    }

    /// Running score over everything heard so far; safe to poll during a run.
    func currentScore() -> PlayAlongScore {
        if let cachedScore, cachedObservationCount == observations.count {
            return cachedScore
        }
        let score = PlayAlongScorer.score(
            expected: notes,
            observations: observations,
            configuration: configuration)
        cachedScore = score
        cachedObservationCount = observations.count
        return score
    }

    /// Final score. The session keeps its readings, so this can be called more
    /// than once (a completion handler and an explicit stop).
    func finish() -> PlayAlongScore {
        currentScore()
    }

    var observationCount: Int { observations.count }
}
