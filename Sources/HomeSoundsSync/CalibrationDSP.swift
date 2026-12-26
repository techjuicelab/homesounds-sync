import Accelerate
import Foundation

/// Offline acoustic timing. All positions are in one mono microphone timeline.
/// Neither the microphone's startup latency nor the host clock enters the result.
enum CalibrationDSP {
    enum Result: Equatable, Sendable {
        case success(Double)
        case noLocal, noRemote, neither, unstable
    }

    private enum Train {
        case missing, unstable, matched([Int])
    }

    private static let duration = 0.120
    private static let maximumSpread = 0.008 // seconds, peak-to-peak across all three hits

    /// Different sweep directions and non-overlapping bands keep the quieter
    /// speaker identifiable even when the two arrivals nearly coincide.
    static func pulse(remote: Bool, sampleRate: Double) -> [Float] {
        sweep(remote: remote, rate: sampleRate, phase: 0)
    }

    private static func sweep(remote: Bool, rate: Double, phase: Double) -> [Float] {
        guard (8_000...384_000).contains(rate) else { return [] }
        let start = remote ? 2_890.0 : 530.0
        let end = remote ? 1_780.0 : 1_630.0
        let slope = (end - start) / duration
        let count = Int((rate * duration).rounded())
        var result = [Float](repeating: 0, count: count)
        for i in result.indices {
            let t = Double(i) / rate
            let edge = Double(min(i, count - 1 - i)) / rate
            let window = 0.5 - 0.5 * cos(.pi * min(1, edge / 0.012))
            result[i] = Float(0.15 * window * sin(2 * .pi * t * (start + 0.5 * slope * t) + phase))
        }
        return result
    }

    /// Positive means the local output must be delayed. A negative value means
    /// the remote arrived first. An inconclusive recording never returns zero.
    static func estimate(samples: [Float], sampleRate: Double, spacing: Double = 1.2) -> Double? {
        if case let .success(ms) = analyze(samples: samples, sampleRate: sampleRate, spacing: spacing) {
            return ms
        }
        return nil
    }

    /// The outcome contains only timing or a diagnosis. A missing route means
    /// too few detectable pulses for that speaker, including partial trains.
    static func analyze(samples: [Float], sampleRate: Double, spacing: Double = 1.2) -> Result {
        diagnostics(samples: samples, sampleRate: sampleRate, spacing: spacing).result
    }

    struct Hit: Sendable {
        let timeMS: Double
        let correlation: Double
        let prominenceDB: Double
    }

    struct Diagnostics: Sendable {
        let result: Result
        let peakDB: Double
        let rmsDB: Double
        let local: [Hit]
        let remote: [Hit]

        /// The strongest plausible three positions are shown even on a failed
        /// match. They are diagnostic candidates, never a second estimate.
        var summary: String {
            func format(_ hits: [Hit]) -> String {
                guard !hits.isEmpty else { return "—" }
                return hits.map {
                    String(format: "%.0fms %.2f %+.0fdB", $0.timeMS, $0.correlation, $0.prominenceDB)
                }.joined(separator: " · ")
            }
            return String(format: "Peak %.1f / RMS %.1f dBFS", peakDB, rmsDB)
                + "\nMac  " + format(local) + "\nAirPlay  " + format(remote)
        }
    }

    static func diagnostics(samples: [Float], sampleRate: Double, spacing: Double = 1.2) -> Diagnostics {
        var peak: Float = 0
        var rms: Float = 0
        if !samples.isEmpty {
            vDSP_maxmgv(samples, 1, &peak, vDSP_Length(samples.count))
            vDSP_rmsqv(samples, 1, &rms, vDSP_Length(samples.count))
        }
        func report(_ result: Result, _ local: [Hit] = [], _ remote: [Hit] = []) -> Diagnostics {
            func db(_ value: Float) -> Double {
                value.isFinite ? 20 * log10(max(0.000001, Double(value))) : -120
            }
            return Diagnostics(result: result, peakDB: db(peak), rmsDB: db(rms), local: local, remote: remote)
        }
        guard (8_000...384_000).contains(sampleRate), (0.25...10).contains(spacing),
              Double(samples.count) >= (2 * spacing + duration - 0.01) * sampleRate,
              Double(samples.count) <= sampleRate * 30, peak > 0,
              samples.allSatisfy({ $0.isFinite }) else { return report(.neither) }

        // Block averaging keeps correlation work bounded for high-rate USB
        // microphones. The common half-block delay cancels in the difference.
        let stride = max(1, Int((sampleRate / 12_000).rounded()))
        let rate = sampleRate / Double(stride)
        var audio = [Float](repeating: 0, count: samples.count / stride)
        let box = [Float](repeating: 1 / Float(stride), count: stride)
        vDSP_desamp(samples, vDSP_Stride(stride), box, &audio, vDSP_Length(audio.count), vDSP_Length(stride))
        var energy = [Double](repeating: 0, count: audio.count + 1)
        // Remove DC and attenuate low-frequency rumble before measuring
        // normalized correlation. Keep raw dBFS levels for diagnostics.
        var low = Double(audio[0])
        let alpha = 1 - exp(-2 * Double.pi * 350 / rate)
        for i in audio.indices {
            let x = Double(audio[i]) - low
            low += alpha * x
            audio[i] = Float(x)
            energy[i + 1] = energy[i] + x * x
        }
        guard energy[audio.count] > 0 else { return report(.neither) }
        let (local, left) = arrivals(audio, energy, rate, spacing, remote: false)
        let (remote, right) = arrivals(audio, energy, rate, spacing, remote: true)
        let result: Result
        switch (local, remote) {
        case (.missing, .missing): result = .neither
        case (.missing, _): result = .noLocal
        case (_, .missing): result = .noRemote
        case (.unstable, _), (_, .unstable): result = .unstable
        case let (.matched(l), .matched(r)):
            let offsets = zip(r, l).map { $0 - $1 }.sorted()
            result = offsets[2] - offsets[0] <= Int(rate * maximumSpread)
                ? .success(Double(offsets[1]) * 1000 / rate) : .unstable
        }
        return report(result, left, right)
    }

    private struct Peak {
        let position: Int
        let power: Float
    }

    private static func arrivals(_ audio: [Float], _ energy: [Double], _ rate: Double,
                                 _ spacing: Double, remote: Bool) -> (Train, [Hit]) {
        let s = sweep(remote: remote, rate: rate, phase: 0)
        let c = sweep(remote: remote, rate: rate, phase: .pi / 2)
        let count = audio.count - s.count + 1
        guard count > 0 else { return (.missing, []) }
        let refEnergy = Double(s.reduce(Float(0)) { $0 + $1 * $1 })
        var real = [Float](repeating: 0, count: count)
        var imag = real
        var incoherent = real
        var x = real
        var y = real
        // The full chirp gives the sharpest timing. Also accumulate power in
        // four independent 30 ms windows: webcam voice processing can change
        // gain and phase mid-chirp, cancelling an otherwise strong match.
        for k in 0..<4 {
            let start = s.count * k / 4
            let end = s.count * (k + 1) / 4
            audio.withUnsafeBufferPointer { buffer in
                let input = buffer.baseAddress!.advanced(by: start)
                vDSP_conv(input, 1, Array(s[start..<end]), 1, &x, 1, vDSP_Length(count), vDSP_Length(end - start))
                vDSP_conv(input, 1, Array(c[start..<end]), 1, &y, 1, vDSP_Length(count), vDSP_Length(end - start))
            }
            for i in real.indices {
                real[i] += x[i]
                imag[i] += y[i]
                incoherent[i] += x[i] * x[i] + y[i] * y[i]
            }
        }
        for i in real.indices {
            real[i] = real[i] * real[i] + imag[i] * imag[i]
        }
        let full = search(real, energy, refEnergy, s.count, rate, spacing, segmented: false)
        if case .unstable = full.0 { return full }
        let partial = search(incoherent, energy, refEnergy, s.count, rate, spacing, segmented: true)
        guard case let .matched(parts) = partial.0 else { return full }
        if case let .matched(whole) = full.0 {
            // A gated sweep can produce a false leading lobe 1–4 ms before
            // the main arrival. Keep the sharper timing when they agree, and
            // never substitute a later room reflection for the direct sound.
            let differences = zip(parts, whole).map { abs(Double($0 - $1)) / rate }.sorted()
            guard differences[1] > 0.00075, differences[2] <= 0.004 else { return full }
        }
        return partial
    }

    private static func search(_ power: [Float], _ energy: [Double], _ refEnergy: Double, _ length: Int,
                               _ rate: Double, _ spacing: Double, segmented: Bool) -> (Train, [Hit]) {
        let count = power.count
        let block = Int(rate * 0.005)
        let interval = Int((spacing * rate).rounded())
        let tolerance = Int(rate * maximumSpread)
        var integral = [Double](repeating: 0, count: count + 1)
        for i in power.indices { integral[i + 1] = integral[i] + Double(power[i]) }
        func hit(_ i: Int) -> Hit {
            let segment = energy[i + length] - energy[i]
            let p = Double(power[i])
            let correlation = segment > 0 ? sqrt(p / (segment * refEnergy)) : 0
            // Local noise in 5 ms blocks. Ignore the peak and nearby lobes.
            var background: [Double] = []
            for b in -9...8 where b != -1 && b != 0 {
                let start = i + b * block
                guard start >= 0 && start + block <= count else { continue }
                background.append((integral[start + block] - integral[start]) / Double(block))
            }
            background.sort()
            let floor = background[background.count / 2]
            let ratio = p > 0 ? min(1e6, p / max(floor, 1e-30)) : 1
            return Hit(timeMS: Double(i) * 1000 / rate, correlation: min(1, correlation),
                       prominenceDB: 10 * log10(max(1, ratio)))
        }

        // Search all relative start times. Only a diagnostic, so missing or
        // suppressed repeats are visible without relaxing acceptance gates.
        func strongestTriplet() -> [Hit] {
            guard count > 2 * interval else { return [] }
            var best: [Int] = []
            var score = 0.0
            for base in stride(from: 0, to: count - 2 * interval, by: block) {
                var positions: [Int] = []
                var total = 0.0
                for k in 0...2 {
                    let target = base + k * interval
                    let end = min(count, target + block + tolerance)
                    var peak = target
                    for i in max(0, target - tolerance)..<end where power[i] > power[peak] { peak = i }
                    positions.append(peak)
                    let segment = energy[peak + length] - energy[peak]
                    if segment > 0 { total += sqrt(Double(power[peak]) / (segment * refEnergy)) }
                }
                if total > score { score = total; best = positions }
            }
            return best.map(hit)
        }

        var candidates: [Peak] = []
        for i in power.indices {
            let p = power[i]
            guard p > 0, i == 0 || power[i - 1] < p,
                  i + 1 == count || power[i + 1] <= p else { continue }
            let segment = energy[i + length] - energy[i]
            let minimum = segmented ? 0.16 : 0.045
            guard segment > 0, Double(p) > minimum * minimum * segment * refEnergy else { continue }
            let h = hit(i)
            // Gate each pulse on its local background, not a fraction of the
            // loudest pulse in the recording. Auto-gain can differ by >25 dB.
            let threshold = segmented ? 9.0 : (h.correlation >= 0.16 ? 10.0 : 13.5)
            guard h.prominenceDB >= threshold else { continue }
            candidates.append(Peak(position: i, power: p))
        }

        // Anchor each event to its strongest peak, irrespective of where the
        // first minor lobe occurs. Isolated earlier lobes must not invalidate
        // three otherwise well-timed hits or move a single hit by 10–30 ms.
        let room = Int(rate * 0.030)
        var events: [Peak] = []
        for candidate in candidates.sorted(by: { $0.power > $1.power }) {
            if !events.contains(where: { abs($0.position - candidate.position) <= room }) {
                events.append(candidate)
            }
        }
        guard events.count >= 3 else { return (.missing, strongestTriplet()) }

        func consistent(_ positions: [Int]) -> Bool {
            let second = positions[1] - positions[0] - interval
            let third = positions[2] - positions[0] - 2 * interval
            return max(0, second, third) - min(0, second, third) <= tolerance
        }
        var assigned = Set<Int>()
        var best: [Peak]?
        var score: Float = 0
        var competitor: Float = 0
        for a in events {
            guard let b = events.first(where: { abs($0.position - a.position - interval) <= tolerance }),
                  let c = events.first(where: { abs($0.position - a.position - 2 * interval) <= tolerance }),
                  consistent([a.position, b.position, c.position])
            else { continue }
            // Two trains sharing an event mean an extra pulse or a gap.
            // AGC can make the fourth pulse much quieter but still valid.
            for peak in [a, b, c] where !assigned.insert(peak.position).inserted {
                return (.unstable, strongestTriplet())
            }
            let rank = min(a.power, b.power, c.power)
            if rank > score {
                competitor = score
                score = rank
                best = [a, b, c]
            } else {
                competitor = max(competitor, rank)
            }
        }
        // A second plausible train may be a long echo or a fourth pulse.
        // Guessing here can create an entire interval of false compensation.
        guard let best, score > 0, competitor < score * 0.20 else { return (.unstable, strongestTriplet()) }
        var positions = best.map(\.position)
        if !segmented {
            // A direct path can be quieter than a wall reflection. Prefer
            // it only when all three sweeps show the same earlier path.
            let direct = best.compactMap { anchor in
                candidates.first {
                    let lead = anchor.position - $0.position
                    return lead >= Int(rate * 0.004) && lead <= room && $0.power >= 0.09 * anchor.power
                }?.position
            }
            if direct.count == 3, consistent(direct) {
                let leads = zip(positions, direct).map { $0 - $1 }.sorted()
                if leads[2] - leads[0] <= Int(rate * 0.002) { positions = direct }
            }
        }
        return (.matched(positions), positions.map(hit))
    }
}
