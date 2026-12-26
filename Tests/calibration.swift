import Foundation

private var seed: UInt64 = 9711
private func noise() -> Float {
    seed = seed &* 6364136223846793005 &+ 1
    return Float(Int32(truncatingIfNeeded: seed >> 32)) / Float(Int32.max)
}

func simulate(_ rate: Double, offset: Double, spacing: Double = 1.2,
              localGain: Float = 0.55, remoteGain: Float = 0.25, hiss: Float = 0.008,
              localCount: Int = 3, remoteCount: Int = 3, echo: Float = 0,
              echoDelay: Double = 0.009, echoRemoteOnly: Bool = false, jitter: [Double] = [0,0,0,0],
              tone: Float = 0, clockRatio: Double = 1,
              gains: [Float] = [1,1,1,1], remoteFrames: [Float] = [1],
              localJitter: [Double] = [0,0,0,0]) -> [Float] {
    let localAt = 0.287 + max(0, -offset)
    let remoteAt = localAt + offset
    let length = max(localAt, remoteAt) + Double(max(3, localCount, remoteCount)) * spacing + echoDelay + 0.25
    var samples = (0..<Int(rate * length)).map {
        noise() * hiss + tone * Float(sin(2 * .pi * 440 * Double($0) / rate))
    }
    for remote in [false, true] {
        let wave = CalibrationDSP.pulse(remote: remote, sampleRate: rate * clockRatio)
        let gain = remote ? remoteGain : localGain
        for k in 0..<(remote ? remoteCount : localCount) {
            let onset = remote ? remoteAt + jitter[k] : localAt + localJitter[k]
            let start = Int(((onset + Double(k) * spacing * clockRatio) * rate).rounded())
            for i in wave.indices {
                let frame = i * remoteFrames.count / wave.count
                let value = gains[k] * gain * wave[i] * (remote ? remoteFrames[frame] : 1)
                samples[start + i] += value
                if remote || !echoRemoteOnly {
                    samples[start + i + Int((echoDelay * rate).rounded())] += echo * value
                }
            }
        }
    }
    return samples
}

private var longest = 0.0
private var failures = 0
func check(_ label: String, _ audio: [Float], _ rate: Double, expected: Double?, spacing: Double = 1.2) {
    let tick = Date()
    let measured = CalibrationDSP.estimate(samples: audio, sampleRate: rate, spacing: spacing)
    let elapsed = Date().timeIntervalSince(tick)
    longest = max(elapsed, longest)
    let pass: Bool
    if let expected, let measured {
        pass = abs(measured - expected) <= 0.65
    } else {
        pass = expected == nil && measured == nil
    }
    print(pass ? "PASS" : "FAIL", label, measured.map { String(format: "%.3f ms", $0) } ?? "rejected",
          String(format: "(%.3f s)", elapsed))
    if !pass { failures += 1 }
}

for rate: Double in [8000, 16000, 22050, 44100, 48000, 96000, 192000] {
    for remote in [false, true] {
        let wave = CalibrationDSP.pulse(remote: remote, sampleRate: rate)
        precondition(abs(Double(wave.count) / rate - 0.12) < 0.0001)
        precondition(wave.first == 0 && wave.last == 0 && wave.allSatisfy { abs($0) <= 0.15 })
    }
    check("rate \(rate)", simulate(rate, offset: 1.7134), rate, expected: 1713.4)
}
let rate = 48_000.0
for delta in [0.0, -0.0083, 0.0045, 1.2, -1.2, -2.4755, 4.0] {
    check("offset \(delta)", simulate(rate, offset: delta, echo: 0.53), rate, expected: delta * 1000)
}
check("alternate spacing", simulate(rate, offset: 0.499, spacing: 0.61), rate, expected: 499, spacing: 0.61)
check("dominant reflection", simulate(rate, offset: 0.153, echo: 1.4, echoRemoteOnly: true), rate, expected: 153)
check("quiet simultaneous remote", simulate(rate, offset: 0, localGain: 1, remoteGain: 0.08, hiss: 0.002), rate, expected: 0)
check("inverted polarity", simulate(rate, offset: -1.1, localGain: -0.25, remoteGain: 0.045, hiss: 0.004), rate, expected: -1100)
check("clock drift", simulate(rate, offset: 0.221, clockRatio: 1.0001), rate, expected: 221)
check("noise plus music tone", simulate(rate, offset: 0.007, hiss: 0.045, tone: 0.05), rate, expected: 7)
check("uneven packets", simulate(rate, offset: 1.01, jitter: [0, 0.001, -0.001]), rate, expected: 1010)
check("missing remote", simulate(rate, offset: 2, remoteCount: 0), rate, expected: nil)
check("missing local", simulate(rate, offset: 2, localCount: 0), rate, expected: nil)
check("missing third remote", simulate(rate, offset: 1.2, remoteCount: 2), rate, expected: nil)
check("noise only", simulate(rate, offset: 0, localCount: 0, remoteCount: 0), rate, expected: nil)
check("ambient tone", simulate(rate, offset: 1.5, localCount: 0, remoteCount: 0, tone: 0.25), rate, expected: nil)
check("long competing echo", simulate(rate, offset: 0.1, echo: 0.91, echoDelay: 0.087, echoRemoteOnly: true), rate, expected: nil)
check("ambiguous fourth pulse", simulate(rate, offset: 0.45, remoteCount: 4), rate, expected: nil)
check("unstable delay", simulate(rate, offset: 1.01, jitter: [0, 0.021, -0.02]), rate, expected: nil)
check("silence", [Float](repeating: 0, count: 240000), rate, expected: nil)
check("truncated", [Float](repeating: 1, count: 12), rate, expected: nil)
check("bad rate", [], .nan, expected: nil)
func diagnose(_ label: String, _ samples: [Float], _ expected: CalibrationDSP.Result) {
    let result = CalibrationDSP.analyze(samples: samples, sampleRate: rate)
    let pass = result == expected
    print(pass ? "PASS" : "FAIL", label, result)
    if !pass { failures += 1 }
}
diagnose("signed estimate", simulate(rate, offset: -0.01), .success(-10))
diagnose("local inaudible", simulate(rate, offset: 0.5, localCount: 0), .noLocal)
diagnose("remote inaudible", simulate(rate, offset: 2, remoteCount: 0), .noRemote)
diagnose("partial remote", simulate(rate, offset: 2, remoteCount: 2), .noRemote)
diagnose("both inaudible", simulate(rate, offset: 0, localCount: 0, remoteCount: 0), .neither)
diagnose("silence", [Float](repeating: 0, count: 240000), .neither)
diagnose("ambiguous train", simulate(rate, offset: 1.1, localCount: 4), .unstable)
diagnose("unstable spacing", simulate(rate, offset: 1.01, jitter: [0, 0.021, -0.02]), .unstable)
diagnose("unstable difference", simulate(rate, offset: 1.2, jitter: [0, 0.005, -0.005]), .unstable)
check("30dB gain change", simulate(rate, offset: 0.267, hiss: 0.0004,
      gains: [1, 0.03, 0.34]), rate, expected: 267)
check("AGC plus DC bias", simulate(rate, offset: 1.84, hiss: 0.0008, echo: 0.67,
      gains: [1, 0.03, 0.34]).map { $0 + 0.1 }, rate, expected: 1840)
check("processed remote", simulate(rate, offset: 0.115, hiss: 0.002,
      remoteFrames: [1,-1,1,-1]), rate, expected: 115)
check("gated remote", simulate(rate, offset: 1.988, hiss: 0.002,
      remoteFrames: [1,0.1,1,0,0.7,0]), rate, expected: 1988)
check("distant gated remote", simulate(rate, offset: 1.988, remoteGain: 0.032, hiss: 0.004,
      remoteFrames: [0,0.1,1,1,0.7,0]), rate, expected: 1988)
check("processed partial train", simulate(rate, offset: 0.115, hiss: 0.002,
      remoteCount: 2, remoteFrames: [1,-1,1,-1]), rate, expected: nil)
check("loud clipped local only", simulate(rate, offset: 0.045, localGain: 1, hiss: 0,
      remoteCount: 0).map { max(-0.02, min(0.02, $0)) }, rate, expected: nil)
check("gated remote only", simulate(rate, offset: 0.045, hiss: 0, localCount: 0,
      remoteFrames: [0,0.1,1,1,0.7,0]), rate, expected: nil)
// Reconstruct the observed inter-pulse timing using synthetic sweeps. One
// earlier secondary peak in a single repeat must not relocate a whole train.
var room = simulate(rate, offset: 0.755, localGain: 0.11, remoteGain: 0.12,
                    hiss: 0.025, jitter: [0,-0.002,-0.003], localJitter: [0,0.003,0])
let secondary = CalibrationDSP.pulse(remote: false, sampleRate: rate)
for i in secondary.indices { room[Int(1.475 * rate) + i] += 0.053 * secondary[i] }
check("room with one early secondary peak", room, rate, expected: 752)
check("room with 7ms spread", simulate(rate, offset: 0.798, localGain: 0.11, remoteGain: 0.12,
      hiss: 0.025, jitter: [0,0.006,0.003], localJitter: [0,-0.001,-0.001]), rate, expected: 802)
check("8ms spread", simulate(rate, offset: 0.8, jitter: [0,0.008,0.004]), rate, expected: 804)
check("9ms spread between speakers", simulate(rate, offset: 0.8, jitter: [0,0.005,0.004],
      localJitter: [0,-0.004,0]), rate, expected: nil)
check("common route spacing drifts over 8ms", simulate(rate, offset: 0.8, jitter: [0,0.005,-0.005],
      localJitter: [0,0.005,-0.005]), rate, expected: nil)
check("jitter plus competing train", simulate(rate, offset: 0.8, echo: 0.92, echoDelay: 0.071,
      echoRemoteOnly: true, jitter: [0,0.006,0.003]), rate, expected: nil)
check("distinct quieter fourth pulse", simulate(rate, offset: 0.8, hiss: 0.0001, remoteCount: 4,
      gains: [1,1,1,0.2]), rate, expected: nil)
let weak = CalibrationDSP.diagnostics(samples: simulate(rate, offset: 1.02, remoteCount: 2), sampleRate: rate)
print(weak.summary)
precondition(weak.result == .noRemote && weak.local.count == 3 && weak.remote.count == 3)
precondition(weak.peakDB > weak.rmsDB && weak.rmsDB > -65)
precondition(weak.local.allSatisfy { $0.correlation > 0.9 && $0.prominenceDB > 12 })
let silent = CalibrationDSP.diagnostics(samples: [], sampleRate: rate)
precondition(silent.local.isEmpty && silent.remote.isEmpty && silent.peakDB == -120 && silent.rmsDB == -120)
print(String(format: "Slowest estimate %.3f s, %d failures", longest, failures))
if failures > 0 { exit(1) }
