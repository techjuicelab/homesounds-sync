import Foundation

/// Supplies both calibration signals on one timeline, using the same output
/// paths as Music without opening a process tap.
final class CalibrationPlayer {
    private static let rate = 48_000
    private static let frames = 10 * rate

    private let ring = DelayRingBuffer(capacityFrames: 4 * rate)
    private let renderer: OutputRenderer
    private let fifo = FifoFeed(path: SyncEngine.fifoPath)
    private let writer = DispatchQueue(label: "com.techjuice.homesoundssync.calibration",
                                       qos: .userInteractive)
    private let lifecycle = NSLock()
    private var cancellation: DispatchSemaphore?

    init() {
        renderer = OutputRenderer(ring: ring)
    }

    deinit { stop() }

    var connected: Bool { fifo.connected }

    func start(deviceID: UInt32, gain: Double, delayMs: Double, louder: Bool = false) throws {
        try lifecycle.withLock {
            guard cancellation == nil else { return }
            let local = Self.signal(remote: false, louder: louder)
            let remote = Self.signal(remote: true, louder: louder)
            let cancel = DispatchSemaphore(value: 0)

            ring.resetSession()
            renderer.setGain(gain.isFinite ? min(1, max(0, gain)) : 0)
            try renderer.start(deviceID: deviceID, inputSampleRate: Double(Self.rate),
                               delayMs: delayMs.isFinite ? min(3_500, max(300, delayMs)) : 300)
            do {
                try fifo.start(inputSampleRate: Double(Self.rate))
            } catch {
                renderer.stop()
                throw error
            }

            cancellation = cancel
            // Capture only the two sinks. Releasing the player can then cancel
            // and join this work without ever running its deinit on the writer.
            writer.async { [ring, fifo] in
                let origin = DispatchTime.now()
                local.withUnsafeBufferPointer { localPCM in
                    remote.withUnsafeBufferPointer { remotePCM in
                        for frame in stride(from: 0, to: Self.frames, by: PipeConverter.frames) {
                            let deadline = origin + .nanoseconds(frame * 1_000_000_000 / Self.rate)
                            if cancel.wait(timeout: deadline) == .success { return }
                            let count = min(PipeConverter.frames, Self.frames - frame)
                            ring.write(interleaved: localPCM.baseAddress! + frame * 2, frames: count)
                            fifo.feed(interleaved: remotePCM.baseAddress! + frame * 2, frames: count)
                        }
                    }
                }
            }
        }
    }

    func stop() {
        lifecycle.withLock {
            guard let cancellation else { return }
            cancellation.signal()
            writer.sync {} // No more writes can race with shutdown or a new session.
            renderer.stop()
            fifo.stop()
            self.cancellation = nil
        }
    }

    /// The leading zeros wake OwnTone. Keep sending silence between pulses
    /// and through the listening window so neither output runs dry.
    private static func signal(remote: Bool, louder: Bool) -> [Float] {
        var stereo = [Float](repeating: 0, count: frames * 2)
        let pulse = CalibrationDSP.pulse(remote: remote, sampleRate: Double(rate)).map { $0 * (louder ? 2 : 1) }
        let spacing = rate * 12 / 10
        for index in 0..<3 {
            let start = 2 * rate + index * spacing
            for i in pulse.indices {
                let offset = 2 * (start + i)
                stereo[offset] = pulse[i]
                stereo[offset + 1] = pulse[i]
            }
        }
        return stereo
    }
}
