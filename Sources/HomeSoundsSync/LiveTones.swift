import Foundation
import Synchronization

/// Replaces Music on both routes without interrupting the tap or the AirPlay
/// session. The main thread publishes commands. Only the IOProc moves the cursor.
final class LiveTones {
    private let localPulse: [Float]
    private let remotePulse: [Float]
    private let first: Int
    private let spacing: Int
    private let limit: Int

    // Zero means Music. A fresh generation distinguishes a rapid cancel/retry
    // even if the IOProc never saw the intervening stop. Bit zero selects gain.
    private var generation: UInt64 = 0
    private let command = Atomic<UInt64>(0)
    private let deadline = Atomic<UInt64>(0)
    private let sent = Atomic<UInt64>(0)

    private var rendering: UInt64 = 0
    private var cursor = 0

    init(sampleRate: Double) {
        localPulse = CalibrationDSP.pulse(remote: false, sampleRate: sampleRate)
        remotePulse = CalibrationDSP.pulse(remote: true, sampleRate: sampleRate)
        first = Int((2 * sampleRate).rounded())
        spacing = Int((1.2 * sampleRate).rounded())
        limit = Int((10 * sampleRate).rounded())
    }

    func begin(louder: Bool) -> Bool {
        guard command.load(ordering: .acquiring) == 0 else { return false }
        generation &+= 2
        deadline.store(DispatchTime.now().uptimeNanoseconds + 10_000_000_000, ordering: .relaxed)
        command.store(generation | (louder ? 1 : 0), ordering: .releasing)
        return true
    }

    func end() { command.store(0, ordering: .releasing) }

    var tonesSent: Bool {
        let request = command.load(ordering: .acquiring)
        return request != 0 && sent.load(ordering: .acquiring) == request
    }

    /// IOProc only. Returns false for untouched Music. Both buffers are
    /// preallocated stereo scratch, with the input initially in local.
    func render(local: UnsafeMutablePointer<Float>, remote: UnsafeMutablePointer<Float>, frames: Int) -> Bool {
        let request = command.load(ordering: .acquiring)
        guard request != 0 else { return false }
        if rendering != request {
            rendering = request
            cursor = 0
        }
        // Also bound elapsed time if Core Audio stopped delivering frames.
        guard DispatchTime.now().uptimeNanoseconds < deadline.load(ordering: .relaxed) else {
            expire()
            return false
        }
        let amount = min(frames, limit - cursor)
        let scale: Float = request & 1 == 0 ? 1 : 2
        local.update(repeating: 0, count: amount * 2)
        remote.update(repeating: 0, count: amount * 2)
        for i in 0..<3 {
            let start = first + i * spacing
            let from = max(start, cursor)
            let to = min(start + localPulse.count, cursor + amount)
            guard from < to else { continue }
            for frame in from..<to {
                let offset = 2 * (frame - cursor)
                let a = localPulse[frame - start] * scale
                let b = remotePulse[frame - start] * scale
                local[offset] = a
                local[offset + 1] = a
                remote[offset] = b
                remote[offset + 1] = b
            }
        }
        // If the cutoff falls mid-buffer, pass Music through for the tail.
        if amount < frames {
            (remote + amount * 2).update(from: local + amount * 2, count: (frames - amount) * 2)
        }
        cursor += amount
        return true
    }

    /// Called immediately after submitting the same block to both sinks.
    func didSubmit() {
        if cursor >= first + 2 * spacing + localPulse.count {
            sent.store(rendering, ordering: .releasing)
        }
        if cursor == limit { expire() }
    }

    private func expire() {
        // A late callback must never cancel a newer request.
        _ = command.compareExchange(expected: rendering, desired: 0, ordering: .acquiringAndReleasing)
    }
}
