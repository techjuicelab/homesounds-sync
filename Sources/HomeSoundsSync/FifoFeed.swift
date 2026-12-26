import AVFAudio
import Foundation
import Synchronization

/// OwnTone's PCM pipe has no format negotiation. Keep one converter per stream
/// to preserve fractional phase, including across 44.1 kHz callback boundaries.
final class PipeConverter {
    static let frames = 512
    private let converter: AVAudioConverter
    private let input: AVAudioPCMBuffer
    private let output: AVAudioPCMBuffer

    enum ConversionError: Error { case unsupportedFormat, conversionFailed }

    init(sampleRate: Double) throws {
        guard (8_000...192_000).contains(sampleRate),
              let source = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate,
                                         channels: 2, interleaved: true),
              let target = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 48_000,
                                         channels: 2, interleaved: true),
              let converter = AVAudioConverter(from: source, to: target),
              let input = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: AVAudioFrameCount(Self.frames)),
              let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: AVAudioFrameCount(
                  ceil(Double(Self.frames) * target.sampleRate / sampleRate) + 256
              )) else { throw ConversionError.unsupportedFormat }

        self.converter = converter
        self.input = input
        self.output = output
        if sampleRate != target.sampleRate {
            converter.primeMethod = .none
        }
    }

    func reset() { converter.reset() }

    /// The returned buffer is reused on the next call. Only the worker accesses it.
    func convert(_ samples: UnsafePointer<Float>) throws -> UnsafeRawBufferPointer {
        input.frameLength = AVAudioFrameCount(Self.frames)
        input.floatChannelData![0].update(from: samples, count: Self.frames * 2)
        output.frameLength = 0
        var sent = false
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { [input] _, state in
            if sent {
                state.pointee = .noDataNow
                return nil
            }
            sent = true
            state.pointee = .haveData
            return input
        }
        guard status != .error, sent else { throw ConversionError.conversionFailed }
        return UnsafeRawBufferPointer(start: output.int16ChannelData![0],
                                      count: Int(output.frameLength) * 2 * MemoryLayout<Int16>.size)
    }
}

/// Single capture producer, single FIFO consumer. The audio callback only
/// copies floats. Resampling, waiting and all IO happen on a dedicated thread.
final class FifoFeed {
    private let path: String
    private let capacity = 192_000 // stereo frames, at least 1 s at any supported rate
    private let storage: UnsafeMutablePointer<Float>
    private let writeFrame = Atomic<Int64>(0)
    private let readFrame = Atomic<Int64>(0)

    private let running = Atomic<Bool>(false)
    private let finished = DispatchGroup()
    private let lastWrite = Atomic<UInt64>(0)

    init(path: String) {
        self.path = path
        storage = .allocate(capacity: capacity * 2)
        storage.initialize(repeating: 0, count: capacity * 2)
    }

    deinit { storage.deallocate() }

    var enabled: Bool { running.load(ordering: .acquiring) }

    var connected: Bool {
        let last = lastWrite.load(ordering: .relaxed)
        return enabled && last > 0 && DispatchTime.now().uptimeNanoseconds - last < 1_000_000_000
    }

    func feed(interleaved src: UnsafePointer<Float>, frames: Int) {
        guard enabled, frames > 0, frames <= capacity else { return }
        let w = writeFrame.load(ordering: .relaxed)
        // Never overwrite samples the worker might be reading, even if the
        // worker is suspended for longer than the entire queue.
        guard w - readFrame.load(ordering: .acquiring) <= Int64(capacity - frames) else { return }
        let start = Int(w % Int64(capacity))
        let first = min(capacity - start, frames)
        storage.advanced(by: start * 2).update(from: src, count: first * 2)
        if first < frames {
            storage.update(from: src + first * 2, count: (frames - first) * 2)
        }
        writeFrame.store(w + Int64(frames), ordering: .releasing)
    }

    /// Start/stop are serialized by the main thread. stop joins the previous
    /// worker before the flag can be reused. No FIFO operation blocks.
    func start(inputSampleRate: Double) throws {
        guard !enabled else { return }
        let converter = try PipeConverter(sampleRate: inputSampleRate)
        readFrame.store(writeFrame.load(ordering: .acquiring), ordering: .releasing)
        finished.enter()
        running.store(true, ordering: .releasing)
        let worker = Thread { [self] in
            defer { finished.leave() }
            writerLoop(converter: converter, maxBacklog: Int64(inputSampleRate / 4))
        }
        worker.name = "com.techjuice.homesoundssync.fifo"
        worker.start()
    }

    func stop() {
        running.store(false, ordering: .releasing)
        finished.wait()
        lastWrite.store(0, ordering: .relaxed)
    }

    private func openPipe() -> Int32 {
        let fd = open(path, O_WRONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW)
        guard fd >= 0 else { return -1 }
        var info = stat()
        // Suppress SIGPIPE only on this descriptor. A disconnected reader
        // must return EPIPE without terminating the app.
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFIFO,
              fcntl(fd, F_SETNOSIGPIPE, 1) == 0 else {
            close(fd)
            return -1
        }
        return fd
    }

    private func writerLoop(converter: PipeConverter, maxBacklog: Int64) {
        let frames = PipeConverter.frames
        let chunk = UnsafeMutablePointer<Float>.allocate(capacity: frames * 2)
        var fd: Int32 = -1
        defer {
            if fd >= 0 { close(fd) }
            chunk.deallocate()
        }

        while enabled {
            if fd < 0 {
                fd = openPipe()
                if fd < 0 {
                    readFrame.store(writeFrame.load(ordering: .acquiring), ordering: .releasing)
                    for _ in 0..<20 where enabled { usleep(5_000) }
                    continue
                }
            }

            let w = writeFrame.load(ordering: .acquiring)
            var r = readFrame.load(ordering: .relaxed)
            if w - r > maxBacklog {
                r = w - maxBacklog
                converter.reset()
            }
            guard w - r >= Int64(frames) else {
                usleep(2_000)
                continue
            }
            let start = Int(r % Int64(capacity))
            let first = min(capacity - start, frames)
            chunk.update(from: storage + start * 2, count: first * 2)
            if first < frames {
                (chunk + first * 2).update(from: storage, count: (frames - first) * 2)
            }
            readFrame.store(r + Int64(frames), ordering: .releasing)

            let success = autoreleasepool {
                guard let bytes = try? converter.convert(chunk) else { return false }
                return writeAll(fd, bytes)
            }
            if !success {
                lastWrite.store(0, ordering: .relaxed)
                close(fd)
                fd = -1
                converter.reset()
            }
        }
    }

    private func writeAll(_ fd: Int32, _ bytes: UnsafeRawBufferPointer) -> Bool {
        guard let base = bytes.baseAddress, !bytes.isEmpty else { return true }
        var offset = 0
        while offset < bytes.count && enabled {
            let size = write(fd, base + offset, bytes.count - offset)
            if size > 0 {
                offset += size
            } else if size < 0 && errno == EAGAIN {
                usleep(2_000)
            } else if size == 0 || errno != EINTR {
                return false
            }
        }
        guard offset == bytes.count else { return false }
        lastWrite.store(DispatchTime.now().uptimeNanoseconds, ordering: .relaxed)
        return true
    }
}
