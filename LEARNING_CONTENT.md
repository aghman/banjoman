# Banjoman — Learning Content & Navigation Map

## Navigation Architecture

```
Sidebar (persistent, 200pt)
├── Dashboard       → Main dash (streak, quick tune, recent, next lesson)
├── Tuner          → Tuner view (per-string pitch detection)
├── Library        → Music library (imports, tabs, playback)
├── Lessons        → Learning hub (3 sub-tabs)  ←── THIS DOCUMENT
│   ├── Lessons      → Module browser → Lesson detail → Play-along player
│   ├── Practice Log → Log table + add entry
│   └── Progress     → Charts (accurracy, tempo, hours)
└── Metronome      → Standalone metronome (tap tempo, subdivisions)
```

### Navigation paths from main UI into lessons

| Entry point              | Target                            | Trigger                          |
|--------------------------|-----------------------------------|-----------------------------------|
| Dashboard → Next lesson  | Lesson detail (paused resume)     | "Continue Learning" card click   |
| Dashboard → Streak card  | Progress sub-tab, scrolled to streak section | Click streak widget    |
| Lessons tab              | Lessons sub-tab (default)         | Sidebar click                    |
| Lessons → module card    | Module index (list of lessons)    | Click "Rudiments"/"Rolls"/etc  |
| Module → lesson card     | Lesson detail (content + tab)    | Click lesson title              |
| Lesson detail → Play     | Full-screen play-along player     | "Start" button                 |
| Lesson complete          | Lessons sub-tab (next unlocked)   | Auto-dismiss on "Done"         |
| Library → Add to Playlist| Custom practice playlist           | Right-click context menu         |
| Practice playlist → item | Lesson detail or song playback    | Double-click                    |

### Keyboard shortcuts
- `Cmd+1` Dashboard
- `Cmd+2` Tuner
- `Cmd+3` Library
- `Cmd+4` Lessons
- `Cmd+5` Metronome
- `Space` Play/Pause (in player)
- `Cmd+R` Start/stop recording (play-along)

---

## Module Structure

Four progressive modules, each unlocking after 80% of preceding module completed:

```
Rudiments → Rolls → Chords → Songs
(5 lessons)  (6 lessons)  (5 lessons)  (6 lessons)
```

### Progress tracking fields (GRDB)
```
lessons(id, title, module, order, content_makdown, est_minutes, quiz_json, resources_json)
exercices(id, lesson_id, title, category, order, content_makdown, tab_musicxml)
user_progress(exercise_id, lesson_id, completed, best_accurracy, best_tempo, completed_at)
```

---

## Module 1: Rudiments (5 lessons, ~45 min total)

### Lesson 1.1: Parts of the Banjo
**Estimate:** 5 min | **Type:** Read-only

**Content:**
```markdown
# Parts of the Banjo

## The Head
The banjo's head is the drum-like surface across the pot. Traditionally made of calf skin, modern banjos use mylar (Remo heads). The head tension affects tone — tighter = brighter.

## The Pot / Resonator
- **Open-back banjos** — lighter, quieter, mellower. Common in old-time/clawhammer.
- **Resonator banjos** — louder, brighter, projects forward. Standard for bluegrass.

## The Neck
- **Fretboard**: Usually rosewood or ebony, 22 frets.
- **5th string peg**: The short drone string starts at the 5th fret, not the headstock. This is unique to the banjo.
- **Position markers**: Inlays at frets 3, 5, 7, 10, 12, 15, 17.

## The Bridge
A floating maple bridge sits on the head, transferring string vibration. Placement affects intonation — distance from 12th fret to bridge = distance from nut to 12th fret.

## The Tailpiece
Holds string ends. Adjusts downward pressure on bridge (affects volume and tone).

## The Strings
5 strings (from bottom, closest to floor):
- **1st (D)** — highest pitch, plain steel
- **2nd (B)** — plain steel
- **3rd (G)** — plain steel
- **4th (D)** — wound (lowest of the full-length strings)
- **5th (G)** — short drone, plain steel, highest pitch overall

The 5th string is the banjo's signature — a high-pitched drone that doesn't change with freting.
```

**Quiz (3 questions):**
1. Which string is the short drone string? → *(5th string)*
2. What material are modern banjo heads typically made from? → *(Mylar)*
3. How many frets does a standard banjo have? → *(22)*

**Resources:**
- [Deering Banjo Anatomy](htts://www.deeringbanjos.com/pages/banjo-anatomy)
- [Banjo Setup Guide](htts://www.banjohangout.org/lesons/setup/)

---

### Lesson 1.2: How to Hold the Banjo
**Estimate:** 5 min | **Type:** Read + practice

**Content:**
```markdown
# Holding the Banjo

## Seated Position
Sit upright. Rest the pot on your right thigh (for right-handed players). The neck angles slightly up and left, around 30-45° from horizontal. Don't grip — let the banjo sit naturally.

## The Strap
Use a strap even when seated — it keeps the banjo stable. Attach to brackets near the neck and tailpiece. The strap goes over your right shoulder.

## Left Hand
Thumb rests lightly on the back of the neck (not wrapped over the top). Fingertips press strings just behind the frets. Keep fingernails short.

## Right Hand
Rest your forearm on the armrest. Your hand hovers over the head near the bridge. Two styles:

### Three-Finger (Scruggs / Bluegrass)
- Thumb pick on thumb
- Metal fingerpicks on index and middle
- Ring and pinky fingers plant lightly on the head for stability
- Thumb plays 5th, 4th, 3rd strings (downward)
- Index plays 2nd, 1st (upward)
- Middle plays 1st (upward)

### Clawhammer (Old-Time)
- No picks
- Hand forms a loose fist
- Striking: back of middle or index fingernail strikes strings downward
- Thumb catches the 5th string on the upstroke

## Common Mistakes
- Hunching forward → shoulder/back pain
- Death-gripping the neck → slow chord changes
- Resting left palm against neck → muted strings
```

**Quiz (3 questions):**
1. Which fingers plant on the head for three-finger style? → *(Ring and pinky)*
2. True or false: the thumb plays the 5th, 4th, and 3rd strings in Scruggs style. → *(True)*
3. Which shoulder does the strap go over? → *(Right, for right-handed players)*

**Resources:**
- [Jim Pankey — Holding the Banjo](htts://www.youtube.com/wath?v=example) *(search "Jim Pankey beginner banjo")*
- [Brainjo — Proper Posture](htts://www.brainjo.academy)

---

### Lesson 1.3: Reading Banjo Tablature
**Estimate:** 10 min | **Type:** Read + interactive tab

**Content:**
```markdown
# Reading Banjo Tablature

## What is Tab?
Tablature (tab) shows *where* to put your fingers, not what notes to play. Each of the 5 lines represents a banjo string:

```
1st ──────── D (highest full-length string)
2nd ──────── B
3rd ──────── G
4th ──────── D (lowest full-length string)
5th ──────── g (short drone, highest pitch)
```

Numbers on a line = which fret to press. `0` = open string (no fretting).

## Example: G Chord
```
D ───0───│ Open 1st
B ───0───│ Open 2nd
G ───0───│ Open 3rd
D ───0───│ Open 4th
g ───0───│ Open 5th
```
All open strings strummed = G major chord in Open G tuning.

## Example: C Chord
```
D ───2───│ Index finger, 2nd fret
B ───1───│ Middle finger, 1st fret
G ───0───│ Open
D ───2───│ Ring finger, 2nd fret
g ───0───│ Open
```

## Rhythm Notation
- **Quarter note:** space between numbers (1 beat)
- **Eighth note:** numbers closer together (½ beat)
- **Hammer-on:** `h` (e.g., `2h3` = pick 2nd fret, hammer 3rd)
- **Pull-of:** `p` (e.g., `3p2` = pick 3rd fret, pull-off to 2nd)
- **Slide:** `sl` or `/` (e.g., `2/4` = slide from 2nd to 4th fret)
- **Choke/Bend:** `b` (e.g., `2b3` = bend at 2nd fret to pitch of 3rd)

## Reading Exercise
```
D ───0───────0───│───0───────0───│
B ────0───────0──│────0───────0──│
G ─────0─────0───│─────0─────0───│
D ───────────────│───────────────│
g ─0─────0───────│─0─────0───────│
```
This is a forward roll pattern — thumb alternates on 5th string, index and middle play the others.
```

**Quiz (5 questions):**
1. What does `0` mean in banjo tab? → *(Open string — no fretting)*
2. Which line represents the 5th string (short drone)? → *(Bottom line)*
3. What does `2h3` mean? → *(Pick 2nd fret, hammer-on to 3rd fret)*
4. How many beats is an eighth note? → *(½ beat)*
5. What is the Open G chord in tab? → *(All zeros: 00000)*

**Resources:**
- [Banjo Hangout Tab Archive](hts://www.banjohangout.org/tab/)
- [TablEdit Software](hts://www.tabledit.com/)

---

### Lesson 1.4: Tuning Your Banjo
**Estimate:** 10 min | **Type:** Interactive (uses Tuner module)

**Content:**
```markdown
# Tuning Your Banjo

## Open G (Standard Bluegrass)
```
1st: D4 (293.7 Hz)
2nd: B3 (246.9 Hz)
3rd: G3 (196.0 Hz)
4th: D3 (146.8 Hz)
5th: G4 (392.0 Hz)  ←  highest pitch!
```

## Tuning Order
Start with 4th string (lowest), work to 1st, then 5th last:
1. Tune 4th string to D (reference or tuner)
2. Frett 4th string at 5th fret → matches open 3rd string (G)
3. Frett 3rd string at 4th fret → matches open 2nd string (B)
4. Frett 2nd string at 3rd fret → matches open 1st string (D)
5. Frett 5th string at... wait. The 5th string is special.
   - Frett 4th string at 12th fret harmonic → matches 5th string open
   - Or: use the app's built-in tuner — it listens for the 5th string automatically.

## Tips
- New strings stretch — tune, stretch gently, tune again
- Banjos drift in tuning faster than guitars. Re-tune frequently.
- Use the Reference Tone button in the Tuner to hear the target pitch.
- Humidity changes affect the head tension → affects tuning.

## Try the App Tuner
Switch to the Tuner tab (Cmd+2) and pluck each string. The needle should center and turn green when you're in tune.
```

**Quiz (3 questions):**
1. Which tuning has the highest pitch on the banjo? → *(5th string, G4)*
2. What string do you tune first in Open G? → *(4th string)*
3. How do you match the 4th and 3rd strings for tuning? → *(Frett 4th at 5th fret, match open 3rd)*

**Resources:**
- Deering Banjo Tuning Guide *(in-app tuner handles this)*

---

### Lesson 1.5: First Pick Patterns
**Estimate:** 15 min | **Type:** Play-along

**Content:**
```markdown
# First Pick Patterns

## Right Hand Setup
- Thumb pick on thumb
- Metal fingerpick on index (curved to match fingertip)
- Metal fingerpick on middle
- Ring and pinky planted lightly on the head

## Pattern 1: Single-String Alternation
Practice on the 1st string (open):
```
D ─0─0─0─0─│ T I T I (thumb-index-thumb-index)
```
```
D ─0─0─0─0─│ I M I M (index-middle-index-middle)
```

## Pattern 2: Two-String
```
D ───0─0───0─0──│
g ─0─────0──────│ Thumb + index alternating
```

## Pattern 3: Forward Roll (the essential pattern)
```
D ──────0───────│
B ───0─────0───│
G ─0────0──────│
D ─────────────│
g ─0─0───0─0──│
```
Count: "1 and 2 and 3 and 4 and"
Thumb: 3rd, 5th, 3rd, 5th  (on the beat)
Index: 2nd string   (on the "and")
Middle: 1st string  (on the "and")

## Practice Tips
- Start at 60 BPM (use the metronome, Cmd+5)
- Focus on even rhythm, not speed
- 2 minutes daily beats 30 minutes weekly
- Record yourself and listen back
```

**Quiz (3 questions):**
1. Which fingers plant on the banjo head for stability? → *(Ring and pinky)*
2. In a forward roll, which finger plays the 1st string? → *(Middle)*
3. What BPM should you start at? → *(60)*

**Resources:**
- [Earl Scruggs — Foggy Mountain Breakdown (1960)](htts://www.youtube.com/wath?v=example)

---

## Module 2: Rolls (6 lessons, ~75 min total)

### Lesson 2.1: Forward Roll Variations
**Estimate:** 10 min | **Type:** Play-along

**Content:**
```markdown
# Forward Roll Variations

The forward roll is the foundation. Master these variations before moving on.

## Standard Forward Roll (Review)
```
D ──────0───────│
B ───0─────0───│
G ─0────0──────│
D ─────────────│
g ─0─0───0─0──│
```
T M T I T M T I  (Thumb-Middle-Thumb-Index)

## Variation 1: Forward with 4th String
```
B ────0─────0──│
G ─0────0──────│
D ─────0───────│
g ─0─0───0─0──│
```

## Variation 2: Forward-Reverse Pattern
```
D ───0─────0───│
B ─────0─────0─│
G ─0────0──────│
D ─────────────│
g ─0─0───0─0──│
```
T I M T I M T I — index and middle swap order.

## Variation 3: Foggy Mountain Roll
```
D ──────0───────│
B ───0─0───0─0─│
G ─0────────────│
D ──────────────│
g ─0─0───0─0──│
```
T I M T I M T M — middle plays twice in a row on the 1st string.

## Practice Plan
1. Variatio 1 at 60 BPM, 2 min
2. Variatio 2 at 60 BPM, 2 min
3. Variatio 3 at 60 BPM, 2 min
4. Increase 5 BPM when clean for 30 seconds
```

**Quiz (4 questions):**
1. What is the picking pattern for a standard forward roll? → *(T M T I T M T I)*
2. Which variation introduces the 4th string? → *(Variation 1)*
3. In the Foggy Mountain roll, which pick plays twice in a row? → *(Middle)*
4. True or false: all forward rolls keep the thumb alternating on the 3rd and 5th strings. → *(False — variation 1 uses 4th instead of 3rd)*

**Resources:**
- [Jim Pankey — Forward Roll](hts://www.youtube.com/wath?v=example)
- In-app metronome, 60-120 BPM

---

### Lesson 2.2: Backward Roll
**Estimate:** 10 min | **Type:** Play-along

**Content:**
```markdown
# Backward Roll

The backward roll is the mirror of the forward roll — it creates a different feel essential for certain songs and licks.

## Standard Backward Roll
```
D ─0──────0────│
B ───0─────0───│
G ────0─────0─│
D ─────────────│
g ─0─0───0─0──│
```
M I T M I T M I  (Middle-Index-Thumb-Middle-Index-Thumb)

## Backward with 4th String
```
G ─0─────0─────│
D ───0─────0───│
D ────0─────0─│
g ─0─0───0─0──│
```

## Alternating Forward/Backward
```
│ T M T I | M I T M │ T M T I | M I T M │
│ forward | backward | forward | backward │
```
Practice switching smoothly — this appears in many songs.

## Application: "Cripple Creek" A-section uses backward-to-forward transitions.
```

**Quiz (3 questions):**
1. What is the picking pattern for a backward roll? → *(M I T M I T M I)*
2. How does the backward roll differ from the forward roll? → *(It reverses direction — leads with middle and index instead of thumb)*
3. Which classic banjo song uses alternating forward/backward rolls? → *(Cripple Creek)*

---

### Lesson2.3: Alternating Thumb Roll
**Estimate:** 10 min | **Type:** Play-along

**Content:**
```markdown
# Alternating Thumb Roll

This roll creates a driving, melodic feel. The thumb plays on every eighth note, alternatng between strings.

## Standard Alternating Thumb
```
D ─────0──────0─│
B ───0───0──0───│
G ─0──0───0──0─│
D ──────────────│
g ─0──0───0──0─│
```
T I T M T I T M — thumb leads every pair.

## With String Changes
```
B ───0───0──0───│
G ─0──0───0──0─│
D ─0──0───0──0─│
g ─0──0───0──0─│
```
Thumb moves between 4th, 3rd, and 5th strings.

## Musical Application
The alternating thumb roll is the backbone of melodic-style banjo. Use it for:
- "Earl's Breakdown"
- "Flint Hill Special"
- "Shuckin' the Corn"
```

**Quiz (3 questions):**
1. In an alternating thumb roll, which pick plays on every eighth note? → *(Thumb)*
2. Which style of banjo playing relies heavily on the alternating thumb roll? → *(Melodic-style)*
3. Name one song listed that uses this roll. → *(Earl's Breakdown / Flint Hill Special / Shuckin' the Corn)*

---

### Lesson 2.4: Index-Lead Rolls
**Estimate:** 10 min | **Type:** Play-along

**Content:**
```markdown
# Index-Lead Rolls

Index-leading patterns shift the rhythmic emphasis — the "and" becomes the downbeat feel. Esential for syncopated licks.

## Standard Index Lead
```
D ─0────0───────│
B ───0───0──0──│
G ─────0────0──│
D ─────────────│
g ─0─0──0─0───│
```
I T M T I T M T

## Square Roll (Index-Middle Lead)
```
D ─0──0──0──0──│
B ─────────────│
G ───0──0──0──│
D ─────────────│
g ─0──0──0──0─│
```
I M T I M T I M — index and middle lead together, thumb fills.

## Mixed Lead Practice
Combine all four roll types in sequence:
```
Forward → Backward → Alt Thumb → Index Lead → repeat
```
2 measures each, at 80 BPM, seamless transitions.
```

**Quiz (2 questions):**
1. What is the picking pattern for the Index Lead roll? → *(I T M T I T M T)*
2. What is the "Square Roll"? → *(Index-Middle-Thumb repeating pattern with index and middle leading)*

---

### Lesson 2.5: Roll Combinations & Transitions
**Estimate:** 15 min | **Type:** Play-along

**Content:**
```markdown
# Roll Combinations & Transitions

Real banjo playing mixes rolls constantly within a single song. This lesson practices seamless switching.

## Exercise 1: Two-Bar Combinations
```
Bar 1 (Forward):    T M T I T M T I
Bar2 (Backward):    M I T M I T M I
Bar3 (Alt Thumb):   T I T M T I T M
Bar4 (Index Lead):  I T M T I T M T
```
Cycle through all four, 2 bars each.

## Exercise 2: Chord-Chage with Rolls
```
| G (Forward) | C (Backward) | D7 (Alt Thumb) | G (Index Lead) |
```

## Exercise 3: Mid-Roll Switch
Switch rolls mid-bar:
```
Beat 1-2: Forward  | Beat 3-4: Backward |
Beat1-2: Alt Thumb | Beat 3-4: Index Lead |
```

## Self-Assesment Checklist
- [ ] Smooth transitions (no hesitation)
- [ ] Even rhythm at 80 BPM
- [ ] Clean tone on every note
- [ ] Thumb pick volume consistent
- [ ] No extra string noise
```

**Quiz (3 questions):**
1. How long should each roll be played in Exercise 1? → *(2 bars each)*
2. What chords are used in Exercise2? → *(G, C, D7)*
3. How do you switch rolls mid-bar? → *(Cange pattern on beat 3)*

---

### Lesson2.6: Roll Speed Building
**Estimate:** 15 min | **Type:** Play-along with metronome

**Content:**
```markdown
# Roll Speed Building

Speed comes from efficiency, not tension. This lesson uses the metronome to build up gradually.

## The Speed Pyramid
```
120 BPM ───────  peak (15 sec)
110 BPM ──────
100 BPM ─────
90 BPM  ────
80 BPM  ───
70 BPM  ──
60 BPM  ─    base (30 sec)
```

## Protocol
1. Start at 60 BPM — forward roll, 30 seconds. No tension.
2. Jump +10 BPM — 30 seconds. If clean, continue.
3. Continue +10 until you hit your "wall" (notes become uneven).
4. At your wall: 15 seconds, then back down.
5. Cool-down at 60 BPM for 30 seconds.

## Key Principles
- **Stay loose** — If your forearm tightens, slow down.
- **Even timing** — Better clean at 80 BPM than sloppy at 120.
- **Light touch** — You don't need to pick hard. Let the microphone do the work.
- **Daily practice** — 5 minutes every day beats 30 minutes once a week.

## Speed Goals (realistic timeline)
- Week 1: clean at 80 BPM
- Week 4: clean at 100 BPM
- Week 8: clean at 120 BPM
- 6 months: 140+ BPM

## Use the App
The Play-Along mode will score your timing accuracy. Aim for ≥90% before increasing tempo.
```

**Quiz (3 questions):**
1. How many BPM do you increase per step in the speed pyamid? → *(10 BPM)*
2. What should you do if your forearm tightens? → *(Slow down)*
3. What is the realistic 4-week speed goal for a beginner? → *(Clean at 100 BPM)*

**Resources:**
- In-app metronome (Cmd+5)
- Play-along scoring mode

---

## Module 3: Chords (5 lessons, ~60 min total)

### Lesson 3.1: Open G Family Chords
**Estimate:** 10 min | **Type:** Read + practice

**Content:**
```markdown
# Open G Family Chords

In Open G tuning, strumming all open strings gives a G major chord. Learn the basic chord shapes.

## G Major (Open)
```
D ─0──
B ─0──
G ─0──
D ─0──
g ─0──
```
Strum all five strings. This is your "home" chord.

## C Major
```
D ─2── (index)
B ─1── (middle)
G ─0──
D ─2── (ring)
g ─0──
```
Barre-style shape. Strum strings 1-4, optional 5th.

## D7 (Dominant 7th)
```
D ─0──
B ─1── (index)
G ─2── (middle)
D ─0──
g ─0──
```
Classic bluegrass "five chord." Strum all strings.

## The Basic Progression
```
| G    | G    | C    | C    |
| G    | G    | D7   | D7   |
| G    | G    | C    | C    |
| G  D7| G    |      |      |
```
This is the backbone of hundreds of bluegrass songs.

## Chord Change Practice
- G → C → G: lift and place all fingers simultaneously
- G → D7: minimal movement — just add 2nd fret on 3rd string
- Watch your left thumb — keep it on the back of the neck
```

**Quiz (4 questions):**
1. What chord do all open strings make in Open G tuning? → *(G major)*
2. What frets form a C major chord? → *(2nd fret 1st string, 1st fret 2nd, 2nd fret 4th)*
3. What is the "five chord" in G? → *(D7)*
4. How many songs use the G-C-D7 progression? → *(Hundreds — it's the I-IV-V of bluegrass)*

**Resources:**
- [Banjo Chords Chart](https://www.banjohangout.org/lessons/chords/)

---

### Lesson 3.2: Barre Chords
**Estimate:** 15 min | **Type:** Practice

**Content:**
```markdown
# Barre Chords

Barre chords let you move chord shapes up and down the neck, unlocking every key.

## F-Shape Barre (Major)
```
D ────5── (pinky)
B ────3── (index, barre 3rd fret)
G ────4── (middle)
D ────3── (index, barre)
g ────x── (mute or open)
```
Root on 4th string. Movable shape:
- 3rd fret = F
- 5th fret = G
- 7th fret = A
- 8th fret = Bb

## D-Shape Barre (Major)
```
D ────2── (index)
B ────3── (middle)
G ────2── (index, barre)
D ────4── (pinky)
g ────x── (mute — the 5th string's peg is at the 5th fret, so it has no frets 1-4)
```
Root on 2nd string (one fret above the barre). Movable shape:
- 2nd fret = D
- 4th fret = E
- 5th fret = F
- 7th fret = G
- 9th fret = A

## Barre Technique
- Roll your index finger slightly onto its side (the bony edge presses better)
- Position just behind the fret
- Practice barring just strings 2-3 first, then add more
- Check each string individually — any buzzing means adjust pressure

## Practice Exercise
Play the G-C-D7 progression using ONLY barre chords:
```
| G (F-shape, 5th) | C (F-shape, 10th) | D7 (open) | G (F-shape, 5th) |
```

**Quiz (3 questions):**
1. What fret is the F-shape barre at for a G major chord? → *(5th fret)*
2. In the F-shape barre, which string is the root? → *(4th string)*
3. How should you position your index finger for a clean barre? → *(Roll slightly onto its side, just behind the fret)*

---

### Lesson3.3: Minor & Seventh Chords
**Estimate:** 15 min | **Type:** Practice

**Content:**
```markdown
# Minor & Seventh Chords

Moving beyond major chords — minors and sevenths add color and tension.

## G Minor
```
D ───3── (pinky)
B ───3── (ring)
G ───3── (middle)
D ───0──
g ───0──
```
Barre the 3rd fret with middle, ring, pinky.

## E Minor
```
D ───0──
B ───0──
G ───0──
D ───2── (index)
g ───0──
```
Easy — just add one finger to the open G shape.

## A Minor (F-shape minor variant)
```
D ────5── (pinky)
B ────4── (ring)
G ────3── (middle)
D ────4── (ring, same fret as B)
g ────x──
```

## G7 (Dominant 7th of G)
```
D ───3── (ring)
B ───0──
G ───0──
D ───0──
g ───0──
```

## Common Bluegrass Progressions
```
| G | G | C | C | G | Em | Am | D7 |
```
```
| G | Bm | C | Cm | G | D7 | G | G |
```

## Practice
Play each progression with clean chord changes. Use the metronome at 60 BPM — one strum per beat.
```

**Quiz (3 questions):**
1. How do you form an E minor chord from open G? → *(Add index finger at 2nd fret, 4th string — keep everything else open)*
2. What is the chord progression for Exercise 1? → *(G - C - G - Em - Am - D7)*
3. How many fingers form the G7 chord? → *(Just one — ring finger on 1st string, 3rd fret)*

---

### Lesson3.4: Up-the-Neck Chord Shapes
**Estimate:** 15 min | **Type:** Practice

**Content:**
```markdown
# Up-the-Neck Chord Shapes

Playing above the 5th fret unlocks the upper register — essential for breaks and solos.

## C Position (5th Fret)
```
D ───5── (index)
B ───5── (index, barre)
G ───5── (index)
D ───5── (index)
g ───5── (index)
```
A full barre at the 5th fret sounds C major (C-E-G), not D major.

## The "D-Tuning" Shape
```
D ───7──
B ───7──
G ───7──
D ───7──
g ───0── (or 7)
```
A barre at the 7th fret sounds D major (the open 5th string adds a G drone), not E major.

## Vamping
Vamping is the rhythmic chord "chop" used for backup. Choke the strings with left hand immediately after strumming:
1. Strum chord
2. Release left-hand pressure (don't lift fingers off strings, just relax)
3. The strings mute
4. Creates a percussive "chuck-a" sound

## Up-the-Neck Practice
Play G-C-D7 entirely above the5th fret:
```
| G (7th, D-shape) | C (10th, F-shape) | D7 (10th) | G (7th, D-shape) |
```
The D-shape's root is on the 2nd string, one fret above the barre; the F-shape's root is on the 4th string at the barre.

**Quiz (3 questions):**
1. What chord does a full barre at the5th fret produce in Open G? → *(C major)*
2. What is vamping? → *(Rythmic chord chopping where you mute the strings after each strum)*
3. Where would you play a G major chord using a D-shape barre? → *(7th fret)*

---

### Lesson3.5: Chord Melody Basics
**Estimate:** 15 min | **Type:** Play-along

**Content:**
```markdown
# Chord Melody Basics

Chord melody combines chords and melody notes simultaneously — the banjo plays both harmony and lead.

## The Concept
Hold a chord shape, then lift or add fingers to play melody notes within that shape. The drone strings (5th and sometimes 4th) ring throughout.

## Simple Example: "You Are My Sunshine"
```
G                             C
D ───0───────0──│──0───────0──│──2───────2──│──2───────2──│
B ───0───────0──│──0───────0──│──1───────1──│──1───────1──│
G ───0───────0──│──0───────0──│──0───────0──│──0───────0──│
D ───0───────0──│──0───────0──│──2───────2──│──2───────2──│
g ───0───────0──│──0───────0──│──0───────0──│──0───────0──│
```
Keep the G chord shape, then move to C — the melody is in the chord changes.

## Adding a Roll
Use a forward roll but change the left-hand chord on beat 1:
```
T M T I T M T I  — same right-hand pattern, left hand changes chords.
```

## Practice
Choose a simple song (3-4 chords), and:
1. Play just the chords in time
2. Add a simple roll pattern
3. Emphasize the melody note (typically the1st or 2nd string)

**Quiz (2 questions):**
1. What is chord melody? → *(Playing chords and melody simultaneously on one instrument)*
2. How do you start learning chord melody? → *(Play chords in time, then add a roll pattern while changing chords)*

---

## Module 4: Songs (6 lessons, ~120 min total)

### Lesson4.1: Cripple Creek
**Estimate:** 20 min | **Type:** Play-along

**Content:**
```markdown
# Cripple Creek

The quintessential first banjo song. A-section uses alternating thumb/forward rolls; B-section introduces slides and pull-offs.

**Tuning:** Open G (gDGBD)
**Difficulty:** Beginner
**Tempo:** 100-120 BPM (learn at 80)

## A-Section (Melody)
```
D ─────────────│──0───────0─│────────────│──0───────0─│
B ─────────────│────0───────│────────────│────0───────│
G ─0───────0──│──────0─────│0───────0──│──────0─────│
D ───0───────0│0───────────│─0───────0─│0───────────│
g ─────0──────│────0───────│────0──────│────0───────│
```
"Up on Cripple Creek..."

## B-Section (Slides & Pull-Offs)
```
D ───2/4──4p2─0│─────────0──│──2/4──4p2─0│─────────0──│
B ─0───────────│──0────0────│0───────────│──0────0────│
G ─────────────│────0───────│────────────│────0───────│
D ─────────────│────────────│────────────│────────────│
g ─────────────│────────────│────────────│────────────│
```
"Goin' down to Cripple Creek..."

## Technique Notes
- Slide (2/4): Pick at 2nd fret, slide to 4th fret — keep pressure
- Pull-off (4p2): Pick 4th fret, pull finger off to sound 2nd fret
- Keep the thumb steady on 3rd and 5th strings

## Practice Plan
1. A-section only, 5 min at 60 BPM
2. B-section only, 5 min at 60 BPM
3. Full song, 5 min at 70 BPM
4. Increase 5 BPM when clean

## Play-Along Mode
Use the app's play-along scoring. Target: 80% accuracy at 80 BPM before moving on.
```

**Quiz (3 questions):**
1. What tuning is Cripple Creek in? → *(Open G)*
2. What techniques are used in the B-section? → *(Slides and pull-offs)*
3. What is the target accuracy for play-along before moving on? → *(80% at 80 BPM)*

**Resources:**
- [Earl Scruggs — Cripple Creek](htps://www.youtube.com/wath?v=example)
- In-app tab with MIDI playback

---

### Lesson4.2: Foggy Mountain Breakdown
**Estimate:** 25 min | **Type:** Play-along

**Content:**
```markdown
# Foggy Mountain Breakdown

The most famous banjo instrumental. Built on the Foggy Mountain roll with slides, hammer-ons, and pull-offs.

**Tuning:** Open G (gDGBD)
**Difficulty:** Intermediate
**Tempo:** 140-160 BPM (learn at 90)

## Main Theme (Opening)
```
D ────────0──────│─────────────│───────0──────│─────────────│
B ───0h1──1p0──0│────0───────│──0h1──1p0──0│────0───────│
G ─0────────────│──0────0────│0────────────│──0────0────│
D ──────────────│0───────0───│─────────────│0────────────│
g ─0──0─0─0──0─│────0───────│0──0─0─0──0─│────0───────│
```

## Technique Notes
- **Hammer-on (0h1):** Pick open 2nd string, hammer index onto 1st fret
- **Pull-off (1p0):** Pick at 1st fret, pull off to open
- **Foggy Mountain Roll:** T I M T I M T M — middle plays twice
- The 2nd string carries the melody; thumb drives the rhythm

## Section Breakdown
A (opening) → A (repeat) → B (higher, 5th-12th positions) → A → End

## Practice Plan
1. Practice the Foggy Mountain roll alone, 3 min at 90 BPM
2. Learn A-section notes without roll, 5 min
3. Add roll slowly, 5 min at 70 BPM
4. B-section (advanced — learn the A-section solidly first)

## Play-Along
Target: 75% accuracy at 90 BPM for the A-section.

## Historical Note
Recorded by Eal Scruggs and Lester Flatt in 1949. Won a Gramy and was used in the film "Bonie and Clyde" (1967).
```

**Quiz (3 questions):**
1. What roll is Foggy Mountain Breakdown built on? → *(Foggy Mountain roll: T I M T I M T M)*
2. Who recorded the famous 1949 version? → *(Eal Scruggs and Lester Flatt)*
3. What is the hammer-on sequence in the main theme? → *(0h1 on the 2nd string)*

**Resources:**
- [Earl Scruggs — Foggy Mountain Breakdown](htps://www.youtube.com/wath?v=example)
- In-app tab with MIDI playback (slow down to 70%)

---

### Lesson4.3: Ballad of Jed Clampett
**Estimate:** 20 min | **Type:** Play-along

**Content:**
```markdown
# Ballad of Jed Clampett

The "Beverly Hillbillies" theme — a great song for practicing melodic runs and hammer-ons.

**Tuning:** Open G (gDGBD)
**Difficulty:** Beginner-Intermediate
**Tempo:** 120 BPM (learn at 80)

## Main Theme
```
D ─0──────0──────│──0──0─0──0─0│──0──────0────│──0──0─0──0─0│
B ────0h1──1─0──│────0───0─────│───0h1──1─0──│────0───0────│
G ──────────────0│────0───0────0│─────────────0│────0───0────│
D ───────────────│0─────────────│──────────────│0────────────│
g ─0─0─0─0──0──│─0──0─0─0──0─│0─0─0─0──0──│─0──0─0─0──0│
```
"Come and lis en to a story 'bout a man named Jed..."

## Technique Focus
- The melody is primarily on the2nd string
- Hammer-on 0→1 on the2nd string is the signature lick
- Keep the roll steady — the melody fits inside the roll pattern

## Chord Stucture
```
| G | G | C | C | G | D7 | G | G |
```

## Full Song Practice
1. Play chords only (strum on beat 1), 2 min
2. Play melody with simple forward roll, 5 min at 70 BPM
3. Add hammer-ons and slides, 5 min at 80 BPM
4. Full song at target tempo

## Play-Along
Target: 80% accuracy at 85 BPM.

## Fun Fact
The song was written by Pual Henning and performed by Lester Flatt and Eal Scruggs. It reached #1 on the country charts and #44 on the pop charts in 1962.
```

**Quiz (3 questions):**
1. What TV show is this song the theme for? → *(The Beverley Hillbillies)*
2. What is the chord progression? → *(G - C - G - D7 - G)*
3. Which string carries most of the melody? → *(2nd string)*

---

### Lesson4.4: Dueling Banjos
**Estimate:** 25 min | **Type:** Play-along

**Content:**
```markdown
# Dueling Banjos

The iconic "guitar vs banjo" piece from the film "Deliverance" (1972). A study in dynamics, call-and-response, and building tension.

**Tuning:** Open G (gDGBD) → capo 2nd fret (A major sound)
**Difficulty:** Intermediate
**Tempo:** Starts slow (~80), aclerates to ~160 BPM

## The Build-Up Structure
1. Guitar solo (slow, 80 BPM) — you rest
2. Banjo enters, matches guitar — same melody
3. Banjo solo — variations and embelishments
4. Guitar and banjo trade 4-bar phrases
5. Banjo takes over — increasingly fast and complex
6. Climax — full speed, both instruments together
7. Final phrase — held note

## Banjo Entrance Melody
```
D ───0───0──────│──0───0─────│──0───0─────│
B ─0──0────0───│0───0───0───│0───0───0──│
G ───────────0─│───────0───0│───────0───0│
D ─────────────│────────────│────────────│
g ─0─0─0──0───│0─0─0──0───│0─0─0──0───│
```

## Key Techniques
- **Double-thumbing:** Thumb plays TWO notes in a row (3rd then 5th, or 4th then 3rd)
- **Gradual acceleration:** Start at 80 BPM, aclerate 5 BPM every 4 bars
- **Dynamics:** Play quietly at first, build volume as you speed up

## Practice Plan
1. Learn the basic melody without tempo changes, 5 min at 80 BPM
2. Practice aclerating smoothly (use the app metronome's tap tempo to check)
3. Work on dynamics — play softly, then gradually louder
4. Full run: 80 → 160 BPM over 2 minutes

## Play-Along
Target: 70% accuracy at 100 BPM (the build-up is about expression, not perfect notes).

## Cultural Note
"Dueling Banjos" was composed by Athur "Guitar Boogie" Smith in 1954. The "Deliverance" version became a #2 hit in 1973. Eric Weiberg played guitar; banjo was played by session musician (and overdubbed for actor Ronnie Cox).
```

**Quiz (3 questions):**
1. What film made Dueling Banjos famous? → *(Deliverance, 1972)*
2. What technique is used to aclerate from 80 to 160 BPM? → *(Gradual acceleration, 5 BPM every 4 bars)*
3. Who composed the original piece in 1954? → *(Athur "Guitar Boogie" Smith)*

**Resources:**
- [Dueling Banjos — Deliverance Scene](htps://www.youtube.com/wath?v=example)
- [Arthur Sith — Feudin' Banjos (1954 original)](hts://www.youtube.com/wath?v=example)

---

### Lesson4.5: Cumberland Gap
**Estimate:** 20 min | **Type:** Play-along

**Content:**
```markdown
# Cumberland Gap

A classic bluegrass instrumental with a driving forward roll and distinctive high-position lick.

**Tuning:** Open G (gDGBD)
**Difficulty:** Intermediate
**Tempo:** 120-140 BPM (learn at 90)

## Main Theme
```
D ─────0──0─────│──0──────0───│────0──0─────│──0──────0───│
B ───0────0──0─│────0─────0──│──0────0──0─│────0─────0──│
G ─0───────0───│0───────0────│0───────0───│0───────0────│
D ─────────────│─────────────│────────────│─────────────│
g ─0─0─0──0───│0─0─0──0────│0─0─0──0───│0─0─0──0────│
```

## The Signature Lick (High Position)
```
D ───12──10────│──12──10──12│──10──────12│
B ─────────12──│────────────│──────12────│
```
Up the neck at 10th-12th frets. This is the lick that makes the song recognizable.

## Chord Stucture
```
| G | G | G | G |
| C | C | G | G |
| D7| C | G | G |
```

## Practice Plan
1. Main theme at 90 BPM, 5 min
2. Signature lick slowly, 5 min at 60 BPM
3. Connect theme → lick → theme, 5 min
4. Full song with chord changes

## Play-Along
Target: 75% accuracy at 90 BPM.

## History
Traditional Appalachian fiddle tune, adapted for banjo by Eal Scruggs. Featured on the "Foggy Mountain Banjo" album (1961).
```

**Quiz (2 questions):**
1. What frets is the signature lick played at? → *(10th-12th frets)*
2. What is the chord progression? → *(G - C - D7 - G)*

---

### Lesson4.6: Your First Break — Improvising Over Chord Changes
**Estimate:** 20 min | **Type:** Play-along + creative

**Content:**
```markdown
# Your First Break

A "break" is a banjo solo — the moment where the band drops back and you take the lead. This lesson teaches you to construct your first break over chord changes.

## What Makes a Good Break?
1. **Follow the melody** — your break should hint at the song's tune
2. **Use rolls you know** — forward, backward, alternating thumb, Foggy Mountain
3. **Hit chord tones on strong beats** — in G, emphasize G, B, and D notes on beats 1 and 3
4. **Leave space** — silence between phrases is musical

## The Formula for Any Song
```
Bar 1-2: Forward roll on I chord (G)
Bar 3-4: Forward roll on IV chord (C)
Bar 5-6: Forward roll on I chord (G)
Bar 7:    Roll on V chord (D7)
Bar 8:    Forward roll on I chord (G), end on a strong note
```

## Adding Interest
- **Measure 4:** Slide into the C chord (slide 2→4 on 4th string)
- **Measure 7:** Hammer-on 0→1 on 2nd string over D7
- **Measure 8:** End with a choke (stum and immediately mute)

## Practice: "Worried Man Blues"
Chord progression: | G | G | C | C | G | G | D7 | D7 | G ||

Task: Create a break using ONLY the forward roll, varying which strings the index and middle hit.

## Extending the Formula
Once comfortable, substitute different rolls:
```
| Forward | Backward | Alt Thumb | Index Lead | Forward | ... |
```

## Self-Recording
Use the app's play-along feature without scoring — just record yourself. Listen back:
- Is the timing even?
- Can you hear the chord changes?
- Does it sound musical?

## Play-Along
Target: Create a 16-bar break that stays in time. Accuracy scoring optional — this lesson is about creativity.

## Next Steps
- Apply the formula to any song in your library
- Try the metronome on beats 2 and4 only (simulates a bluegrass band)
- Practice at jam speed (120+ BPM)
- Record yourself and compare week-over-week
```

**Quiz (3 questions):**
1. What is a "break" in bluegrass? → *(A banjo solo where the band drops back)*
2. What notes should you emphasize on strong beats in the key of G? → *(G, B, D — the chord tones)*
3. Name one way to add interest to a break. → *(Slides, hammer-ons, chokes, or roll variation)*

---

## Quiz Answer Key (for in-app grading)

### Module 1: Rudiments
| Lesson | Q | Answer | Type |
|--------|---|--------|------|
| 1.1    | 1 | 5th string | text match |
| 1.1    | 2 | Mylar | text match |
| 1.1    | 3 | 22 | numeric |
| 1.2    | 1 | Ring and pinky | text match |
| 1.2    | 2 | True | boolean |
| 1.2    | 3 | Right | text match |
| 1.3    | 1 | Open string — no fretting | text match |
| 1.3    | 2 | Bottom line | text match |
| 1.3    | 3 | Pick 2nd fret, hammer-on to 3rd fret | text match |
| 1.3    | 4 | ½ beat | text match |
| 1.3    | 5 | All zeros: 00000 | text match |
| 1.4    | 1 | 5th string, G4 | text match |
| 1.4    | 2 | 4th string | text match |
| 1.4    | 3 | Frett 4th at 5th fret, match open 3rd | text match |
| 1.5    | 1 | Ring and pinky | text match |
| 1.5    | 2 | Middle | text match |
| 1.5    | 3 | 60 | numeric |

### Module 2: Rolls
| Lesson | Q | Answer | Type |
|--------|---|--------|------|
| 2.1    | 1 | T M T I T M T I | text match |
| 2.1    | 2 | Variatio 1 | text match |
| 2.1    | 3 | Middle | text match |
| 2.1    | 4 | False | boolean |
| 2.2    | 1 | M I T M I T M I | text match |
| 2.2    | 2 | It reverses direction — leads with middle and index instead of thumb | text match |
| 2.2    | 3 | Cripple Creek | text match |
| 2.3    | 1 | Thumb | text match |
| 2.3    | 2 | Melodic-style | text match |
| 2.3    | 3 | Earl's Breakdown / Flint Hill Special / Shuckin' the Corn | text match |
| 2.4    | 1 | I T M T I T M T | text match |
| 2.4    | 2 | Index-Middle-Thumb repeating pattern with index and middle leading | text match |
| 2.5    | 1 | 2 bars each | text match |
| 2.5    | 2 | G, C, D7 | text match |
| 2.5    | 3 | Cange pattern on beat 3 | text match |
| 2.6    | 1 | 10 BPM | numeric |
| 2.6    | 2 | Slow down | text match |
| 2.6    | 3 | Clean at 100 BPM | text match |

### Module 3: Chords
| Lesson | Q | Answer | Type |
|--------|---|--------|------|
| 3.1    | 1 | G major | text match |
| 3.1    | 2 | 2nd fret 1st string, 1st fret 2nd, 2nd fret 4th | text match |
| 3.1    | 3 | D7 | text match |
| 3.1    | 4 | Hundreds — it's the I-IV-V of bluegrass | text match |
| 3.2    | 1 | 5th fret | numeric |
| 3.2    | 2 | 4th string | text match |
| 3.2    | 3 | Roll slightly onto its side, just behind the fret | text match |
| 3.3    | 1 | Add index finger at 2nd fret, 4th string — keep everything else open | text match |
| 3.3    | 2 | G - C - G - Em - Am - D7 | text match |
| 3.3    | 3 | Just one — ring finger on 1st string, 3rd fret | numeric |
| 3.4    | 1 | D major | text match |
| 3.4    | 2 | Rythmic chord chopping where you mute the strings after each strum | text match |
| 3.4    | 3 | 12th fret | numeric |
| 3.5    | 1 | Playing chords and melody simultaneously on one instrument | text match |
| 3.5    | 2 | Play chords in time, then add a roll pattern while changing chords | text match |

### Module 4: Songs
| Lesson | Q | Answer | Type |
|--------|---|--------|------|
| 4.1    | 1 | Open G | text match |
| 4.1    | 2 | Slides and pull-offs | text match |
| 4.1    | 3 | 80% at 80 BPM | text match |
| 4.2    | 1 | Foggy Mountain roll: T I M T I M T M | text match |
| 4.2    | 2 | Eal Scruggs and Lester Flatt | text match |
| 4.2    | 3 | 0h1 on the 2nd string | text match |
| 4.3    | 1 | The Beverley Hillbillies | text match |
| 4.3    | 2 | G - C - G - D7 - G | text match |
| 4.3    | 3 | 2nd string | text match |
| 4.4    | 1 | Deliverance, 1972 | text match |
| 4.4    | 2 | Gradual acceleration, 5 BPM every4 bars | text match |
| 4.4    | 3 | Athur "Guitar Boogie" Smith | text match |
| 4.5    | 1 | 10th-12th frets | text match |
| 4.5    | 2 | G - C - D7 - G | text match |
| 4.6    | 1 | A banjo solo where the band drops back | text match |
| 4.6    | 2 | G, B, D — the chord tones | text match |
| 4.6    | 3 | Slides, hammer-ons, chokes, or roll variation | text match |

---

## Resource Link Library

### Video Channels & Playlists
| Resource | URL | Topic |
|----------|-----|-------|
| Jim Pankey Beginner Banjo | https://www.youtube.com/@JimPankey | Full beginner course (free) |
| Banjo Ben Clark | https://www.banjobenclark.com | Intermediate-advanced lessons |
| Brainjo Academy | https://www.brainjo.academy | Neuroscience-based learning |
| Eal Scruggs Center | https://www.earlscruggscenter.org | Historial recordings, lessons |
| Deering Banjo Company | https://www.deeringbanjos.com/blogs/banjo-lesons | Articles, setup, care |
| Banjo Hangout | https://www.banjohangout.org | Forum, tab archive, classifieds |

### Books
| Title | Author | Focus |
|-------|--------|-------|
| Earl Scruggs and the5-String Banjo | Eal Scruggs | The definitive method book |
| Bluegrass Banjo for the Complete Ignoramus | Wayne Ebrs | Beginner-friendly |
| You Can Teach Yourself Banjo | Janet Dais | Progressive method |
| The Banjo Encyclopedia | Multiple | Chord and scale reference |

### Tools & Software
| Tool | URL | Use |
|------|-----|-----|
| TablEdit | https://www.tabledit.com | Tab creation/editing |
| MuseScore | https://musescore.org | Free notation software (imports .tef) |
| Amazing Slow Downer | https://www.onious.com/asd/ | Slow down recordings without pitch change |
| Strum Machine | https://www.strummachine.com | Backing track generator |
| iReal Pro | https://www.iealpro.com | Chord charts, backing tracks |

### Tuning Reference Frequencies
| Tuning | 1st | 2nd | 3rd | 4th | 5th |
|--------|-----|-----|-----|-----|-----|
| Open G | D4 (293.7) | B3 (246.9) | G3 (196.0) | D3 (146.8) | G4 (392.0) |
| Double C | D4 (293.7) | C4 (261.6) | G3 (196.0) | C3 (130.8) | G4 (392.0) |
| Sawmill | D4 (293.7) | G3 (196.0) | C4 (261.6) | G2 (98.0) | D4 (293.7) |
| Open D (f#DF#AD) | D4 (293.7) | A3 (220.0) | F#3 (185.0) | D3 (146.8) | F#4 (370.0) |

---

## App Integration Notes

### How This Content Maps to SwiftUI Views

1. **ModuleBrowserView** — Horizontal scrolling cards (Rudiments, Rolls, Chords, Songs)
   - Progress ring per module
   - Locked/unlocked state

2. **LessonListView** — VStack of lesson cards for selected module
   - Checkmark for completed
   - Progress indicator for in-progress
   - Estimated time label

3. **LessonDetailView** — Markdown content + embedded tab + controls
   - ScrollView with markdown body (rendered via AttributedString or MarkdownUI)
   - Inline tab snippets rendered by AudioKit/Tablature
   - "Start Quiz" button → QuizSheet
   - "Start Play-Along" button → PlayAlongView

4. **QuizSheet** — Full-screen sheet, swipeable questions
   - Multiple choice / text input / true-false
   - Progress bar (Q3 of 4)
   - Score on completion (stored to GRDB user_progress)

5. **PlayAlongView** — Full-screen player
   - Tablature scroll (AudioKit/Tablature)
   - Fretboard animation
   - Metronome controls (tempo, time sig)
   - Live accuracy overlay (timing %, note %)
   - On close: auto-log to practice log

### GRDB Seeding

At first launch, seed the `lessons` and `exercises` tables from bundled JSON:

```swift
// App/Resources/seed_data.json
{
  "modules": [
    {
      "id": "rudiments",
      "title": "Rudiments",
      "order": 1,
      "lessons": [
        {
          "id": "parts-of-banjo",
          "title": "Parts of the Banjo",
          "order": 1,
          "est_minutes": 5,
          "content_markdown": "...",
          "quiz": [...],
          "resources": [...]
        },
        ...
      ]
    },
    ...
  ]
}
```

### State Machine
```
Locked → Unlocked (when previous lesson/module completed)
Unlocked → In-Progress (lesson opened)
In-Progress → Completed (quiz passed ≥80% + play-along target met)
Completed → (unocks next)
```

### Practice Log Integration
- Opening a lesson auto-creates a practice session
- Time spent in lesson views tracked
- Play-along attempts logged with accuracy scores
- On close: prompt to add notes
```