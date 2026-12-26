/// All values are milliseconds. Feed one independent measurement per call,
/// with the local output playing at the current trial delay. A retry never
/// authorizes a change to the user's saved delay.
struct CalibrationLoop {
    enum Decision: Equatable {
        case retry
        case apply(Double)
        case fail
    }

    private static let range = 300.0...3500.0
    private static let tolerance = 3.0
    private static let agreement = 8.0
    private static let limit = 4

    private(set) var trial: Double
    private var attempts = 0
    private var previous: (target: Double, error: Double)?
    private var finished = false

    init(original: Double) {
        // The calibration player clamps the delay and Tuning persists whole
        // milliseconds. Measure the exact value that could later be saved.
        let range = Self.range
        trial = original.isFinite ? min(range.upperBound, max(range.lowerBound, original.rounded())) : range.lowerBound
        finished = !original.isFinite
    }

    /// Positive residual means HomePod arrives later, so delay the Mac more.
    /// A missing result consumes a round without moving the trial.
    mutating func accept(_ residual: Double?) -> Decision {
        guard !finished else { return .fail }
        attempts += 1
        guard let residual else {
            let required = previous == nil ? 2 : 1
            return attempts + required <= Self.limit ? .retry : finish(.fail)
        }
        let target = trial + residual
        let error = abs(residual)
        guard residual.isFinite, Self.range.contains(target.rounded()) else { return finish(.fail) }

        if let previous {
            let difference = abs(target - previous.target)
            if error <= Self.tolerance && difference <= Self.agreement {
                // Apply the delay actually heard, never an untested estimate.
                return finish(.apply(trial))
            }
            // After a correction, require progress. Outside the normal jitter
            // budget, a repeat must remove at least half the preceding error.
            if previous.error > Self.tolerance {
                guard error < previous.error,
                      difference <= Self.agreement || error <= previous.error / 2 else { return finish(.fail) }
            } else if difference > Self.agreement {
                return finish(.fail)
            }
        }
        guard attempts < Self.limit else { return finish(.fail) }
        previous = (target, error)
        if error > Self.tolerance { trial = target.rounded() }
        return .retry
    }

    private mutating func finish(_ decision: Decision) -> Decision {
        finished = true
        return decision
    }
}
