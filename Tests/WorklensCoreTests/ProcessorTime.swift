import Foundation

/// The processor time `body` uses, in seconds. A speed budget is checked against this and not
/// the wall clock: the whole suite runs in parallel, so on a busy machine most of the wall time
/// is spent waiting for a core. `body` is synchronous, so one thread does all of it.
func processorSeconds(_ body: () throws -> Void) rethrows -> Double {
    let started = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
    try body()
    return Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - started) / 1_000_000_000
}
