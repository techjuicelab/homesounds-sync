import Foundation

@main enum MusicComparisonTests {
    static func main() {
        var seed: UInt64 = 221
        func noise() -> Float {
            seed = seed &* 6364136223846793005 &+ 1
            return Float(Int32(truncatingIfNeeded: seed >> 32)) / Float(Int32.max)
        }

        let rate = 48_000
        let count = 15 * rate
        var song = [Float](repeating: 0, count: count)
        var low: Float = 0
        for i in song.indices {
            let t = Double(i) / Double(rate)
            low += 0.23 * (noise() - low)
            let freq = Double([220,277,330,370,415,294][Int(t * 3) % 6])
            let tone = Float(sin(2 * .pi * freq * t) + 0.6 * sin(2 * .pi * freq * 2 * t))
            song[i] = 0.28 * tone + (0.18 + 0.8 * Float(exp(-10 * t.truncatingRemainder(dividingBy: 0.5)))) * low
        }

        func resample(_ x: [Float], rate target: Int) -> [Float] {
            guard target != rate else { return x }
            return (0..<(target * 15)).map { i in
                let p = Double(i * rate) / Double(target)
                let j = Int(p)
                return x[j] + Float(p - Double(j)) * (x[min(j + 1, x.count - 1)] - x[j])
            }
        }
        var failures = 0
        func check(_ label: String, trial: Double = 903, micLag: Double = 200,
                   residual: Double = 0, refHz: Int = 48000, micHz: Int = 48000,
                   local: Float = -0.4, remote: Float = 0.19, echo: Float = 0.37,
                   source: [Float]? = nil, jumps: Bool = false, trim: Double = 0, reject: Bool = false) {
            let x = source ?? song
            var mic = (0..<count).map { _ in noise() * 0.025 }
            for air in [false, true] {
                let lag = trial + micLag + (air ? residual : 0)
                let offset = Int((lag * Double(rate) / 1000).rounded())
                let gain = air ? remote : local
                for i in x.indices {
                    if air && i < 5 * rate || !air && i >= 5 * rate && i < 10 * rate { continue }
                    let p = i + offset + (jumps && air ? (i / rate) * 1250 : 0)
                    guard p >= 0, p + 2490 < count else { continue }
                    mic[p] += gain * x[i]
                    mic[p + 481] += echo * gain * x[i]
                    mic[p + 1431] -= 0.19 * gain * x[i]
                    mic[p + 2490] += 0.1 * gain * x[i]
                }
            }
            var recording = resample(mic, rate: micHz)
            recording.removeLast(Int(trim * Double(micHz)))
            let value = MusicAnalysis.compare(reference: resample(x, rate: refHz), mic: recording,
                                              referenceRate: Double(refHz), micRate: Double(micHz), trial: trial)
            let ok = reject ? value == nil : value.map { abs($0 - residual) < 0.45 } ?? false
            if !ok { failures += 1 }
            print(ok ? "PASS" : "FAIL", label, value.map { String(format: "%+.2f ms", $0) } ?? "rejected")
        }

        check("aligned")
        check("sub-millisecond", residual: 0.5)
        check("remote later", residual: 14.5)
        check("remote earlier", residual: -43.25)
        check("44.1 kHz input", residual: -8.5, micHz: 44100)
        check("44.1 kHz reference", residual: 4.25, refHz: 44100)
        check("short trial", trial: 300, micLag: -320, residual: 88, micHz: 44100)
        check("long trial, short tail", trial: 3500, micLag: 600, residual: 498, refHz: 44100, micHz: 44100, trim: 0.4)
        check("maximum correction", trial: 3000, micLag: 0, residual: -499, micHz: 16000)
        check("beyond limit", residual: 505, reject: true)
        check("no remote", remote: 0, reject: true)
        check("no local", local: 0, reject: true)
        check("noise", local: 0, remote: 0, reject: true)
        check("incomplete recording", trim: 1.0, reject: true)
        check("no useful song", source: [Float](repeating: 0, count: count), reject: true)
        var gap = song
        for i in (5 * rate)..<(8 * rate) { gap[i] = 0 }
        check("too little isolated playback", source: gap, reject: true)
        check("similar echo", echo: 0.99, reject: true)
        check("unstable", jumps: true, reject: true)
        let repeated = (0..<count).map { song[$0 % (5 * rate)] }
        check("ambiguous loop", source: repeated, reject: true)
        let sine = (0..<count).map { Float(sin(2 * .pi * 440 * Double($0) / Double(rate))) }
        check("sine", source: sine, reject: true)
        let fs = Double(rate)
        precondition(MusicAnalysis.compare(reference: song, mic: [], referenceRate: fs, micRate: fs, trial: 903) == nil)
        precondition(MusicAnalysis.compare(reference: song, mic: song, referenceRate: .nan, micRate: fs, trial: 903) == nil)
        precondition(MusicAnalysis.compare(reference: song, mic: song, referenceRate: fs, micRate: fs, trial: .nan) == nil)
        var invalid = song
        invalid[0] = .infinity
        precondition(MusicAnalysis.compare(reference: song, mic: invalid, referenceRate: fs, micRate: fs, trial: 903) == nil)
        if failures > 0 { exit(1) }
    }
}
