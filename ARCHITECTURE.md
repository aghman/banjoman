# Banjoman — Architecture & High-Level Design

A Mac-native app for banjo tuning, music display, and learning. SwiftUI + MVVM + actors, macOS 14+.

## Architecture Overview

```
┌─────────────────────────────────────────────────────────┐
│  Presentation Layer (SwiftUI)                           │
│  ┌──────────┐ ┌──────────┐ ┌──────────┐ ┌───────────┐ │
│  │ Dashboard│ │  Tuner   │ │ Library  │ │ Lessons   │ │
│  │  View    │ │  View    │ │  View    │ │ Hub View  │ │
│  └──────────┘ └──────────┘ └──────────┘ └───────────┘ │
│       │            │            │             │         │
├───────┼────────────┼────────────┼─────────────┼─────────┤
│  View Model Layer (@Observable, @MainActor)             │
│  ┌──────────┐ ┌──────────┐ ┌──────────┐ ┌───────────┐ │
│  │Dashboard │ │  Tuner   │ │Playback  │ │ Learning  │ │
│  │ViewModel │ │ViewModel │ │ViewModel │ │ ViewModel │ │
│  └──────────┘ └──────────┘ └──────────┘ └───────────┘ │
│       │            │            │             │         │
├───────┼────────────┼────────────┼─────────────┼─────────┤
│  Service Layer (actors, background)                     │
│  ┌──────────┐ ┌──────────┐ ┌──────────┐ ┌───────────┐ │
│  │PitchSvc  │ │ImportSvc │ │PlayAlng  │ │PracticeDB │ │
│  │(Beethoven│ │(TEF/XmL/ │ │Scoring   │ │(GRDB)     │ │
│  │+AVAudio) │ │ MIDI/GP) │ │Svc       │ │           │ │
│  └──────────┘ └──────────┘ └──────────┘ └───────────┘ │
│       │            │            │             │         │
├───────┼────────────┼────────────┼─────────────┼─────────┤
│  Infrastructure                                          │
│  ┌──────────┐ ┌──────────┐ ┌──────────┐               │
│  │AVAudio   │ │AVMIDI    │ │ GRDB     │               │
│  │Engine    │ │Player    │ │ SQLite   │               │
│  └──────────┘ └──────────┘ └──────────┘               │
└─────────────────────────────────────────────────────────┘
```

**Layering rule:** Views own zero logic beyond layout. ViewModels hold `@Observable` state on `@MainActor`. Services run on background actors and communicate via async methods or GRDB's `ValueObservation`.

## Application Shell (built)

`BanjomanApp.swift` implements the root shell:
- `NavigationSplitView` with 200pt sidebar (wood-tinted) and detail pane
- Five sidebar modules: Dashboard, Tuner, Library, Lessons, Metronome
- `Cmd+1`–`Cmd+5` keyboard shortcuts
- Dark mode default, `#1E1E1E` background, `#E6E6E6` / `#9A9A9A` text
- Color scheme: wood `#8B5A2B`, amber `#F5A623`, green/yellow/red status zones

## Completed Modules

### 1. Tuner (Module A)

**ViewModel:** `TunerViewModel` — `@MainActor @Observable`
- `PitchEngine` (Beethoven YIN, 44100 Hz, 2048 buffer) via `PitchEngineDelegate`
- Delegate callbacks arrive on Beethoven's internal queue → dispatched to `@MainActor` via `Task { @MainActor in }`
- `selectedTuning` drives string targets; 4 presets in `Tuning.swift`: Open G, Double C, Sawmill, Open D
- Auto-detect: nearest string within ±600 cents, or `manualLock` override
- `concertA4`: 415–466 Hz slider adjusts all target frequencies via `BanjoString.adjustedFrequency(a4:)`
- Reference tone playback is stubbed (AVAudioEngine sine oscillator — next iteration)

**View:** `TunerView.swift`
- Tuning preset picker, A4 slider, manual lock toggle, reference tone button (disabled)
- Five per-string columns (5th→1st): string label, target note, cents needle, color zone
- Color zones: green (±5¢), yellow (±15¢), red (>±15¢)
- Cents needle via custom `CentsNeedle` shape
- Auto-detect indicator: "Listening... String N detected"

**Model:** `Tuning.swift` — `Tuning`, `BanjoString`, `PitchReading` (Codable value types)

**Risk:** Beethoven latency not yet benchmarked against <10ms NFR. Fallback plan: raw `AVAudioEngine` tap + custom YIN.

**Latency Benchmark (ban-if3.3):**
- Date: 2026-11-30
- Method: Tuna/YIN with 2048 buffer, synthesized input via SimulatorSignalTracker (100 buffers @ 440 Hz), processing-path measurement (buffer→PitchEngine delegate)
- Result: p50≈0.0 ms, p95≈0.0 ms residual (processing path <10 ms NFR), avg≈0.0 ms; buffers measured: 89
- Verdict: PASS for processing path; end-to-end mic→needle latency not measured (requires device audio hardware)
- Note: On-device mic→needle measurement protocol documented for release gate ban-if3.6: hardware loopback with reference tone, AVAudioEngine tap timestamps, 50/95th percentile across 200 notes, measured on-device with wired loopback, no synthetic numbers presented as device input latency

### 2. Music Playback (Module B — partial)

**ViewModel:** `PlaybackViewModel` — `@MainActor @Observable`
- State machine: `idle → stopped → playing ↔ paused`
- `AVMIDIPlayer` + GeneralUser GS SoundFont (`.sf2` bundled in Resources)
- `tempo`: 0.5–2.0× via `AVMIDIPlayer.rate`
- Loop: `setLoopRange(start:end:)` + 0.1s progress timer with boundary seek
- Seek: `seek(to:)` bounds-clamped
- `togglePlayPause()` convenience

**View:** `PlaybackControlsView.swift`
- Transport: play/pause, stop buttons
- Progress bar with drag seek
- Tempo slider
- Loop range controls

**Model:** `Track.swift` — `Track` (id, title, artist, filePath), `PlaybackState` enum

**SoundFont:** Not yet bundled — placeholder code references `GeneralUser GS.sf2` in Resources.

### 3. Dashboard (placeholder)

Stub view with practice summary, quick tune, recent imports placeholders. Will bind to GRDB queries.

## Remaining Modules

### 4. Music Library (Module B — not yet built)

**Scope:** Full music library with import, browse, and playback integration.

**Views needed:**
- `LibraryView` → replace placeholder with real list + preview
- `TrackRow` — table row: title, artist, tuning, difficulty, last played
- `PreviewPane` — mini tab scroll (AudioKit/Tablature), transport, fretboard mini
- `ImportSheet` — drag-drop .tef/.musicxml/.gp5/.mid
- `SearchBar` — GRDB FTS5-backed

**ViewModel:** `LibraryViewModel`
- `@Observable` state: tracks (GRDB `ValueObservation`), search query, selected track, filters
- Import pipeline delegates to `ImportService` actor

**Service:** `ImportService` (actor)
- TEF → custom binary parser → internal `Song` model
- MusicXML → `XMLParser` (Foundation SAX) → internal `Song`
- Guitar Pro → custom parser (`.gp5`/`.gpx`)
- MIDI → `MusicSequence` (CoreAudio)
- All imports → GRDB `songs` table + file copy to sandbox Documents/

**Risk:** TEF binary format is undocumented. Mitigation: study TuxGuitar/MuseScore source; allocate extra sprint time. AudioKit/Tablature has 3 commits — MIT license allows fork.

### 5. Tablature Rendering (Module B — not yet built)

**Library:** AudioKit/Tablature (MIT)
- Banjo instrument preset with 5-string support
- Live scrolling during playback
- Standard notation overlay toggle
- Theming to match wood/amber dark palette

**View:** `TabView` wrapping AudioKit/Tablature's SwiftUI renderer
- Binds to `PlaybackViewModel` position for live scroll sync
- Overlay: SwiftUI toggle for standard notation

**Fretboard:** Custom `Canvas` view
- 5 strings × 22 frets, rendered as a banjo neck
- Highlights notes synced to playback position
- 5th string visually distinguished (shorter, starts at 5th fret)

**Chord Diagrams:** Custom `Shape` + `Path`
- Grid with dot markers for finger positions
- Rendered inline in lesson content

### 6. Learning Hub (Module C — not yet built)

**Views needed:**
- `LessonsHubView` — tab bar: Lessons | Practice Log | Progress
- `ModuleBrowserView` — module cards (Rudiments, Rolls, Chords, Songs) with progress %
- `LessonListView` — lesson list per module with lock/unlock state
- `LessonDetailView` — markdown content + embedded tab + "Start Play-Along" button
- `QuizSheet` — multiple-choice quiz at lesson end
- `PlayAlongView` — full-screen: tab + fretboard + scoring overlay + metronome
- `PracticeLogView` — table + add-entry modal
- `ProgressView` — Swift Charts: accuracy trend, tempo milestones, weekly hours

**ViewModel:** `LearningViewModel`
- Tracks lesson progress (Locked → InProgress → Completed state machine)
- 80% unlock gates per module (Rudiments → Rolls → Chords → Songs)
- GRDB-backed: `lessons`, `exercices`, `user_progress` tables
- Seeds from `Resources/seed_data.json` (22 lessons, 67 quiz questions)

**Service:** `PlayAlongService` (actor)
- `AVAudioEngine` mic input → pitch detection → compare against expected MIDI sequence
- Scoring: note accuracy %, timing accuracy %, combined score
- Syncs with `PlaybackViewModel` for playback position

### 7. Metronome (Module C — not yet built)

**View:** `MetronomeView`
- Tap tempo button
- Time signature picker (2/4–12/8 + custom)
- Subdivision selector (quarter, eighth, triplet, sixteenth)
- Accent pattern (first beat emphasis)
- BPM slider + numeric input

**Service:** `MetronomeService`
- `AVAudioPlayerNode` with precise scheduling (sample-accurate)
- Click samples: accented + unaccented (synthesized or bundled WAV)

## Data Architecture

### GRDB Schema

```sql
-- From TECH_STACK.md, extended for learning content
songs (
    id INTEGER PRIMARY KEY,
    title TEXT NOT NULL,
    artist TEXT,
    tuning TEXT,           -- e.g. "Open G", "Double C"
    difficulty INTEGER,     -- 1-5
    file_path TEXT,          -- relative to app sandbox Documents/
    file_format TEXT,        -- "tef", "musicxmL", "gp5", "mid"
    imported_at DATETIME,
    last_played_at DATETIME,
    tags TEXT                 -- JSON array: ["bluegrass","beginner"]
)

lessons (
    id INTEGER PRIMARY KEY,
    title TEXT NOT NULL,
    module TEXT NOT NULL,    -- "rudiments", "rolls", "chords", "songs"
    sort_order INT NOT NULL,
    content_makdown TEXT,    -- full lesson markdown
    est_minutes INT,
    quiz_json TEXT,          -- JSON: [{question, choices[], answer_index}]
    resources_json TEXT       -- JSON: [{label, url}]
)

exercices (
    id INTEGER PRIMARY KEY,
    lesson_id INT REFERENCES lessions(id),
    title TEXT NOT NULL,
    category TEXT,           -- "tab", "ear_training", "chord_progression"
    sort_order INT,
    content_makdown TEXT,
    tab_musicxmL TEXT         -- inline MusicXmL for rendering
)

user_progress (
    exercise_id INT REFERENCES exercices(id),
    lesson_id INT REFERENCES lessions(id),
    completed BOOLEAN DEFAULT 0,
    best_accurracy REAL,     -- 0.0-1.0
    best_tempo REAL,         -- BPM achieved
    completed_at DATETIME
)

practise_sessions (
    id INTEGER PRIMARY KEY,
    date DATE NOT NULL,
    duration_seconds INT,
    notes TEXT
)

practise_entries (
    id INTEGER PRIMARY KEY,
    session_id INT REFERENCES practise_sessions(id),
    song_id INT REFERENCES songs(id),
    exercise_id INT REFERENCES exercices(id),
    accurracy REAL,
    tempo REAL,
    duration_seconds INT
)
```

### Seeding Strategy

First launch: `LearningViewModel` checks `lessons` count. If 0, reads `Resources/seed_data.json` (22 lessons, 67 questions, 4 modules) and inserts via GRDB bulk insert. Progress unlocked by parent module ≥80% completion.

### ValueObservation (reactive SwiftUI)

GRDB `ValueObservation` tracks changes in `songs`, `lessons`, `user_progress` tables and emits updated values on the main actor. Views hold `@Observable` wrappers that subscribe to these observations.

## Import Pipeline

```
User drags file  →  ImportSheet
                        │
                 ┌──────┴──────┐
                 ▼              ▼
           File copy to     Format detect
           sandbox Docs/    (extension)
                 │              │
                 └──────┬──────┘
                        ▼
                 ImportService.import(url:format:)
                        │
        ┌───────┬───────┼───────┬──────┐
        ▼       ▼       ▼       ▼       ▼
      .tef   .musicxmL .gp5  .mid   unsupported
        │       │       │       │       │
   TEFParser  XMLParser GParser MusicSeq  error
        │       │       │       │
        └───────┴───────┼───────┘
                        ▼
                 Internal Song model
                        │
                        ▼
                 GRDB songs.insert(song)
                        │
                        ▼
                 LibraryView updates (ValueObservation)
```

## Navigation Map

```
Sidebar (200pt, persistent)
│
├── Dashboard ──→ Quick Tune → TunerView (auto-switch tab)
│               → Recent imports → LibraryView (select item)
│               → Continue Learning → LessonDetailView
│               → Streak widget → ProgressView
│
├── Tune    ──→ TunerView
│               → Ref tone button (plays sine, mutes mic 2s)
│               → Custom tuning editor (sheet)
│
├── Library ──→ LibraryView
│               → Import (sheet, drag-drop)
│               → Track preview (mini tab + playback)
│               → Double-click → full player with tab
│               → Right-click → Add to Practice Playlist
│
├── Lessons ──→ LessonsHubView (3 sub-tabs)
│   │           ├── Lessons → ModuleBrowser → LessonList → LessonDetail → PlayAlong
│   │           ├── Practice Log → table + add entry modal
│   │           └── Progress → charts (accuracy, tempo, hours)
│
└── Metronome ──→ MetronomeView
```

## Play-Along Scoring Flow

```
1. User opens lesson → taps "Start Play-Along"
2. Full-screen player shows:
   - Tablature + fretboard (synced to AVMIDIPlayer)
   - Scoring overlay: note accuracy %, timing %
   - Metronome controls (top-right)
3. AVMIDIPlayer plays expected notes (MIDI via SoundFont)
4. PlayAlongService actor:
   a. AVMIDIPlayer position → expected note (from MusicSequence)
   b. AVAudioEngine mic tap → pitch detection (YIN)
   c. Compare onset/window → score per note
   d. Emit score updates to @MainActor
5. On completion: save best score to GRDB user_progress
6. If score ≥ threshold → mark exercise complete → check module unlock
```

## Color Scheme (from UI_WIREFRAMES.md)

| Role       | Hex       | Usage                          |
|-----------|-----------|--------------------------------|
| Primary   | `#8B5A2B` | Sidebar accent, section headers |
| Accent    | `#F5A623` | Active/highlight, in-tune pulse |
| BG dark   | `#1E1E1E` | Main background                |
| BG panel  | `#2A2A2A` | Cards, panels, sheets         |
| In-tune   | `#4CAF50` | ±5¢ green zone                |
| Near      | `#FFC107` | ±15¢ yellow zone              |
| Out       | `#F44336` | >±15¢ red zone                |
| Text      | `#E6E6E6` | Primary text                  |
| Text dim  | `#9A9A9A` | Secondary text, placeholders  |

## Package Dependencies

```swift
// Package.swfit (built)
dependencies: [
    .package(urL: "https://github.com/vadymmarkov/Beethoven", from: "4.0.0"),
    .package(urL: "https://github.com/groue/GRDB.swift", from: "7.0.0"),
]
// To add:
// .package(urL: "https://github.com/AudioKit/Tablature", from: "1.0.0"),
```

## Risk Register

| # | Risk | Severity | Mitgation | Owner |
|---|------|----------|----------|-------|
| 1 | Beethoven latency >10ms | High | Benchmark on device; fallback to raw AVEengine + custom YIN (~300 lines) | Tune |
| 2 | TEF parser: undocumented binary | High | Study TuxGuitar/MuseScore source; allocate buffer sprint | Import |
| 3 | AudioKit/Tablature immature (3 commits) | Medium | MIT license → fork if needed; surface area is small | Tab |
| 4 | SoundFont not bundled | Medium | Download GeneralUser GS .sf2, place in Resources/, 30MB | Playback |
| 5 | Play-along scoring accuracy | Medium | Prototype early; may need onset detection beyond simple YIN | Learning |
| 6 | Reference tone feedback loop | Low | Mute mic 2s while playing sine; test on devices | Tune |

## Implementation Status

| Component | Status | Notes |
|-----------|--------|-------|
| App shell + sidebar | ✅ Built | NavigationSplitView, 5 modules, keyboard shortcuts |
| TunerViewModel | ✅ Built | Beethoven YIN, 4 presets, auto/manual, A4 adjustment |
| TunerView | ✅ Built | Cents needle, color zones, string columns |
| PlaybackViewModel | ✅ Built | AVMIDIPlayer, play/pause/stop, tempo, loop, seek |
| PlaybackControlsView | ✅ Built | Transport, progress bar, tempo slider |
| Music Library | � To build | Import pipeline, browse, search, preview |
| Tablature rendering | � To build | AudioKit/Tablature integration |
| Fretboard display | � To build | Custom Canvas view |
| Chord diagrams | � To build | Custom Shapes |
| Learning hub views | � To build | 5+ views, GRDB integration |
| Play-along scoring | � To build | Mic input + pitch comparison |
| Metronome | � To build | AVEPlayerNode scheduled audio |
| GRDB schema + migrations | � To build | Tables defined, not implemented |
| Seed data loading | � To build | seed_data.json exists (22 lessons) |
| SoundFont bundle | � To build | File not yet added to Resources/ |
| File import pipeline | � To build | Parsers + file copy + GRDB insert |
| Dashboard (real) | � To build | Placeholder exists, needs GRDB queries |
| Practice log + progress | � To build | GRDB-backed, Swift Charts |

## Next Implementation Order

1. **GRDB + seed data** — Schema migrations, `seed_data.json` loading, `LearningViewModel` stub
2. **Lessons views** — ModuleBrowser, LessonList, LessonDetail (reads from GRDB)
3. **Music Library** — Import pipeline (start with .mid since `MusicSequence` is built-in), library views
4. **Metronome** — Standalone module, quick win
5. **Play-along scoring** — MVP: mic → pitch → note comparison
6. **Tab rendering** — AudioKit/Tablature integration
7. **Dashboard** — Wire real GRDB queries into placeholder
8. **Polish** — SoundFont bundle, reference tone, accessibility, performance tuning