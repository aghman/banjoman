import Foundation
import GRDB

/// Owner of the app's local SQLite store (GRDB `DatabaseQueue`).
///
/// Every read/write goes through `dbQueue`. The store is opened in one of two
/// ways:
///
/// - `AppDatabase.bootstrap()` — called once from `BanjomanApp.init()`, opens
///   (or creates) `~/Library/Application Support/Banjoman/Banjoman.sqlite` and
///   runs the migrations.
/// - `AppDatabase.open(at:)` / `AppDatabase.inMemory()` — used by tests and by
///   any tooling that needs an isolated store.
///
/// Schema history lives in `DatabaseSchema`; this type only owns the queue and
/// the migration runner.
final class AppDatabase {

    // MARK: - Schema version

    /// Number of migrations shipped with this build. Bump only together with a
    /// new `DatabaseSchema` migration. Mirrors `PRAGMA user_version`.
    static let currentSchemaVersion = 1

    /// The migrations this build knows about, in registration order.
    static let migrator: DatabaseMigrator = {
        var migrator = DatabaseMigrator()
        DatabaseSchema.registerMigrations(on: &migrator)
        return migrator
    }()

    // MARK: - Storage

    let dbQueue: DatabaseQueue

    private init(dbQueue: DatabaseQueue) {
        self.dbQueue = dbQueue
    }

    /// Returns the GRDB configuration used for every connection.
    ///
    /// Foreign keys are enabled explicitly (GRDB's default, stated here so the
    /// intent survives future configuration changes) so `REFERENCES`
    /// constraints in the schema are enforced.
    static func makeConfiguration() -> Configuration {
        var configuration = Configuration()
        configuration.foreignKeysEnabled = true
        return configuration
    }

    /// Opens (creating if needed) the database at `url` and applies pending
    /// migrations.
    static func open(at url: URL) throws -> AppDatabase {
        let dbQueue = try DatabaseQueue(path: url.path, configuration: makeConfiguration())
        return try AppDatabase(dbQueue: dbQueue).migrated()
    }

    /// Opens an independent in-memory database and applies migrations. Handy
    /// for tests and previews.
    static func inMemory() throws -> AppDatabase {
        let dbQueue = try DatabaseQueue(named: nil, configuration: makeConfiguration())
        return try AppDatabase(dbQueue: dbQueue).migrated()
    }

    // MARK: - Location

    /// Where the on-disk store lives inside a given Application Support folder.
    /// Pure path derivation — no directories are created.
    static func databaseURL(inApplicationSupport supportDirectory: URL) -> URL {
        supportDirectory
            .appendingPathComponent("Banjoman", isDirectory: true)
            .appendingPathComponent("Banjoman.sqlite", isDirectory: false)
    }

    /// `~/Library/Application Support/Banjoman/Banjoman.sqlite`, creating the
    /// containing directory when needed.
    static func defaultDatabaseURL(fileManager: FileManager = .default) throws -> URL {
        let supportDirectory = try fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true)
        let directory = supportDirectory.appendingPathComponent("Banjoman", isDirectory: true)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        return databaseURL(inApplicationSupport: supportDirectory)
    }

    // MARK: - Launch bootstrap

    /// Database opened at launch, or `nil` when bootstrap failed. Set once by
    /// `bootstrap()`; later beads read it to build the repository layer.
    private(set) static var live: AppDatabase?

    /// Opens the application-support database and runs migrations. Failures are
    /// logged rather than fatal so a corrupt store cannot prevent the app from
    /// launching its UI.
    @discardableResult
    static func bootstrap(fileManager: FileManager = .default) -> AppDatabase? {
        if let live {
            return live
        }
        do {
            let database = try open(at: defaultDatabaseURL(fileManager: fileManager))
            live = database
            return database
        } catch {
            NSLog("Banjoman: could not open local database: \(error)")
            return nil
        }
    }

    // MARK: - Migrations

    /// Applies every migration not yet recorded in `grdb_migrations`. GRDB only
    /// runs each identifier once, so calling this repeatedly is a no-op.
    @discardableResult
    func migrate() throws -> AppDatabase {
        try Self.migrator.migrate(dbQueue)
        return self
    }

    private func migrated() throws -> AppDatabase {
        try migrate()
    }

    /// Identifiers of the migrations already applied, in order.
    func appliedMigrations() throws -> [String] {
        try dbQueue.read { db in
            try Self.migrator.completedMigrations(db)
        }
    }

    /// Schema version from `PRAGMA user_version`, set by the migrations.
    var schemaVersion: Int {
        (try? dbQueue.read { db in
            try Int.fetchOne(db, sql: "PRAGMA user_version") ?? 0
        }) ?? 0
    }
}
