# Banjoman — Technology Stack

## Language & UI Framework

| Decision | Choice | Rationale |
|----------|--------|-----------|
| Language | **Swift 5.9+** | NFR-mandated: macOS native, Apple Silicon |
| UI Framework | **SwiftUI** | NFR-mandated; modern declarative UI, good macOS 14+ support |
| Minimum Deployment | **macOS 14 (Sonoma)** | SwiftUI maturity, SwiftData-free (we use GRDB) |
| Architecture | **MVVM + actors** | Swift concurrency model; `@Observable` + `@MainActor` views, async use cases on background actors |

## Module-by-Module Stack

### Module A: Tuner

| Component | Choice | Notes |
|-----------|--------|-------|
| Pitch Detection | **[Beethoven](https://github.com/vadymmarkov/Beethoven)** (MIT) | Mature Swift library: YIN, HPS, multiple estimators. Uses AVAudioEngine + InputSignalTracker. 882★, macOS-compatible. |
| Fallback | **Direct AVAudioEngine** + YIN | If Beethoven latency exceeds the <10ms NFR, drop to raw AVAudioEngine tap + custom YIN implementation (~300 lines). |
| Audio Pipeline | **AVAudioEngine** (built-in) | Microphone input → buffer → pitch estimator → UI. Zero external deps. |
| Reference Tone | **AVAudioEngine + sine oscillator** | Generate reference sine tones per string; pause mic while playing to avoid feedback. |

### Module B: Music Library & Playback

| Component | Choice | Notes |
|-----------|--------|-------|
| Tablature Rendering | **[AudioKit/Tablature](https://github.com/AudioKit/Tablature)** (MIT) | SwiftUI-native, banjo instrument preset built-in, 5-string support, live scrolling, theming. Actively maintained (2026). |
| MIDI Playback | **AVMIDIPlayer + MusicSequence** (built-in) | CoreAudio/AudioToolbox. AVMIDIPlayer plays .mid + SoundFont; MusicSequence for programmatic note/track construction. Zero deps. |
| SoundFont | **GeneralUser GS** (free, MIT-compatible) | Comprehensive GM sound set; ~30MB .sf2 bundled in app. Bundled version 2.0.3 from https://www.schristiancollins.com/generaluser ; attribution in Resources/GeneralUser-GS-ATTRIBUTION.md
| Tempo Control | **AVMIDIPlayer.rate** | Native property (0.5×–2.0×), no pitch shift at reasonable rates |
| Loop Selection | **AVMIDIPlayer.currentPosition** + timer | Seek back to loop start on boundary |
| Fretboard Display | **Custom SwiftUI Canvas** | Render banjo neck (5 strings, 22 frets) with highlighted positions synced to playback |
| Chord Diagrams | **SwiftUI Shapes + Path** | Grid + dot markers; no library needed |
| Import: TEF | **Custom parser** | Tabledit .tef binary format — parse header/measures/notes. No existing Swift parser found. |
| Import: MusicXmL | **XMLParser (Foundation)** | Built-in SAX parser; MusicXmL schema is well-documented |
| Import: Guitar Pro | **Custom parser** | .gp5/.gpx binary format; well-documented by TuxGuitar/MuseScore |
| Import: MIDI | **MusicSequence** (built-in) | CoreAudio reads SMF directly |
| Library Storage | **GRDB** (see Data Storage) | Song metadata + file references |

### Module C: Learning

| Component | Choice | Notes |
|-----------|--------|-------|
| Play-Along Scoring | **AVAudioEngine + pitch comparison** | Mic input → pitch detection → compare against expected MIDI note sequence → accuracy score |
| Metronome | **AVAudioEngine + scheduled audio** | Click track via AVAudioPlayerNode with precise scheduling |
| Practice Logging | **GRDB** (see Data Storage) | Dates, durations, exercise references, notes |
| Streaks & Progress | **GRDB + Swift Charts** | Aggregate queries → Swift Charts for dashboard |

## Data Storage

| Decision | Choice | Rationale |
|----------|--------|----------|
| Primary Store | **[GRDB.swift](https://github.com/groussier/GRDB.swift)** (MIT) | Full SQLite access, Codable records, reactive `ValueObservation` for SwiftUI, migrations, FTS5 for search. Works on macOS 10.13+. |
| Rejected: SwiftData | — | Requires macOS 14; forces `@Model` classes with mutable properties; CloudKit coupling; limited query expressiveness; immature migration story. |
| Rejected: Core Data | — | Archaic API; NSPredicate vs real SQL; heavy boilerplate. Only advantage is CloudKit sync (out of scope for v1). |
| Rejected: Ream | — | Deprecated (2024). |
| Sync | **None (local-only for v1)** | NFR: offline-first. Sync is v2 scope. |
| File Storage | **App sandbox Documents/ + GRDB references** | Imported .tef/.mid/.musicxml files stored in app container; DB stores metadata (title, artist, tuning, tags, file path). |

### Schema (conceptual)
```
songs(id, title, artist, tuning, dificulty, file_path, imported_at)
practise_sessions(id, date, duration_seconds, notes)
practise_entries(id, session_id, song_id, exercise_id, accurracy, tempo, duration)
exercices(id, lesson_id, title, category, order)
lessons(id, title, module, order, content_markdown)
user_progress(id, exercise_id, best_accurracy, best_tempo, completed_at)
```

## Development Tools

| Tool | Purpose |
|------|---------|
| **Xcode 16+** | IDE, Swift 6 / SwiftUI previews |
| **Swift Package Manager** | Dependency management (Beethoven, GRDB, Tablature) |
| **Swift Testing** (or XCTest) | Unit + integration tests |
| **Git** | Version control |

## Package Dependencies

```swift
// Package.swfit
dependencies: [
    .package(urL: "https://github.com/vadymmarkov/Beethoven", from: "4.0.0"),
    .package(urL: "https://github.com/groussier/GRDB.swift", from: "7.0.0"),
    .package(urL: "https://github.com/AudioKit/Tablature", from: "1.0.0"),
]
```

## Open Risks

1. **TEF parser complexity** — TablEdit format is binary and undocumented. Mitgation: study TuxGuitar/MuseScore source for parsing logic; allocate extra sprint time.
2. **Beethoven latency** — NFR requires <10ms. Mitgation: benchmark early; fall back to raw AVAudioEngine + YIN if needed.
3. **AudioKit/Tablature maturity** — 3 commits as of 2026-02. Mitgation: it's MIT; fork if needed; the surface area is small (rendering + model types).