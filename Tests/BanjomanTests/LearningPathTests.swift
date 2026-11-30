import XCTest
@testable import Banjoman

/// Unlock-gating suite for ban-02f.1 (`LearningPath` / `LearningModule`).
///
/// Pure model tests, no database and no views: the acceptance criterion
/// "fresh install: only Rudiments unlocked; completing 80% unlocks the next
/// module immediately" is a function of module completion, so it is pinned here
/// first and then again end-to-end in `LearningHubTests`.
final class LearningPathTests: XCTestCase {

    /// The shipped curriculum (rudiments 5, rolls 6, chords 5, songs 6 lessons).
    private func makePath() throws -> LearningPath {
        let seed = try SeedDataLoader.bundled().load()
        return LearningPath(stages: .curriculum(from: seed))
    }

    /// 22 lessons across the four modules, ids 1...22 in module order.
    private func makeLessons(perModule counts: [String: Int] = [
        "rudiments": 5, "rolls": 6, "chords": 5, "songs": 6,
    ]) -> [Lesson] {
        var id: Int64 = 0
        var lessons: [Lesson] = []
        for module in ["rudiments", "rolls", "chords", "songs"] {
            for order in 1...(counts[module] ?? 0) {
                id += 1
                lessons.append(Lesson(
                    id: id,
                    title: "\(module) \(order)",
                    module: module,
                    sortOrder: order,
                    estMinutes: 10))
            }
        }
        return lessons
    }

    private func completedIDs(from lessons: [Lesson], in module: String, count: Int) -> Set<Int64> {
        Set(lessons.filter { $0.module == module }.prefix(count).compactMap(\.id))
    }

    // MARK: - Curriculum metadata

    /// The gating metadata must come from `seed_data.json`, including the two
    /// spellings of the requirement key.
    func testStagesAreReadFromTheBundledSeedContent() throws {
        let seed = try SeedDataLoader.bundled().load()
        let stages = [LearningStage].curriculum(from: seed)

        XCTAssertEqual(stages.map(\.id), ["rudiments", "rolls", "chords", "songs"])
        XCTAssertEqual(stages.map(\.title), ["Rudiments", "Rolls", "Chords", "Songs"])
        XCTAssertEqual(stages.map(\.order), [1, 2, 3, 4])
        XCTAssertNil(stages[0].requiresStageID, "Rudiments must have no gate")
        XCTAssertEqual(stages[1].requiresStageID, "rudiments")
        XCTAssertEqual(stages[2].requiresStageID, "rolls")
        XCTAssertEqual(stages[3].requiresStageID, "chords")
        XCTAssertEqual(stages[1...].map(\.gatePercent), [80, 80, 80])
    }

    func testCurriculumFallsBackToDocumentedPathWithoutSeedData() {
        let stages = [LearningStage].curriculum(from: nil)

        XCTAssertEqual(stages, [LearningStage].fallbackCurriculum)
        XCTAssertEqual(stages.map(\.id), ["rudiments", "rolls", "chords", "songs"])
        XCTAssertEqual(stages.first?.requiresStageID, nil)
    }

    func testStagesSortByOrderNotDeclarationOrder() {
        let path = LearningPath(stages: [
            LearningStage(id: "songs", title: "Songs", order: 4, requiresStageID: "chords"),
            LearningStage(id: "chords", title: "Chords", order: 3, requiresStageID: "rolls"),
            LearningStage(id: "rudiments", title: "Rudiments", order: 1),
            LearningStage(id: "rolls", title: "Rolls", order: 2, requiresStageID: "rudiments"),
        ])
        XCTAssertEqual(path.stages.map(\.id), ["rudiments", "rolls", "chords", "songs"])
        XCTAssertEqual(path.modules(lessons: [], completedLessonIDs: []).map(\.id),
                       ["rudiments", "rolls", "chords", "songs"])
    }

    // MARK: - Acceptance criterion: fresh install

    func testFreshInstallUnlocksOnlyRudiments() throws {
        let modules = try makePath().modules(lessons: makeLessons(), completedLessonIDs: [])

        XCTAssertEqual(modules.map(\.status), [.available, .locked, .locked, .locked])
        XCTAssertEqual(modules.filter(\.isUnlocked).map(\.id), ["rudiments"])
        XCTAssertEqual(modules[1].lockHint, "Complete 80% of Rudiments to unlock Rolls")
        XCTAssertEqual(modules[3].lockHint, "Complete 80% of Chords to unlock Songs")
    }

    func testFreshEmptyStoreStillShowsTheWholePath() throws {
        let modules = try makePath().modules(lessons: [], completedLessonIDs: [])

        XCTAssertEqual(modules.map(\.id), ["rudiments", "rolls", "chords", "songs"])
        XCTAssertEqual(modules.map(\.totalLessons), [0, 0, 0, 0])
        XCTAssertEqual(modules.map(\.status), [.available, .locked, .locked, .locked])
        // An empty module clears no gate, so nothing downstream opens.
        XCTAssertFalse(modules[0].clearsGate)
    }

    // MARK: - Acceptance criterion: the 80% gate

    func testPartialCompletionBelowThresholdKeepsNextModuleLocked() throws {
        let lessons = makeLessons()
        let modules = try makePath().modules(
            lessons: lessons,
            completedLessonIDs: completedIDs(from: lessons, in: "rudiments", count: 3))

        XCTAssertEqual(modules[0].status, .inProgress)
        XCTAssertEqual(modules[0].percentComplete, 60)
        XCTAssertFalse(modules[0].clearsGate)
        XCTAssertEqual(modules[1].status, .locked)
        XCTAssertEqual(modules.filter { $0.id == "rolls" }.first?.isUnlocked, false)
    }

    /// Rudiments has 5 lessons: 4/5 is exactly 80%, so the gate opens at that
    /// boundary and not one lesson earlier.
    func testModuleUnlocksAtExactlyEightyPercent() throws {
        let lessons = makeLessons()
        let path = try makePath()

        let threeOfFive = path.modules(
            lessons: lessons, completedLessonIDs: completedIDs(from: lessons, in: "rudiments", count: 3))
        XCTAssertEqual(threeOfFive[0].percentComplete, 60)
        XCTAssertEqual(threeOfFive[1].status, .locked)

        let fourOfFive = path.modules(
            lessons: lessons, completedLessonIDs: completedIDs(from: lessons, in: "rudiments", count: 4))
        XCTAssertEqual(fourOfFive[0].percentComplete, 80)
        XCTAssertTrue(fourOfFive[0].clearsGate, "4 of 5 lessons is exactly the 80% gate")
        XCTAssertEqual(fourOfFive[1].status, .available)
        XCTAssertTrue(fourOfFive[1].isUnlocked, "Rolls must open the moment Rudiments hits 80%")
        // Chords still needs Rolls, not Rudiments.
        XCTAssertEqual(fourOfFive[2].status, .locked)
        XCTAssertEqual(fourOfFive[3].status, .locked)
    }

    /// Rolls has 6 lessons, so its 80% gate rounds up to 5 completions.
    func testThresholdRoundsUpForModulesWithSixLessons() throws {
        let lessons = makeLessons()
        let path = try makePath()

        let rollsFourDone = path.modules(
            lessons: lessons,
            completedLessonIDs: completedIDs(from: lessons, in: "rudiments", count: 5)
                .union(completedIDs(from: lessons, in: "rolls", count: 4)))
        XCTAssertEqual(rollsFourDone[0].percentComplete, 100)
        XCTAssertEqual(rollsFourDone[1].percentComplete, 67, "4 of 6 rounds to 67%")
        XCTAssertFalse(rollsFourDone[1].clearsGate)
        XCTAssertEqual(rollsFourDone[2].status, .locked)

        let rollsFiveDone = path.modules(
            lessons: lessons,
            completedLessonIDs: completedIDs(from: lessons, in: "rudiments", count: 5)
                .union(completedIDs(from: lessons, in: "rolls", count: 5)))
        XCTAssertEqual(rollsFiveDone[1].percentComplete, 83)
        XCTAssertTrue(rollsFiveDone[1].clearsGate)
        XCTAssertEqual(rollsFiveDone[2].status, .available)
        XCTAssertEqual(rollsFiveDone[3].status, .locked)
    }

    func testFullCompletionMarksModuleCompleteAndKeepsNextUnlocked() throws {
        let lessons = makeLessons()
        let modules = try makePath().modules(
            lessons: lessons,
            completedLessonIDs: completedIDs(from: lessons, in: "rudiments", count: 5))

        XCTAssertEqual(modules[0].status, .complete)
        XCTAssertEqual(modules[0].percentComplete, 100)
        XCTAssertEqual(modules[0].lessonsRemaining, 0)
        XCTAssertEqual(modules[0].statusHint, "All 5 lessons complete")
        XCTAssertEqual(modules[1].status, .available)
    }

    /// Documents the direct-gate rule (see `LearningPath`): each module is
    /// gated on the module its own unlock requirement names, so a complete Rolls
    /// opens Chords even when Rudiments is untouched. `seed_data.json` chains the
    /// requirements, so a learner following the path never sees this state.
    func testGateIsDirectRatherThanTransitive() throws {
        let lessons = makeLessons()
        let modules = try makePath().modules(
            lessons: lessons,
            completedLessonIDs: completedIDs(from: lessons, in: "rolls", count: 6))

        XCTAssertEqual(modules[0].status, .available)
        XCTAssertEqual(modules[1].status, .locked)
        XCTAssertEqual(modules[2].status, .available,
                       "Chords is gated on Rolls' own tally, which is complete")
    }

    // MARK: - Card data

    func testCardDataAggregatesLessonCountsAndEstimates() throws {
        let modules = try makePath().modules(lessons: makeLessons(), completedLessonIDs: [])

        XCTAssertEqual(modules.map(\.totalLessons), [5, 6, 5, 6])
        XCTAssertEqual(modules.map(\.estMinutes), [50, 60, 50, 60])
        XCTAssertEqual(modules[0].statusHint, "5 lessons to start · ≈50 min")
        XCTAssertNil(modules[0].lockHint)
        XCTAssertNotNil(modules[1].lockHint)
    }

    func testModulesWithoutEstimatesOmitTheMinutesSuffix() throws {
        let lessons: [Lesson] = [
            Lesson(id: 1, title: "A", module: "rudiments", sortOrder: 1),
            Lesson(id: 2, title: "B", module: "rudiments", sortOrder: 2),
        ]
        let modules = try makePath().modules(lessons: lessons, completedLessonIDs: [1])

        XCTAssertNil(modules[0].estMinutes)
        XCTAssertEqual(modules[0].statusHint, "1 of 2 lessons complete")
        XCTAssertEqual(modules[0].percentComplete, 50)
    }

    // MARK: - Defensive cases

    /// A stage that declares no requirement is open whatever else is happening
    /// in the path, even when its lessons are already finished.
    func testModuleWithoutADeclaredGateIsAlwaysUnlocked() {
        let path = LearningPath(stages: [
            LearningStage(id: "rudiments", title: "Rudiments", order: 1),
            LearningStage(id: "freeplay", title: "Free Play", order: 2, requiresStageID: nil),
        ])
        let modules = path.modules(
            lessons: [Lesson(id: 1, title: "T", module: "freeplay", sortOrder: 1)],
            completedLessonIDs: [1])

        XCTAssertEqual(modules.map(\.status), [.available, .complete])
        XCTAssertTrue(modules[1].isUnlocked)
    }

    /// A gate naming a module that no longer exists must not make content
    /// unreachable.
    func testGateNamingAnUnknownModuleLeavesTheModuleUnlocked() {
        let path = LearningPath(stages: [
            LearningStage(id: "rolls", title: "Rolls", order: 2, requiresStageID: "ghost"),
        ])
        let modules = path.modules(lessons: [], completedLessonIDs: [])

        XCTAssertEqual(modules.count, 1)
        XCTAssertEqual(modules[0].status, .available)
        XCTAssertNil(modules[0].gateStageID)
    }

    /// Content added outside the seed file (a hand-inserted module) still shows
    /// up, appended after the declared path and gated on the module before it.
    func testUndeclaredStoredModuleIsAppendedToThePath() throws {
        var lessons = makeLessons()
        lessons.append(Lesson(id: 100, title: "Cumberland Gap", module: "open-tunes", sortOrder: 1))

        let modules = try makePath().modules(lessons: lessons, completedLessonIDs: [100])

        XCTAssertEqual(modules.map(\.id), ["rudiments", "rolls", "chords", "songs", "open-tunes"])
        XCTAssertEqual(modules[4].title, "Open Tunes")
        XCTAssertEqual(modules[4].order, 5)
        XCTAssertEqual(modules[4].status, .locked)
        XCTAssertEqual(modules[4].gateStageID, "songs")
        XCTAssertEqual(modules[4].lockHint, "Complete 80% of Songs to unlock Open Tunes")
    }

    func testDisplayNameHyphenatesNicely() {
        XCTAssertEqual(LearningPath.displayName(forModule: "open-tunes"), "Open Tunes")
        XCTAssertEqual(LearningPath.displayName(forModule: "melodic_clawhammer"), "Melodic Clawhammer")
        XCTAssertEqual(LearningPath.displayName(forModule: "songs"), "Songs")
    }

    func testLessonsWithoutAnIDCannotCountAsComplete() {
        // A row that has not been inserted yet has no id, so it can never appear
        // in `completedLessonIDs`; the tally still counts it in the total.
        let path = LearningPath(stages: [LearningStage(id: "rudiments", title: "Rudiments", order: 1)])
        let modules = path.modules(
            lessons: [Lesson(title: "Unsaved", module: "rudiments", sortOrder: 1)],
            completedLessonIDs: [7])

        XCTAssertEqual(modules[0].totalLessons, 1)
        XCTAssertEqual(modules[0].completedLessons, 0)
        XCTAssertEqual(modules[0].status, .available)
    }
}
