import Foundation
import Synchronization

/// Shared by the live tap and standalone writer. The main thread publishes
/// commands. Only the current audio producer moves the cursor.
final class LiveTones {
    static let maxRounds = 4
    private let localPulse: [Float]
    private let remotePulse: [Float]
    private let first: Int
    private let spacing: Int
    private let separation: Int
    private let limit: Int

    // Zero means Music. Publish the unique deadline and mode bits together so
    // an expiring callback cannot take a new round's deadline or cancel it.
    private var lastDeadline: UInt64 = 0
    private var rounds = 0
    private let command = Atomic<UInt64>(0)
    private let sent = Atomic<UInt64>(0)

    private var rendering: UInt64 = 0
    private var cursor = 0

    init(sampleRate: Double) {
        localPulse = CalibrationDSP.pulse(remote: false, sampleRate: sampleRate)
        remotePulse = CalibrationDSP.pulse(remote: true, sampleRate: sampleRate)
        first = Int((2 * sampleRate).rounded())
        spacing = Int((1.2 * sampleRate).rounded())
        separation = Int((0.25 * sampleRate).rounded())
        limit = Int((10 * sampleRate).rounded())
    }

    func begin(louder: Bool) -> Bool {
        guard command.load(ordering: .acquiring) == 0 else { return false }
        rounds = 1
        command.store(newCommand(louder: louder, repeatRound: false), ordering: .releasing)
        return true
    }

    func next(louder: Bool) -> Bool {
        let current = command.load(ordering: .acquiring)
        guard rounds < Self.maxRounds, current != 0, sent.load(ordering: .acquiring) == current,
              DispatchTime.now().uptimeNanoseconds < current,
              command.compareExchange(expected: current, desired: newCommand(louder: louder, repeatRound: true),
                                      ordering: .acquiringAndReleasing).exchanged else { return false }
        rounds += 1
        return true
    }

    private func newCommand(louder: Bool, repeatRound: Bool) -> UInt64 {
        let deadline = DispatchTime.now().uptimeNanoseconds + 10_000_000_000
        lastDeadline = max(lastDeadline + 4, deadline & ~3)
        return lastDeadline | (louder ? 1 : 0) | (repeatRound ? 2 : 0)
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
        let amount = DispatchTime.now().uptimeNanoseconds < request ? min(frames, limit - cursor) : 0
        // Commit the cutoff before passing through any Music. If a newer
        // request won the race, keep this block silent between the rounds.
        if amount < frames {
            if !expire() {
                local.update(repeating: 0, count: frames * 2)
                remote.update(repeating: 0, count: frames * 2)
                return true
            }
            if amount == 0 { return false }
        }
        fill(local, pulse: localPulse, frames: amount, offset: 0)
        fill(remote, pulse: remotePulse, frames: amount, offset: remoteOffset)
        // If the cutoff falls mid-buffer, pass Music through for the tail.
        if amount < frames {
            (remote + amount * 2).update(from: local + amount * 2, count: (frames - amount) * 2)
        }
        cursor += amount
        return true
    }

    // On verification rounds the two routes may already align. Stagger the
    // remote signal by 250 ms so each chirp is still separately measurable.
    private var remoteOffset: Int { rendering & 2 == 0 ? 0 : separation }

    private func fill(_ dst: UnsafeMutablePointer<Float>, pulse: [Float], frames: Int, offset: Int) {
        let scale: Float = rendering & 1 == 0 ? 1 : 2
        dst.update(repeating: 0, count: frames * 2)
        for i in 0..<3 {
            let start = first + i * spacing + offset
            let from = max(start, cursor)
            let to = min(start + pulse.count, cursor + frames)
            guard from < to else { continue }
            for frame in from..<to {
                let j = 2 * (frame - cursor)
                let value = pulse[frame - start] * scale
                dst[j] = value
                dst[j + 1] = value
            }
        }
    }

    /// Called immediately after submitting the same block to both sinks.
    func didSubmit() {
        if cursor >= first + 2 * spacing + remoteOffset + remotePulse.count {
            sent.store(rendering, ordering: .releasing)
        }
        if cursor == limit { _ = expire() }
    }

    private func expire() -> Bool {
        command.compareExchange(expected: rendering, desired: 0, ordering: .acquiringAndReleasing).exchanged
    }
}
