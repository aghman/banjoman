import Foundation
import SwiftUI

/// Palette for the fretboard canvas, from the app theme (ARCHITECTURE.md
/// "Color Scheme"), mirroring `TablatureTheme`.
struct FretboardTheme: Equatable {
    /// Panel behind the neck — `BG panel`.
    let panel: Color
    /// Neck wood — `Primary` wood tint.
    let wood: Color
    /// Fret wires — `Text dim`.
    let wire: Color
    /// Strings that are not sounding — dim metal.
    let stringIdle: Color
    /// Strings currently carrying a sounding note — `Accent`.
    let stringActive: Color
    /// Sounding-position dot fill — `Accent` amber.
    let marker: Color
    /// Label on a sounding dot.
    let markerLabel: Color
    /// Inlay dots.
    let inlay: Color

    static let dark = FretboardTheme(
        panel: Color(hex: "2A2A2A"),
        wood: Color(hex: "8B5A2B"),
        wire: Color(hex: "9A9A9A").opacity(0.7),
        stringIdle: Color(hex: "E6E6E6").opacity(0.45),
        stringActive: Color(hex: "F5A623"),
        marker: Color(hex: "F5A623"),
        markerLabel: Color(hex: "1E1E1E"),
        inlay: Color(hex: "E6E6E6").opacity(0.25))
}

/// State behind the animated fretboard (ban-3pc.2).
///
/// Owns the drawable events (fretted positions over time) and the anchored
/// playback clock, but no clock of its own: the host view reports the player's
/// published position, and each animation frame asks `frame(at:)` for the
/// interpolated state. That is what keeps the highlight inside one frame of the
/// sounding notes — the 0.1 s player tick anchors the clock, the display frame
/// reads it — and keeps the fretboard, the tab and the audio on one timeline.
@MainActor
@Observable
final class FretboardViewModel {

    // MARK: - Published state

    /// Positions to light, in time order.
    private(set) var events: [FretboardEvent] = []
    /// The anchored playback clock. Public and observable so a hosted-view test
    /// can prove the view's change handlers really re-anchor it.
    private(set) var clock = FretboardClock()
    /// Neutral notice when the source has notes but none can be fretted.
    private(set) var notice: String?

    // MARK: - Configuration

    /// Tuning used when fretting play-along expected notes.
    var tuning: Tuning = .openG {
        didSet { if oldValue != tuning, !pendingExpectedNotes.isEmpty { fretPendingNotes() } }
    }
    /// Colors for the renderer.
    var theme = FretboardTheme.dark
    /// Normalized neck geometry.
    var geometry = FretboardGeometry()

    // MARK: - Private

    /// Expected notes awaiting fretting (play-along source).
    private var pendingExpectedNotes: [PlayAlongNote] = []

    // MARK: - Sources

    /// Load the fretted tablature document the tab view already renders.
    /// `nil` clears the board and its clock (a stopped player publishes no
    /// document); a replacement document keeps the clock, because it is the
    /// same timeline re-fretted — e.g. a tuning change mid-playback.
    func load(document: TablatureDocument?) {
        pendingExpectedNotes = []
        guard let document else {
            events = []
            notice = nil
            clock = FretboardClock()
            return
        }
        events = document.notes.enumerated().map { index, note in
            FretboardEvent(id: index, note: note)
        }
        notice = events.isEmpty && !document.notes.isEmpty
            ? "No tab positions fit this fretboard."
            : nil
    }

    /// Fret raw expected notes (play-along path, no tab document). Notes off
    /// the instrument are skipped — a position that does not exist cannot be
    /// highlighted, and the drop is surfaced as a notice, not silence: the
    /// count-bearing form covers partial drops too, where a silent board is
    /// wrong just quieter (ban-x1n).
    /// Tuning changes arrive through the `tuning` property's `didSet`, so this
    /// stays one fretting pass per load (review rev-20261130-082751-5086 NIT).
    func load(expectedNotes: [PlayAlongNote]) {
        pendingExpectedNotes = expectedNotes
        fretPendingNotes()
    }

    private func fretPendingNotes() {
        var fretted: [FretboardEvent] = []
        fretted.reserveCapacity(pendingExpectedNotes.count)
        for (index, note) in pendingExpectedNotes.enumerated() {
            if let event = FretboardEvent(id: index, note: note, tuning: tuning) {
                fretted.append(event)
            }
        }
        events = fretted
        let dropped = pendingExpectedNotes.count - fretted.count
        if dropped == 0 {
            notice = nil
        } else if fretted.isEmpty {
            notice = "No expected notes fit this fretboard."
        } else {
            notice = "\(dropped) of \(pendingExpectedNotes.count) expected notes "
                + "do not fit this fretboard."
        }
    }

    // MARK: - Playback sync

    /// Re-anchor the clock to a freshly published player position.
    ///
    /// Called from the host view's change handlers on every position tick, seek
    /// and transport change — the one sync path, mirroring
    /// `TablatureViewModel.sync(to:viewportWidth:)`.
    func sync(to position: TimeInterval, isPlaying: Bool, rate: Double,
              at now: Date = Date()) {
        clock.reanchor(to: position, isPlaying: isPlaying, rate: rate, at: now)
    }

    /// Play/pause flipped without a position change: freeze (or resume) at the
    /// interpolated time rather than the stale tick value.
    ///
    /// Idempotent and commutative with `sync(to:isPlaying:rate:)` (review
    /// rev-20261130-082751-5086 MINOR): transport flips publish a new position
    /// too, and SwiftUI does not order handlers across nesting, so both writers
    /// can land in either sequence. Skipping when the state already matches (a
    /// paused clock's `time(now:)` is just its position — no re-anchor, no
    /// visible rewind) makes the two orders converge on the same point.
    func setPlaying(_ isPlaying: Bool, at now: Date = Date()) {
        guard clock.isPlaying != isPlaying else { return }
        clock.freeze(at: now)
        clock.isPlaying = isPlaying
        clock.anchoredAt = now
    }

    /// Tempo flipped without a position change: `setTempo` publishes no tick,
    /// so this is the only path that keeps the interpolation from running at
    /// the old rate until the next position arrives (ban-x1n). Folds the
    /// interpolated point into the anchor first, so the new rate applies from
    /// where the music actually is.
    func setRate(_ rate: Double, at now: Date = Date()) {
        clock.applyRate(rate, at: now)
    }

    /// Arm/disarm the loop clamp: extrapolation stops at `end` until the wrap
    /// tick re-anchors at the loop start (ban-x1n; the exactness of the wrap
    /// itself is ban-9af.7). `nil` clears it — a cleared or incomplete loop
    /// range must not leave the board pinned.
    func setLoopEnd(_ end: TimeInterval?) {
        clock.loopEnd = end
    }

    /// The frame to draw at wall time `now`. Pure read: it never mutates, so a
    /// `TimelineView` closure can call it during a view update safely.
    func frame(at now: Date) -> FretboardFrame {
        FretboardFrame(time: clock.time(now: now),
                       markers: events.markers(at: clock.time(now: now),
                                               geometry: geometry))
    }

    /// The frame for an explicit timeline time, bypassing the clock — the
    /// seek/paused path tests and hosts share with the renderer.
    func frame(atTime time: TimeInterval) -> FretboardFrame {
        FretboardFrame(time: time, markers: events.markers(at: time, geometry: geometry))
    }

    /// Drop everything (player stopped).
    func clear() {
        events = []
        pendingExpectedNotes = []
        notice = nil
        clock = FretboardClock()
    }
}
