# Banjoman UI Wireframes — v1

## Design Principles
- macOS native SwiftUI, sidebar + content layout.
- Offline-first, low visual noise, high contrast for tuner.
- Color scheme: banjo wood + amber. Dark mode default.

### Color Scheme
- Primary: Warm wood #8B5A2B (sidebar, accents)
- Accent: Amber #F5A623 (in-tune, active)
- Neutrals: Dark #1E1E1E bg, #2A2A2A panels, #E6E6E6 text
- Status: Green #4CAF50 in-tune, Yellow #FFC107 near, Red #F44336 flat/sharp
- Text: #E6E6E6 primary, #9A9A9A secondary

## 1. Dashboard
Layout: Sidebar nav left, main pane right.

Sidebar (200pt):
- Banjoman logo top
- Nav: Dashboard, Tuner, Library, Lessons, Metronome
- Quick access: Recent songs, Practice streak

Main:
Top bar: Search, A4 reference picker (415-466 Hz), Settings

Grid:
- Practice summary card: Hours this week, streak, accuracy trend (Swift Charts)
- Quick Tune button → opens Tuner
- Recent imports
- Next lesson recommendation

Interactions:
- Click Tuner button → push Tuner view
- Drag cards to reorder (future)
- Click chart → opens Progress report

## 2. Tuner View
Full-width layout, minimal chrome.

Top: Tuning preset picker (Open G, Double C, Sawmill, Open D, Custom) + A4 slider + Ref tone button + Manual lock toggle

Center:
Five columns (strings 5→1):
- String number, target note
- Large cents needle / meter (-50 to +50 cents)
- Color band: red/yellow/green
- In-tune confirmation pulse

Auto-detect indicator top-right: "Listening... String 3 detected"

Bottom: Reference tone playback per string (play/stop), Concert pitch slider

Interactions:
- Pluck → auto-detect updates needle, color changes
- Tap string column → manual lock
- Tap Ref button → plays sine, mutes mic 2s
- Swipe preset → updates targets instantly

## 3. Music Library
Sidebar left: Library filters (All, Folders, Tags, Tunings)
Main: Table + preview

Table columns: Title, Artist, Tuning, Difficulty, Last Played

Toolbar: Import button, New Folder, Search, Sort

Selection:
- Single click → preview pane right: tab preview, chord diagram, play/pause
- Double click → opens Player view

Preview pane:
- Mini tab scroll (AudioKit/Tablature)
- MIDI play controls: play/pause, tempo slider 20-300 BPM, loop range
- Fretboard mini view

Interactions:
- Import drag-drop .tef/.musicxml/.gp5/.mid
- Tag edit inline
- Right-click → Add to Practice Playlist

## 4. Lesson Pages
Navigation tabs: Lessons, Practice Log, Progress

Lessons:
List of modules: Rudiments → Rolls → Chords → Songs
Card per lesson: title, progress %, time estimate
Detail view: markdown content, embedded tab, metronome, play-along

Practice Log:
Table: date, duration, exercises, notes
Add entry modal

Progress:
Swift Charts: accuracy over time, tempo milestones, weekly hours
Filters by exercise/module

Play-Along Scoring:
Full-screen tab + fretboard animation synced
Score overlay: timing accuracy %, note accuracy %
Metronome controls top-right

Interactions:
- Start lesson → opens player with play-along scoring enabled
- Tap metronome → tap tempo, time signature picker
- Log practice → auto-logs duration on close

## Interaction Patterns
- Sidebar persistent, content resizable
- SwiftUI sheets for modals: Tuning editor, Import, Settings
- Haptic feedback on in-tune
- Keyboard nav: Cmd+1-4 switches modules
- Dark mode default, respects system

## Notes for Implementation
- Use SwiftUI @Observable view models, GRDB ValueObservation
- Tuner view: large font for readability, minimal latency UI updates
- Library search uses GRDB FTS5
