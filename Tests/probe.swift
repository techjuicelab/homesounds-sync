import Foundation

for rate in [44_100, 48_000, 96_000, 192_000] {
    let probe = MusicProbe()
    let block = 511
    var dry = [Float](repeating: 0.75, count: block * 2)
    for i in 0..<block { dry[i * 2 + 1] = -0.25 }
    var l = dry, r = dry
    precondition(!probe.begin(rate: .nan))
    precondition(!probe.render(local: &l, remote: &r, frames: block))
    precondition(probe.begin(rate: Double(rate)) && !probe.begin(rate: Double(rate)))
    precondition(probe.render(local: &l, remote: &r, frames: block))
    probe.cancel()
    precondition(probe.finish().isEmpty)
    precondition(probe.begin(rate: Double(rate)))
    for frame in stride(from: 0, to: 15 * rate, by: block) {
        l = dry
        precondition(probe.render(local: &l, remote: &r, frames: block))
        if frame > rate && frame < rate * 4 { precondition(l[0] == 0.75 && r[0] == 0) }
        if frame > rate * 6 && frame < rate * 9 { precondition(l[0] == 0 && r[0] == 0.75) }
        if frame > rate * 11 { precondition(l[0] == 0.75 && r[0] == 0.75) }
    }
    let ref = probe.finish()
    precondition(ref.count == 15 * rate && ref.allSatisfy { $0 == 0.25 })
    precondition(!probe.render(local: &l, remote: &r, frames: block))
}
print("Music isolation, sample boundaries, stereo reference and cancellation passed")
