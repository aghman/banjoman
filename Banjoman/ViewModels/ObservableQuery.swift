import Foundation
import GRDB

/// View-model store that follows one repository `ValueObservation`.
///
/// It is the only place in the app that starts an observation: repositories
/// hand out `ValueObservation` values, view models wrap them here, and fresh
/// values land on the main actor (GRDB's `.mainActor` scheduler), where
/// `@Observable` turns them into SwiftUI invalidations. Test doubles can point
/// the same type at an in-memory database.
///
/// ```swift
/// let model = ObservableQuery<[Lesson]>([])
/// model.start(lessonRepository.observeAll(), in: database.dbQueue)
/// // …later, any write through any repository updates `model.value`.
/// model.stop()
/// ```
///
/// The observation lives until `stop()` is called or the model is deallocated
/// (GRDB cancels an observation when its cancellable goes away). Failures end
/// the observation and are reported through `error`; call `start` again to
/// retry.
@MainActor
@Observable
final class ObservableQuery<Value: Sendable> {

    /// Latest value fetched from the database.
    private(set) var value: Value

    /// `true` once the first value has arrived. Useful to show a loading state
    /// without mistaking the initial value for real data.
    private(set) var isLoaded = false

    /// Set when the observation fails; `nil` otherwise.
    private(set) var error: (any Error)?

    /// `true` while an observation is running.
    private(set) var isObserving = false

    @ObservationIgnored private var cancellable: AnyDatabaseCancellable?

    /// - parameter initialValue: value exposed before the first fetch arrives.
    init(_ initialValue: Value) {
        self.value = initialValue
    }

    /// Starts observing, replacing any observation already running.
    func start(
        _ observation: ValueObservation<ValueReducers.Fetch<Value>>,
        in reader: any DatabaseReader
    ) {
        stop()
        error = nil
        isObserving = true
        cancellable = observation.start(
            in: reader,
            onError: { [weak self] error in
                guard let self else { return }
                self.error = error
                self.isObserving = false
                self.cancellable = nil
            },
            onChange: { [weak self] value in
                guard let self else { return }
                self.value = value
                self.isLoaded = true
            })
    }

    /// Stops observing; `value` keeps its last fetched contents.
    func stop() {
        cancellable?.cancel()
        cancellable = nil
        isObserving = false
    }
}
