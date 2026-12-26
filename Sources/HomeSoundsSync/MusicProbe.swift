import Foundation
import Synchronization

/// The tap owns the source timeline. Window both outputs *before* delay and
/// resampling. Volume preferences and the AirPlay connection stay untouched.
final class MusicProbe {
    private let enabled = Atomic<Bool>(false)
    private let lock = NSLock()
    private var reference: UnsafeMutablePointer<Float>?
    private var position = 0
    private var section = 0
    private var ramp = 0
    private var deadline: UInt64 = 0

    func begin(rate: Double) -> Bool {
        guard (8_000...192_000).contains(rate) else { return false }
        return lock.withLock {
            guard reference == nil else { return false }
            section = Int((rate * 5).rounded())
            ramp = Int(rate * 0.02)
            position = 0
            reference = .allocate(capacity: 3 * section)
            reference?.initialize(repeating: 0, count: 3 * section)
            deadline = DispatchTime.now().uptimeNanoseconds + 16_000_000_000
            enabled.store(true, ordering: .releasing)
            return true
        }
    }

    // Only the audio callback uses try(). Never wait for the UI, allocate,
    // or perform file or network I/O in this path.
    func render(local: UnsafeMutablePointer<Float>, remote: UnsafeMutablePointer<Float>, frames: Int) -> Bool {
        guard enabled.load(ordering: .acquiring), lock.try() else { return false }
        defer { lock.unlock() }
        guard let reference, position < 3 * section, DispatchTime.now().uptimeNanoseconds < deadline else {
            enabled.store(false, ordering: .releasing)
            return false
        }
        for f in 0..<frames {
            let i = f * 2
            let left = local[i], right = local[i + 1]
            let p = position + f
            if p < 3 * section { reference[p] = (left + right) * 0.5 }
            // Fade between Mac only, AirPlay only, then both.
            let a = min(1, max(0, Float(p - section + ramp) / Float(ramp)))
            let b = min(1, max(0, Float(p - 2 * section + ramp) / Float(ramp)))
            let mac = 1 - a + b
            let air = max(a, 1 - Float(p) / Float(ramp))
            local[i] = left * mac
            local[i + 1] = right * mac
            remote[i] = left * air
            remote[i + 1] = right * air
        }
        position += frames
        return true
    }

    func finish() -> [Float] {
        enabled.store(false, ordering: .releasing)
        return lock.withLock {
            guard let reference else { return [] }
            defer { clear() }
            guard position >= section * 3 - section / 10 else { return [] }
            return Array(UnsafeBufferPointer(start: reference, count: min(position, section * 3)))
        }
    }

    private func clear() {
        reference?.deallocate()
        reference = nil
    }

    func cancel() {
        enabled.store(false, ordering: .releasing)
        lock.withLock { clear() }
    }
    deinit { clear() }
}
