import Foundation

func check(_ message: String, _ condition: Bool) {
    if !condition { print("FAIL: \(message)"); exit(1) }
    print("PASS: \(message)")
}

func eventually(_ condition: () -> Bool) -> Bool {
    for _ in 0..<200 {
        if condition() { return true }
        usleep(5_000)
    }
    return false
}

let meter = CaptureMeter()
meter.observe(0.25)
meter.observe(0.5)
meter.observe(.nan)
meter.observe(.infinity)
check("finite peak held until read", meter.takePeak() == 0.5 && meter.takePeak() == 0)
meter.observe(2)
check("peak meter clamped at 1", meter.takePeak() == 1)

// Drive the IOProc's substitution logic from memory. Deliberately straddle
// pulse edges and the ten-second timeout with non-aligned callback lengths.
func checkLiveTones(rate: Int, louder: Bool) {
    let tones = LiveTones(sampleRate: Double(rate))
    let a = CalibrationDSP.pulse(remote: false, sampleRate: Double(rate))
    let b = CalibrationDSP.pulse(remote: true, sampleRate: Double(rate))
    let scale: Float = louder ? 2 : 1
    let music: Float = 0.425
    let block = 997
    var local = [Float](repeating: music, count: block * 2)
    var remote = local
    let starts = [rate * 2, rate * 32 / 10, rate * 44 / 10]
    let sentAt = starts[2] + a.count
    let cutoff = 10 * rate
    check("idle passes Music through", !tones.render(local: &local, remote: &remote, frames: block)
          && local.allSatisfy { $0 == music })
    check("one active tone request", tones.begin(louder: louder) && !tones.begin(louder: !louder))
    var pos = 0
    while pos < cutoff {
        let count = pos < sentAt - 1 ? min(block, sentAt - 1 - pos) : block
        local.withUnsafeMutableBufferPointer { $0.update(repeating: music) }
        guard tones.render(local: &local, remote: &remote, frames: count) else {
            fatalError("unexpected early timeout")
        }
        // A buffer reaching past the deadline has already returned Music in
        // its tail and must no longer admit another round.
        guard tones.tonesSent == (pos >= sentAt && pos + count <= cutoff) else {
            fatalError("incorrect submission status")
        }
        for i in 0..<count {
            let frame = i + pos
            var expectedA: Float = frame < cutoff ? 0 : music
            var expectedB = expectedA
            for start in starts where frame >= start && frame < start + a.count {
                expectedA = a[frame - start] * scale
                expectedB = b[frame - start] * scale
            }
            let j = 2 * i
            guard local[j] == expectedA, local[j+1] == expectedA,
                  remote[j] == expectedB, remote[j+1] == expectedB else {
                fatalError("incorrect stereo signal at frame \(frame)")
            }
        }
        pos += count
        tones.didSubmit()
    }
    check("\(rate) Hz, ×\(scale) stereo trains, exact timing and automatic Music return",
          !tones.render(local: &local, remote: &remote, frames: block) && !tones.tonesSent)
    check("can start again after timeout", tones.begin(louder: false))
    tones.end()
    tones.end()
    local.withUnsafeMutableBufferPointer { $0.update(repeating: music) }
    check("cancel restores Music", !tones.render(local: &local, remote: &remote, frames: block)
          && local.allSatisfy { $0 == music })
}

checkLiveTones(rate: 44_100, louder: false)
checkLiveTones(rate: 48_000, louder: true)
checkLiveTones(rate: 192_000, louder: false)

// Cancel and restart before the IOProc publishes its previous completion.
let retry = LiveTones(sampleRate: 8_000)
var local = [Float](repeating: 0, count: 2 * 80_000)
var remote = local
check("first request reaches its last buffer", retry.begin(louder: false)
      && retry.render(local: &local, remote: &remote, frames: 80_000))
retry.end()
check("immediate retry", retry.begin(louder: false))
retry.didSubmit()
check("old completion cannot mark or cancel retry", !retry.tonesSent
      && retry.render(local: &local, remote: &remote, frames: 16_000))
retry.didSubmit()
check("retry starts with two seconds of silence", !retry.tonesSent && local.prefix(32_000).allSatisfy { $0 == 0 })
retry.end()

// Both standalone and live calibration use the same sequencer. Simulate four
// nine-second measurements with one uninterrupted stream of 512-frame blocks.
func checkRounds() {
    let rate = 48_000
    let size = PipeConverter.frames
    let tones = LiveTones(sampleRate: Double(rate))
    let a = CalibrationDSP.pulse(remote: false, sampleRate: Double(rate))
    let b = CalibrationDSP.pulse(remote: true, sampleRate: Double(rate))
    var local = [Float](repeating: 0, count: size * 2)
    var remote = local
    for round in 0..<4 {
        let louder = round % 2 != 0
        let scale: Float = louder ? 2 : 1
        let extra = round == 0 ? 0 : rate / 4
        let last = rate * 44 / 10 + extra + b.count
        let ready = round == 0 ? tones.begin(louder: louder) : tones.next(louder: louder)
        check("round \(round + 1) starts fresh", ready && !tones.tonesSent && !tones.next(louder: false))
        for pos in stride(from: 0, to: 9 * rate, by: size) {
            local.withUnsafeMutableBufferPointer { $0.update(repeating: 0.55) }
            guard tones.render(local: &local, remote: &remote, frames: size) else {
                fatalError("Music resumed between measurements")
            }
            for i in 0..<size {
                let elapsed = pos + i - rate * 2
                let index = elapsed % (rate * 12 / 10)
                let withinTrain = elapsed >= 0 && elapsed < rate * 36 / 10
                let x: Float = withinTrain && index < a.count ? a[index] * scale : 0
                let y: Float = withinTrain && index >= extra && index < extra + b.count ? b[index - extra] * scale : 0
                let j = 2 * i
                guard local[j] == x, local[j+1] == x, remote[j] == y, remote[j+1] == y else {
                    fatalError("unexpected tone, stale audio or Music in round \(round + 1), frame \(pos+i)")
                }
            }
            tones.didSubmit()
            guard tones.tonesSent == (pos + size >= last) else { fatalError("premature completion") }
        }
    }
    check("four rounds maximum and 250 ms remote offset only on repeats", !tones.next(louder: true))
    tones.end()
    check("cancel rejects continuation and permits a new session", !tones.next(louder: false) && tones.begin(louder: false))
    tones.end()
}
checkRounds()
let inactive = CalibrationPlayer()
check("standalone cannot continue when stopped", !inactive.nextRound(delayMs: 800, louder: true)
      && !inactive.connected && !inactive.tonesSent)
inactive.stop()

// A continuous one kHz sine should retain its duration, pitch and channel
// positions when converted from a series of separate capture callbacks.
for rate in [44_100, 48_000, 88_200, 96_000, 192_000] {
    let converter = try PipeConverter(sampleRate: Double(rate))
    var audio = [Float](repeating: 0, count: 2 * PipeConverter.frames)
    var total = 0, up = 0, leaks = 0
    var below = false
    let blocks = rate / PipeConverter.frames
    for block in 0..<blocks {
        for i in 0..<PipeConverter.frames {
            let frame = block * PipeConverter.frames + i
            audio[2 * i] = Float(0.5 * sin(2 * .pi * 1000 * Double(frame) / Double(rate)))
        }
        let bytes = try audio.withUnsafeBufferPointer { try converter.convert($0.baseAddress!) }
        let pcm = bytes.bindMemory(to: Int16.self)
        for i in stride(from: 0, to: pcm.count, by: 2) {
            if pcm[i] < -1000 { below = true }
            if below && pcm[i] > 1000 { up += 1; below = false }
            if abs(Int(pcm[i+1])) > 4 { leaks += 1 }
        }
        total += pcm.count / 2
    }
    let expected = Double(blocks * PipeConverter.frames) * 48_000 / Double(rate)
    let hz = Double(up) * 48_000 / Double(max(1, total))
    check("\(rate) Hz to 48 kHz, \(total) frames, \(hz) Hz tone, \(leaks) channel leaks",
          abs(Double(total) - expected) <= 2 && abs(hz - 1_000) < 4 && leaks == 0)
}

let path = "./test.pipe"
guard mkfifo(path, 0o600) == 0 else { fatalError("mkfifo") }
defer { unlink(path) }
let feed = FifoFeed(path: path)
let samples = [Float](repeating: 0.25, count: 1024)
func send() {
    samples.withUnsafeBufferPointer { feed.feed(interleaved: $0.baseAddress!, frames: 512) }
}
func writerCount() -> Int {
    var ref = stat()
    guard lstat(path, &ref) == 0 else { fatalError("stat pipe") }
    return (0..<256).filter { i in
        let fd = Int32(i)
        var info = stat()
        return fstat(fd, &info) == 0 && info.st_dev == ref.st_dev && info.st_ino == ref.st_ino
            && (fcntl(fd, F_GETFL) & O_ACCMODE) == O_WRONLY
    }.count
}
try feed.start(inputSampleRate: 48_000)
usleep(80_000)
feed.stop()
try feed.start(inputSampleRate: 48_000)
var reader = open(path, O_RDONLY | O_NONBLOCK)
guard reader >= 0 else { fatalError("open pipe") }
usleep(300_000)
check("single writer after immediate restart", writerCount() == 1)
send()
check("FIFO reports successful writes", eventually { feed.connected })
var received = [Int16](repeating: 0, count: 1024)
let size = read(reader, &received, 2048)
check("FIFO emits interleaved PCM16", size == 2048 && received.allSatisfy { abs(Int($0) - 8192) <= 4 })

close(reader)
send()
check("reader exit does not kill process", eventually { !feed.connected && writerCount() == 0 })
reader = open(path, O_RDONLY | O_NONBLOCK)
check("writer reopens pipe", eventually { writerCount() == 1 })
send()
check("writer recovers on new receiver", eventually { feed.connected })
for _ in 0..<160 { send() }
usleep(80_000)
let start = Date()
feed.stop()
check("stop joins stalled writer promptly", Date().timeIntervalSince(start) < 0.5 && writerCount() == 0)
check("stopped feed is inactive", !feed.enabled && !feed.connected)
close(reader)

let file = "./not-a-pipe-" + UUID().uuidString
defer { unlink(file) }
try Data("original".utf8).write(to: URL(fileURLWithPath: file))
let invalid = FifoFeed(path: file)
try invalid.start(inputSampleRate: 48_000)
for _ in 0..<8 {
    samples.withUnsafeBufferPointer { invalid.feed(interleaved: $0.baseAddress!, frames: 512) }
    usleep(5_000)
}
invalid.stop()
let contents = try Data(contentsOf: URL(fileURLWithPath: file))
check("ordinary files are never written", contents == Data("original".utf8))
