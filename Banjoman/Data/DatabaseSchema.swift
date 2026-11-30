import Foundation
import GRDB

/// Versioned schema for the local store (see ARCHITECTURE.md "GRDB Schema").
///
/// Names follow the architecture document, with typos in that document fixed:
/// `exercices` → `exercises`, `content_makdown` → `content_markdown`,
/// `tab_musicxmL` → `tab_musicxml`, `accurracy` → `accuracy`,
/// `dificulty` → `difficulty`.
///
/// Rules for future migrations:
/// - never edit a shipped migration; append a new one and bump
///   `AppDatabase.currentSchemaVersion`
/// - keep `PRAGMA user_version` in sync at the end of each migration
enum DatabaseSchema {

    /// Registers every migration in order.
    static func registerMigrations(on migrator: inout DatabaseMigrator) {
        migrator.registerMigration("v1", foreignKeyChecks: .immediate) { db in
            try createV1(db)
        }
        migrator.registerMigration("v2", foreignKeyChecks: .immediate) { db in
            try createV2(db)
        }
    }

    // MARK: - v1

    private static func createV1(_ db: Database) throws {
        // Music library: metadata for imported files; the file itself lives in
        // the sandbox Documents directory and is referenced by `file_path`.
        try db.execute(sql: """
            CREATE TABLE songs (
                id              INTEGER PRIMARY KEY AUTOINCREMENT,
                title           TEXT    NOT NULL,
                artist          TEXT,
                tuning          TEXT,
                difficulty      INTEGER CHECK (difficulty IS NULL OR difficulty BETWEEN 1 AND 5),
                file_path       TEXT,
                file_format     TEXT,
                imported_at     DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
                last_played_at  DATETIME,
                tags            TEXT    NOT NULL DEFAULT '[]'
            )
            """)

        try db.execute(sql: """
            CREATE TABLE lessons (
                id                INTEGER PRIMARY KEY AUTOINCREMENT,
                title             TEXT    NOT NULL,
                module            TEXT    NOT NULL,
                sort_order        INTEGER NOT NULL,
                content_markdown  TEXT,
                est_minutes       INTEGER,
                quiz_json         TEXT,
                resources_json    TEXT
            )
            """)

        try db.execute(sql: """
            CREATE TABLE exercises (
                id                INTEGER PRIMARY KEY AUTOINCREMENT,
                lesson_id         INTEGER REFERENCES lessons(id) ON DELETE CASCADE,
                title             TEXT    NOT NULL,
                category          TEXT,
                sort_order        INTEGER NOT NULL DEFAULT 0,
                content_markdown  TEXT,
                tab_musicxml      TEXT
            )
            """)

        // One row per exercise/lesson the learner has touched. `id` is added to
        // the documented schema so rows can be addressed from SwiftUI.
        try db.execute(sql: """
            CREATE TABLE user_progress (
                id             INTEGER PRIMARY KEY AUTOINCREMENT,
                exercise_id    INTEGER REFERENCES exercises(id) ON DELETE CASCADE,
                lesson_id      INTEGER REFERENCES lessons(id) ON DELETE CASCADE,
                completed      BOOLEAN NOT NULL DEFAULT 0,
                best_accuracy  REAL,
                best_tempo     REAL,
                completed_at   DATETIME
            )
            """)

        try db.execute(sql: """
            CREATE TABLE practise_sessions (
                id                INTEGER PRIMARY KEY AUTOINCREMENT,
                date              DATE    NOT NULL,
                duration_seconds  INTEGER,
                notes             TEXT
            )
            """)

        try db.execute(sql: """
            CREATE TABLE practise_entries (
                id                INTEGER PRIMARY KEY AUTOINCREMENT,
                session_id        INTEGER NOT NULL REFERENCES practise_sessions(id) ON DELETE CASCADE,
                song_id           INTEGER REFERENCES songs(id) ON DELETE SET NULL,
                exercise_id       INTEGER REFERENCES exercises(id) ON DELETE SET NULL,
                accuracy          REAL,
                tempo             REAL,
                duration_seconds  INTEGER
            )
            """)

        // Query paths exercised by the library, learning hub and practice log.
        try db.execute(sql: "CREATE INDEX idx_songs_title ON songs(title)")
        try db.execute(sql: "CREATE INDEX idx_lessons_module_sort ON lessons(module, sort_order)")
        try db.execute(sql: "CREATE INDEX idx_exercises_lesson ON exercises(lesson_id, sort_order)")
        try db.execute(sql: "CREATE INDEX idx_user_progress_exercise ON user_progress(exercise_id)")
        try db.execute(sql: "CREATE INDEX idx_user_progress_lesson ON user_progress(lesson_id)")
        try db.execute(sql: "CREATE INDEX idx_practise_sessions_date ON practise_sessions(date)")
        try db.execute(sql: "CREATE INDEX idx_practise_entries_session ON practise_entries(session_id)")
        try db.execute(sql: "CREATE INDEX idx_practise_entries_song ON practise_entries(song_id)")

        try db.execute(sql: "PRAGMA user_version = 1")
    }

    /// Tables created by v1, useful for diagnostics and tests.
    static let v1Tables: Set<String> = [
        "songs",
        "lessons",
        "exercises",
        "user_progress",
        "practise_sessions",
        "practise_entries",
    ]

    // MARK: - v2

    /// ban-02f.4 (practice log): a session may name the song or the lesson it
    /// was about, so the log lists sessions with their subject directly instead
    /// of joining `practise_entries`. Both links are optional and are cleared
    /// (not cascaded) when the referenced row is deleted.
    private static func createV2(_ db: Database) throws {
        try db.execute(sql: """
            ALTER TABLE practise_sessions
                ADD COLUMN song_id INTEGER REFERENCES songs(id) ON DELETE SET NULL
            """)
        try db.execute(sql: """
            ALTER TABLE practise_sessions
                ADD COLUMN lesson_id INTEGER REFERENCES lessons(id) ON DELETE SET NULL
            """)
        try db.execute(sql: "CREATE INDEX idx_practise_sessions_song ON practise_sessions(song_id)")
        try db.execute(sql: "CREATE INDEX idx_practise_sessions_lesson ON practise_sessions(lesson_id)")
        try db.execute(sql: "PRAGMA user_version = 2")
    }
}
