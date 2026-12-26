import Foundation

/// Supplies both calibration signals on one timeline, using the same output
/// paths as Music without opening a process tap.
final class CalibrationPlayer {
    private static let rate = 48_000

    private let ring = DelayRingBuffer(capacityFrames: 4 * rate)
    private let tones = LiveTones(sampleRate: Double(rate))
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
    var tonesSent: Bool { tones.tonesSent }

    private static func bounded(_ delayMs: Double) -> Double {
        delayMs.isFinite ? min(3_500, max(300, delayMs)) : 300
    }

    func start(deviceID: UInt32, gain: Double, delayMs: Double, louder: Bool = false) throws {
        try lifecycle.withLock {
            guard cancellation == nil else { return }
            let cancel = DispatchSemaphore(value: 0)

            ring.resetSession()
            renderer.setGain(gain.isFinite ? min(1, max(0, gain)) : 0)
            try renderer.start(deviceID: deviceID, inputSampleRate: Double(Self.rate),
                               delayMs: Self.bounded(delayMs))
            do {
                try fifo.start(inputSampleRate: Double(Self.rate))
            } catch {
                renderer.stop()
                throw error
            }

            guard tones.begin(louder: louder) else {
                renderer.stop()
                fifo.stop()
                throw CocoaError(.userCancelled)
            }
            cancellation = cancel
            // One clock, renderer and FIFO writer for the entire measurement.
            // Never retain the player here: stop() joins this queue.
            writer.async { [ring, fifo, tones] in
                let origin = DispatchTime.now()
                let count = PipeConverter.frames
                let local = UnsafeMutablePointer<Float>.allocate(capacity: 2 * count)
                let remote = UnsafeMutablePointer<Float>.allocate(capacity: 2 * count)
                defer { local.deallocate(); remote.deallocate() }
                var frame = 0
                while true {
                    let deadline = origin + .nanoseconds(frame * 1_000_000_000 / Self.rate)
                    if cancel.wait(timeout: deadline) == .success { return }
                    local.update(repeating: 0, count: 2 * count)
                    guard tones.render(local: local, remote: remote, frames: count) else { return }
                    ring.write(interleaved: local, frames: count)
                    fifo.feed(interleaved: remote, frames: count)
                    tones.didSubmit()
                    frame += count
                }
            }
        }
    }

    func nextRound(delayMs: Double, louder: Bool) -> Bool {
        lifecycle.withLock {
            guard cancellation != nil, connected, tones.next(louder: louder) else { return false }
            ring.discardHistory()
            renderer.setDelayMs(Self.bounded(delayMs))
            return true
        }
    }

    func stop() {
        lifecycle.withLock {
            guard let cancellation else { return }
            tones.end()
            cancellation.signal()
            writer.sync {} // No more writes can race with shutdown or a new session.
            renderer.stop()
            fifo.stop()
            self.cancellation = nil
        }
    }

}
