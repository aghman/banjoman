import Foundation

/// One module of the learning path (Rudiments, Rolls, Chords, Songs) as the
/// curriculum declares it: a position in the sequence and the gate that must be
/// cleared before it opens.
///
/// Schema v1 has no `modules` table — a module is the set of `lessons` sharing a
/// `module` value — so this metadata comes from `seed_data.json` (see
/// `SeedData.Module`) and is what `LearningPath` gates. `requiresStageID == nil`
/// means "no gate": the module is open on a fresh install.
///
/// This is a value type with no database and no view dependency, so the unlock
/// rules are unit-testable in isolation (ban-02f.1 acceptance criteria).
struct LearningStage: Identifiable, Equatable, Hashable, Sendable {

    /// Stable id, matching `lessons.module` (e.g. `"rudiments"`).
    let id: String
    /// Display name shown on the module card (e.g. `"Rudiments"`).
    let title: String
    /// 1-based position in the learning path.
    let order: Int
    /// Module whose completion gates this one, or `nil` when always unlocked.
    let requiresStageID: String?
    /// Completion fraction (0...1) required in `requiresStageID` before this
    /// module unlocks. Seeded from `unlock_requirement.completion_pct`.
    let unlockThreshold: Double

    init(
        id: String,
        title: String,
        order: Int,
        requiresStageID: String? = nil,
        unlockThreshold: Double = LearningPath.defaultUnlockThreshold
    ) {
        self.id = id
        self.title = title
        self.order = order
        self.requiresStageID = requiresStageID
        self.unlockThreshold = unlockThreshold
    }

    /// Percentage form of `unlockThreshold` for copy ("Complete 80% of Rolls…").
    var gatePercent: Int { Int((unlockThreshold * 100).rounded()) }
}

/// A module as the learner currently sees it: the stage metadata joined with
/// their progress and reduced to a lock state.
struct LearningModule: Identifiable, Equatable, Sendable {

    /// Lock/completion state of a module card (ARCHITECTURE.md: Locked →
    /// InProgress → Completed, plus "unlocked but not started").
    enum Status: String, Equatable, Sendable {
        case locked
        case available
        case inProgress
        case complete

        /// Badge text on the card.
        var displayName: String {
            switch self {
            case .locked: return "Locked"
            case .available: return "Unlocked"
            case .inProgress: return "In progress"
            case .complete: return "Completed"
            }
        }

        var isLocked: Bool { self == .locked }
    }

    let id: String
    let title: String
    let order: Int
    let status: Status
    /// Lessons stored in this module (0 when the content is not seeded yet).
    let totalLessons: Int
    let completedLessons: Int
    /// Sum of the module lessons' `est_minutes`, or `nil` when none declare one.
    let estMinutes: Int?
    /// Stage that gates this module, `nil` when the module is open by default.
    let gateStageID: String?
    /// Display name of the gating stage, used in the "locked" hint.
    let gateStageTitle: String?
    /// Fraction of the gating stage required to open this module.
    let gateThreshold: Double

    init(
        id: String,
        title: String,
        order: Int,
        status: Status,
        totalLessons: Int,
        completedLessons: Int,
        estMinutes: Int? = nil,
        gateStageID: String? = nil,
        gateStageTitle: String? = nil,
        gateThreshold: Double = LearningPath.defaultUnlockThreshold
    ) {
        self.id = id
        self.title = title
        self.order = order
        self.status = status
        self.totalLessons = totalLessons
        self.completedLessons = completedLessons
        self.estMinutes = estMinutes
        self.gateStageID = gateStageID
        self.gateStageTitle = gateStageTitle
        self.gateThreshold = gateThreshold
    }

    // MARK: - Derived values

    var isUnlocked: Bool { !status.isLocked }

    /// Completed / stored lessons (0 when the module has no lessons yet).
    var progress: Double {
        totalLessons == 0 ? 0 : Double(completedLessons) / Double(totalLessons)
    }

    var percentComplete: Int { Int((progress * 100).rounded()) }

    var lessonsRemaining: Int { max(totalLessons - completedLessons, 0) }

    /// Percentage form of `gateThreshold`.
    var gatePercent: Int { Int((gateThreshold * 100).rounded()) }

    /// `true` when this module has progressed far enough to open the module it
    /// gates. An empty module never clears its gate.
    var clearsGate: Bool {
        totalLessons > 0 && progress + LearningPath.gateEpsilon >= gateThreshold
    }

    /// Why the card is locked, e.g. "Complete 80% of Rolls to unlock".
    var lockHint: String? {
        guard status.isLocked else { return nil }
        let gate = gateStageTitle ?? gateStageID ?? "the previous module"
        return "Complete \(gatePercent)% of \(gate) to unlock \(title)"
    }

    /// One-line card subtitle describing what is left to do.
    var statusHint: String {
        switch status {
        case .locked:
            return lockHint ?? "Locked"
        case .available:
            return "\(totalLessons) lesson\(totalLessons == 1 ? "" : "s") to start"
                + estimatedMinutesSuffix
        case .inProgress:
            return "\(completedLessons) of \(totalLessons) lessons complete"
                + estimatedMinutesSuffix
        case .complete:
            return "All \(totalLessons) lessons complete"
        }
    }

    var estimatedMinutesSuffix: String {
        guard let estMinutes, estMinutes > 0 else { return "" }
        return " · ≈\(estMinutes) min"
    }
}

/// The ordered learning path plus the unlock rule: a module opens when the
/// module it names in its own unlock requirement has reached `unlockThreshold`
/// completion.
///
/// The rule is deliberately *direct* rather than transitive: `seed_data.json`
/// already chains the modules (rolls ← rudiments, chords ← rolls, songs ←
/// chords), so gating each module on its named predecessor reproduces
/// "Rudiments → Rolls → Chords → Songs" while staying a pure function of one
/// snapshot of progress. A stage whose gate names a module that is not in the
/// path is treated as ungated, so unknown or hand-added content is never
/// unreachable.
struct LearningPath: Equatable, Sendable {

    /// Module completion needed to unlock the next one (ARCHITECTURE.md).
    static let defaultUnlockThreshold: Double = 0.8

    /// Slack for the `progress >= threshold` comparison: 4/5 lessons is exactly
    /// 80%, and binary division must not be able to lose that boundary case.
    static let gateEpsilon: Double = 1e-9

    /// Stages in path order (1-based `order`, ties broken by id).
    private(set) var stages: [LearningStage]

    init(stages: [LearningStage]) {
        self.stages = stages.sorted { ($0.order, $0.id) < ($1.order, $1.id) }
    }

    // MARK: - Resolution

    /// Joins the path with the learner's stored lessons and completion, in path
    /// order. Module ids present in the database but not declared by the seed
    /// content are appended as new stages gated on the previous one, so a
    /// hand-added module shows up in the browser instead of being invisible.
    func modules(lessons: [Lesson], completedLessonIDs: Set<Int64>) -> [LearningModule] {
        let allStages = stagesExtending(to: lessons)
        let tallies = Self.tally(lessons: lessons, completedLessonIDs: completedLessonIDs)

        return allStages.map { stage in
            let tally = tallies[stage.id] ?? ModuleTally()
            let gate = stage.requiresStageID.flatMap { id in
                allStages.first(where: { $0.id == id })
            }
            let gateTally = gate.map { tallies[$0.id] ?? ModuleTally() }
            let threshold = stage.unlockThreshold

            let isUnlocked: Bool
            if let gate, let gateTally {
                isUnlocked = gateTally.clearsGate(threshold: threshold)
            } else {
                isUnlocked = true  // no gate, or a gate with no content to clear
            }

            let status: LearningModule.Status
            if !isUnlocked {
                status = .locked
            } else if tally.total > 0 && tally.completed >= tally.total {
                status = .complete
            } else if tally.completed > 0 {
                status = .inProgress
            } else {
                status = .available
            }

            return LearningModule(
                id: stage.id,
                title: stage.title,
                order: stage.order,
                status: status,
                totalLessons: tally.total,
                completedLessons: tally.completed,
                estMinutes: tally.minutes,
                gateStageID: gate?.id,
                gateStageTitle: gate?.title,
                gateThreshold: threshold)
        }
    }

    /// Stages plus derived ones for `lessons.module` values the path does not
    /// declare, appended in path order.
    private func stagesExtending(to lessons: [Lesson]) -> [LearningStage] {
        let declared = Set(stages.map(\.id))
        let storedIDs = Array(Set(lessons.map(\.module)))
            .filter { !declared.contains($0) && !$0.isEmpty }
            .sorted()
        guard !storedIDs.isEmpty else { return stages }

        var result = stages
        var order = (stages.map(\.order).max() ?? 0) + 1
        var previous = stages.last?.id
        for id in storedIDs {
            result.append(
                LearningStage(id: id, title: Self.displayName(forModule: id),
                              order: order, requiresStageID: previous))
            previous = id
            order += 1
        }
        return result
    }

    // MARK: - Continue rule

    /// The single "continue next" module rule, shared by the Lessons hub
    /// (`LearningViewModel.continueModuleID`) and the dashboard's next-lesson
    /// recommendation (`DashboardViewModel.nextLesson`) so they can never
    /// diverge (review rev-20261130-092950-2727 MINOR).
    ///
    /// The next module worth opening is an unlocked one that still has work to
    /// do: a module in progress wins, otherwise the first (in path order)
    /// unlocked module that is neither complete nor empty. A module that
    /// unlocked with zero stored lessons contributes nothing to continue, so
    /// it is excluded.
    ///
    /// - parameter modules: resolved path, in order (see `modules(lessons:)`).
    /// - returns: the module to open, or `nil` when nothing remains unlocked
    ///   with lessons left to do.
    static func continueModule(in modules: [LearningModule]) -> LearningModule? {
        let open = modules.filter {
            $0.isUnlocked && $0.totalLessons > 0 && $0.status != .complete
        }
        return open.first(where: { $0.status == .inProgress }) ?? open.first
    }

    /// `"open-tunes"` → `"Open Tunes"`: a readable title for content that has no
    /// seed metadata.
    static func displayName(forModule id: String) -> String {
        id.split(whereSeparator: { $0 == "-" || $0 == "_" || $0 == " " })
            .map { part in
                guard let first = part.first else { return String(part) }
                return first.uppercased() + part.dropFirst()
            }
            .joined(separator: " ")
    }

    // MARK: - Tallying

    /// Per-module lesson counts, completion and time estimate.
    struct ModuleTally: Equatable {
        var total = 0
        var completed = 0
        /// Minutes, `nil` until one lesson declares an estimate.
        var minutes: Int?

        mutating func record(isCompleted: Bool, estMinutes: Int?) {
            total += 1
            if isCompleted { completed += 1 }
            if let estMinutes { minutes = (minutes ?? 0) + estMinutes }
        }

        /// `true` when this module has reached `threshold` of its lessons.
        func clearsGate(threshold: Double) -> Bool {
            guard total > 0 else { return false }
            return Double(completed) / Double(total) + LearningPath.gateEpsilon >= threshold
        }
    }

    static func tally(lessons: [Lesson], completedLessonIDs: Set<Int64>) -> [String: ModuleTally] {
        var result: [String: ModuleTally] = [:]
        for lesson in lessons {
            var tally = result[lesson.module] ?? ModuleTally()
            let isCompleted = lesson.id.map { completedLessonIDs.contains($0) } ?? false
            tally.record(isCompleted: isCompleted, estMinutes: lesson.estMinutes)
            result[lesson.module] = tally
        }
        return result
    }
}

// MARK: - Seed metadata

extension [LearningStage] {

    /// The documented learning path, used when the bundled seed file cannot be
    /// read at all. Titles and gates match `seed_data.json`.
    static let fallbackCurriculum: [LearningStage] = [
        LearningStage(id: "rudiments", title: "Rudiments", order: 1, requiresStageID: nil),
        LearningStage(id: "rolls", title: "Rolls", order: 2, requiresStageID: "rudiments"),
        LearningStage(id: "chords", title: "Chords", order: 3, requiresStageID: "rolls"),
        LearningStage(id: "songs", title: "Songs", order: 4, requiresStageID: "chords"),
    ]

    /// Stages read from the parsed seed content, in declared `order`. Each
    /// module's `unlock_requirement` becomes its gate; a module that names no
    /// requirement is open from the start.
    ///
    /// - parameter seed: parsed `seed_data.json`, or `nil` to fall back to the
    ///   documented curriculum (no bundled resource, unreadable file).
    static func curriculum(from seed: SeedData?) -> [LearningStage] {
        guard let seed, !seed.modules.isEmpty else { return fallbackCurriculum }
        return seed.modules
            .sorted { ($0.order, $0.id) < ($1.order, $1.id) }
            .map { module in
                LearningStage(
                    id: module.id,
                    title: module.title,
                    order: module.order,
                    requiresStageID: module.unlockRequirement?.module,
                    unlockThreshold: Double(module.unlockRequirement?.completionPct ?? 80) / 100)
            }
    }
}
