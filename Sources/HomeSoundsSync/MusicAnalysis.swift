import Accelerate
import Foundation

/// Offline, mono signal comparison. Gates are applied in source time before
/// either path's delay: Mac 0–5 s, AirPlay 5–10 s, both 10–15 s. The combined
/// interval cannot identify two nearly coincident speakers; it provides time
/// for the last isolated sound to arrive, even at a long trial delay.
enum MusicAnalysis {
    private static let duration = 15.0

    /// Positive means AirPlay arrived later. The microphone's common latency
    /// cancels in the difference. An unverified path never implies a zero lag.
    static func compare(reference: [Float], mic: [Float], referenceRate: Double,
                        micRate: Double, trial: Double) -> Double? {
        guard (300...3500).contains(trial),
              valid(reference, referenceRate), valid(mic, micRate) else { return nil }

        let fs = min(12_000, referenceRate, micRate)
        let ref = convert(reference, rate: referenceRate, to: fs)
        let recorded = convert(mic, rate: micRate, to: fs)
        let length = Int((0.84 * fs).rounded())
        let maximumSpan = Int((1.1 * fs).rounded())
        let logN = vDSP_Length(ceil(log2(Double(length + maximumSpan))))
        let n = 1 << logN
        guard let setup = vDSP_create_fftsetup(logN, FFTRadix(kFFTRadix2)) else { return nil }
        defer { vDSP_destroy_fftsetup(setup) }

        func fft(_ re: inout [Float], _ im: inout [Float], _ direction: FFTDirection) {
            re.withUnsafeMutableBufferPointer { r in
                im.withUnsafeMutableBufferPointer { i in
                    var z = DSPSplitComplex(realp: r.baseAddress!, imagp: i.baseAddress!)
                    vDSP_fft_zip(setup, &z, 1, logN, direction)
                }
            }
        }

        func spectrum(_ samples: [Float], _ start: Int, _ count: Int) -> ([Float], [Float]) {
            var real = [Float](repeating: 0, count: n)
            var imag = real
            for i in 0..<count {
                let edge = min(i, count - 1 - i)
                let window = 0.5 - 0.5 * cos(.pi * min(1, Double(edge) / (0.04 * fs)))
                real[i] = samples[start + i] * Float(window)
            }
            fft(&real, &imag, FFTDirection(FFT_FORWARD))
            return (real, imag)
        }

        // A regularized GCC-PHAT. Keep positive frequencies only, so the
        // envelope tolerates polarity inversions and acoustic phase shifts.
        func correlation(_ start: Int, _ delay: Int, _ span: Int) -> [Double]? {
            let (a, b) = spectrum(ref, start, length)
            let (c, d) = spectrum(recorded, start + delay, length + span)
            var re = [Float](repeating: 0, count: n)
            var im = re
            let low = Int(230 * Double(n) / fs)
            let high = Int(min(3500, fs * 0.42) * Double(n) / fs)
            var amplitudes: [Double] = []
            var strongestBin: Float = 0
            for k in low...high {
                strongestBin = max(strongestBin, a[k] * a[k] + b[k] * b[k])
                re[k] = a[k] * c[k] + b[k] * d[k]
                im[k] = a[k] * d[k] - b[k] * c[k]
                amplitudes.append(hypot(Double(re[k]), Double(im[k])))
            }
            // A single sustained note has many plausible alignments.
            let occupied = (low...high).filter { a[$0] * a[$0] + b[$0] * b[$0] > strongestBin * 0.0001 }
            guard occupied.count >= 100 else { return nil }
            let floor = max(1e-12, amplitudes.sorted()[amplitudes.count / 2] * 0.6)
            for k in low...high {
                let scale = Float(1 / (amplitudes[k - low] + floor))
                re[k] *= scale
                im[k] *= scale
            }
            fft(&re, &im, FFTDirection(FFT_INVERSE))
            let values = (0...span).map { hypot(Double(re[$0]), Double(im[$0])) }
            let rms = sqrt(values.reduce(0.0) { $0 + $1 * $1 } / Double(values.count))
            guard rms.isFinite && rms > 1e-8 else { return nil }
            return values.map { $0 / rms }
        }

        let starts = (0..<6).map { Int(((0.63 + 0.58 * Double($0)) * fs).rounded()) }
        let interval = Int((5 * fs).rounded())
        // An almost identical loop in the two isolated intervals makes a
        // repeated passage indistinguishable from leakage across a switch.
        var repeated = 0
        for start in starts {
            var xx = 0.0, yy = 0.0, xy = 0.0
            for i in start..<(start + length) {
                let x = Double(ref[i]), y = Double(ref[i + interval])
                xx += x * x
                yy += y * y
                xy += x * y
            }
            if abs(xy) > 0.95 * sqrt(xx * yy) { repeated += 1 }
        }
        guard repeated < 4 else { return nil }

        func segment(base: Int, from: Double, to: Double) -> Double? {
            let delay = Int((from * fs / 1000).rounded())
            let span = Int(((to - from) * fs / 1000).rounded())
            guard span > 0, span <= maximumSpan else { return nil }
            var peaks: [Int] = []
            var sum = [Double](repeating: 0, count: span + 1)
            var eligible = 0
            // Keep >600 ms of guard at each source switch. Missing tail
            // windows at longer delays are skipped, never padded with silence.
            for offset in starts {
                let start = base + offset
                guard start + delay >= 0, start + length <= ref.count,
                      start + delay + length + span <= recorded.count else { continue }
                eligible += 1
                guard let scores = correlation(start, delay, span),
                      let best = scores.indices.max(by: { scores[$0] < scores[$1] }),
                      scores[best] >= 5 else { continue }
                peaks.append(best)
                for i in scores.indices { sum[i] += scores[i] }
            }
            guard eligible >= 4, peaks.count >= 4,
                  let best = sum.indices.max(by: { sum[$0] < sum[$1] }),
                  best > 0, best < span else { return nil }
            let tolerance = Int((0.003 * fs).rounded())
            let support = peaks.filter { abs($0 - best) <= tolerance }.count
            let rival = sum.indices.lazy.filter { abs($0 - best) > 2 * tolerance }.map { sum[$0] }.max() ?? 0
            guard support >= 4, support * 2 > eligible,
                  sum[best] >= 5 * Double(peaks.count), sum[best] > 1.25 * rival else { return nil }
            let l = sum[best - 1], r = sum[best + 1]
            let curvature = 2 * sum[best] - l - r
            let fraction = curvature > 0 ? max(-0.5, min(0.5, (r - l) / (2 * curvature))) : 0
            return (Double(delay + best) + fraction) * 1000 / fs
        }

        // The two captures can start in different I/O blocks. Use the local
        // peak as the reference for the second search, not wall-clock time.
        guard let local = segment(base: 0, from: trial - 350, to: trial + 650),
              let remote = segment(base: interval, from: local - 510, to: local + 510),
              abs(remote - local) <= 500 else { return nil }
        return remote - local
    }

    private static func valid(_ samples: [Float], _ rate: Double) -> Bool {
        (8_000...192_000).contains(rate) &&
            (duration - 0.5...duration + 1).contains(Double(samples.count) / rate) &&
            samples.allSatisfy { $0.isFinite && abs($0) < 128 }
    }

    /// Apply a low-pass filter before decimation. Align the center of the FIR
    /// kernel to source time so 44.1 and 48 kHz inputs share one clock origin.
    private static func convert(_ samples: [Float], rate: Double, to fs: Double) -> [Float] {
        let factor = max(1, Int(rate / fs))
        let half = 8 * factor
        let fc = min(3900, fs * 0.42) / rate
        let h = (-half...half).map { i -> Float in
            let p = Double.pi * Double(i)
            let sinc = i == 0 ? 2 * fc : sin(2 * fc * p) / p
            return Float(sinc * (0.5 + 0.5 * cos(p / Double(half))))
        }
        var output = [Float](repeating: 0, count: (samples.count - h.count) / factor + 1)
        vDSP_desamp(samples, vDSP_Stride(factor), h, &output, vDSP_Length(output.count), vDSP_Length(h.count))
        let ratio = rate / (fs * Double(factor))
        let count = Int(Double(output.count - 1) / ratio)
        var aligned = [Float](repeating: 0, count: count)
        for i in aligned.indices {
            let pos = Double(i) * ratio - 8
            if pos < 0 { continue }
            let j = Int(pos)
            aligned[i] = output[j] + (output[j + 1] - output[j]) * Float(pos - Double(j))
        }
        return aligned
    }
}
