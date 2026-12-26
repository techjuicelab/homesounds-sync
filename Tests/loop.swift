typealias Step = (residual: Double?, decision: CalibrationLoop.Decision, trial: Double)

var cases = 0
func check(_ name: String, _ original: Double, _ initial: Double, _ steps: [Step]) {
    var loop = CalibrationLoop(original: original)
    precondition(loop.trial == initial, name)
    precondition(!steps.isEmpty && steps.count <= 4 && steps.last!.decision != .retry, name)
    for step in steps {
        let played = loop.trial
        let decision = loop.accept(step.residual)
        precondition(decision == step.decision && loop.trial == step.trial, name)
        if case .apply(let saved) = decision {
            precondition(saved == played && abs(step.residual!) <= 3, name)
        }
    }
    precondition(loop.accept(0) == .fail, "terminal decision reused: \(name)")
    cases += 1
}

check("positive correction", 300, 300, [(752.4, .retry, 1052), (2, .apply(1052), 1052)])
check("negative correction", 2000, 2000, [(-958.6, .retry, 1041), (-2.9, .apply(1041), 1041)])
check("already aligned", 1050.7, 1051, [(0, .retry, 1051), (0, .apply(1051), 1051)])
check("tolerance inclusive", 1000, 1000, [(-3, .retry, 1000), (3, .apply(1000), 1000)])
check("unverified fractional correction", 1000, 1000,
      [(4.6, .retry, 1005), (3.01, .retry, 1008), (1.2, .apply(1008), 1008)])
check("small then correct", 1000, 1000,
      [(-2, .retry, 1000), (5, .retry, 1005), (-1, .apply(1005), 1005)])
check("adaptive settling", 300, 300,
      [(752, .retry, 1052), (50, .retry, 1102), (-9, .retry, 1093), (2, .apply(1093), 1093)])
check("missing first and third", 800, 800,
      [(nil, .retry, 800), (210, .retry, 1010), (nil, .retry, 1010), (-1, .apply(1010), 1010)])
check("missing until impossible", 800, 800, [(nil, .retry, 800), (nil, .retry, 800), (nil, .fail, 800)])
check("one precise reading insufficient", 800, 800,
      [(nil, .retry, 800), (nil, .retry, 800), (0, .retry, 800), (nil, .fail, 800)])
check("unverified at limit", 800, 800,
      [(nil, .retry, 800), (nil, .retry, 800), (100, .retry, 900), (4, .fail, 900)])
check("improving but never verified", 800, 800,
      [(200, .retry, 1000), (-50, .retry, 950), (12, .retry, 962), (-4, .fail, 962)])
check("diverging", 1000, 1000, [(18, .retry, 1018), (25, .fail, 1018)])
check("oscillating", 1000, 1000, [(18, .retry, 1018), (-18, .fail, 1018)])
check("weak progress", 1000, 1000, [(100, .retry, 1100), (-70, .fail, 1100)])
check("route changed", 1000, 1000, [(-3, .retry, 1000), (6, .fail, 1000)])
check("lower clamp", -12, 300, [(100, .retry, 400), (0, .apply(400), 400)])
check("upper clamp", 20000, 3500, [(-2000, .retry, 1500), (1, .apply(1500), 1500)])
check("too low", 400, 400, [(-101, .fail, 400)])
check("too high", 3400, 3400, [(101, .fail, 3400)])
for value: Double in [.infinity, -.infinity, .nan] {
    check("invalid original", value, 300, [(0, .fail, 300)])
    check("invalid residual", 1200, 1200, [(0, .retry, 1200), (value, .fail, 1200)])
}
print("PASS \(cases) calibration loop scenarios")
