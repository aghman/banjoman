# Banjoman — Requirements & Feature Scope

A Mac-native app to help banjo players tune, read music, and learn.

## User Stories

### Tuning
1. **Quick Tune** — As a player, I want to open the app and see my tuning status immediately so I can tune before practice without delay.
2. **Multiple Tunings** — As a player who uses Open G, Double C, Sawmill, and Open D, I want to select my tuning preset and see per-string targets so I don't have to remember each tuning's notes.
3. **Visual Feedback** — As a player, I want a clear needle/indicator showing how sharp or flat I am per string, with a color change when I'm in tune.
4. **Automatic String Detection** — As a player, I want the tuner to detect which string I'm plucking so I don't have to manually select strings.
5. **Manual Mode** — As a player restringing or drastically retuning, I want to lock onto one string so the tuner doesn't jump to the wrong target.
6. **Reference Pitch** — As a player tuning by ear or matching a group, I want a reference tone I can play back for any string.
7. **Concert Pitch Adjustment** — As a player who sometimes tunes to A=432Hz or other references, I want to set the base frequency.

### Music Display & Playback
8. **Tab View** — As a player, I want to see banjo tablature (with proper 5th-string handling) so I can learn new songs.
9. **Standard Notation** — As a player learning theory, I want to optionally view standard notation above the tab.
10. **MIDI/audio Playback** — As a player, I want to hear how a piece sounds with adjustable tempo so I can learn it at my own pace.
11. **Loop & Slow Down** — As a player working on a difficult passage, I want to select measures and loop them at reduced speed without changing pitch.
12. **Fretboard Display** — As a visual learner, I want to see notes highlighted on a virtual fretboard as they play.
13. **Chord Diagrams** — As a player, I want chord diagrams embedded in the music so I can see fingerings at a glance.
14. **Import** — As a player with existing music, I want to import TEF (Tabledit), MusicXML, and Guitar Pro files.
15. **Library** — As a player with many songs, I want to browse, search, and organize my music library.

### Learning
16. **Structured Lessons** — As a beginner/intermediate player, I want progressive lessons covering rudiments, rolls, chords, and songs.
17. **Practice Tracking** — As a player, I want to log practice time, track which exercises I've completed, and see my streak.
18. **Play-Along Scoring** — As a player, I want the app to listen and score my timing/accuracy so I know where I need work.
19. **Metronome** — As a player, I want a built-in metronome with tap tempo, time signatures, and subdivisions.
20. **Custom Practice Lists** — As a player, I want to build my own practice playlist from existing exercises and imported songs.
21. **Progress Reports** — As a player, I want to see charts of my improvement over time (accuracy, tempo milestones, practice frequency).

## Feature Scope by Module

### Module A: Tuner
- Microphone access with real-time pitch detection
- Preset tunings: Open G (gDGBD), Double C (gCGCD), Sawmill (gDGCD), Open D (f#DF#AD)
- Custom tuning editor (per-string note + octave)
- Auto-detect string vs. manual lock
- Visual: large cents needle, note name, string number, color zones (red/yellow/green)
- In-tune confirmation tone
- Reference tone playback per tuning
- A4 reference adjustment (415–466 Hz)
- Works offline

### Module B: Music Library & Playback
- Tablature renderer with correct 5th-string handling (shorter string, different spacing)
- Standard notation overlay option
- MIDI-based playback with variable tempo (20–300 BPM)
- Loop selection by measure/beat
- Virtual fretboard animation synced to playback
- Chord diagram renderer
- Import: .tef (Tabledit), .musicxml, .gp5/.gpx (Guitar Pro), .mid
- Library browser with search, sort, folders/tags

### Module C: Learning
- Bult-in lesson packs (rudiments → rolls → chords → songs)
- Mic-based play-along accuracy scoring
- Metronome: tap tempo, 2/4 through 12/8, subdivisions, accents
- Practice log: date, duration, exercises, notes
- Practice streak tracking
- Custom practice playlist builder
- Progress dashboard: accuracy over time, tempo milestones, weekly practice hours

## Non-Functional Requirements
- **Platorm**: macOS native (SwiftUI), Apple Silicon Macs
- **Offline-first**: core features (tuner, metronome, playback, library) work without internet
- **Accessibility**: VoiceOver support for tuner feedback, keyboard navigation
- **Privacy**: microphone data stays on-device; no cloud upload without opt-in
- **Perfomance**: pitch detection <10ms latency; tab rendering <200ms for typical song

## Out of Scope (v1)
- Multi-instrument support (banjo only)
- Cloud sync / multi-device
- Social features (sharing scores, leaderboards)
- Video lessons
- Backing tracks
- Sheet music notation editor (read/view only in v1; import from existing tools)