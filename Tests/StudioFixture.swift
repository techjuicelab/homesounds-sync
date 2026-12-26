import SwiftUI

private final class MemoryDefaults: UserDefaults {
    private var values: [String: Any] = [:]
    override func object(forKey key: String) -> Any? { values[key] }
    override func string(forKey key: String) -> String? { values[key] as? String }
    override func stringArray(forKey key: String) -> [String]? { values[key] as? [String] }
    override func dictionary(forKey key: String) -> [String:Any]? { values[key] as? [String:Any] }
    override func set(_ value: Any?, forKey key: String) { values[key] = value }
}

@main struct StudioFixture {
    @MainActor static func main() throws {
        checkRoutes()
        checkCorrection()
        let store = MemoryDefaults()
        store.set(["usb": 1680.0], forKey: "localDelayMsByUID")
        store.set(["usb", "gone"], forKey: "enabledLocalUIDs")
        store.set(["42"], forKey: "enabledAirPlayIds")
        let studio = Studio(defaults: store)
        studio.air.setPreviewOutputs([])
        precondition(!studio.canStart)
        studio.devices = [.init(id: 1, name: "Studio Monitor", uid: "usb"),
                          .init(id: 2, name: "Mac Studio Speakers", uid: "mac")]
        studio.defaultID = 1
        studio.musicOpen = true
        studio.focus = "usb"
        precondition(studio.canStart && studio.tuning.delay("usb") == 1680)
        studio.slot(.b, for: "usb")
        precondition(studio.tuning.delay("usb") == 1680)
        studio.delay(-300, for: "usb")
        precondition(studio.tuning.delay("usb") == 0)
        studio.delay(25000, for: "usb")
        precondition(studio.tuning.delay("usb") == 20000)
        studio.delay(1695, for: "usb")
        studio.volume(67, for: "usb")
        let saved = Tuning(store)
        precondition(saved.slot("usb") == .b && saved.delay("usb") == 1695 && saved.gain("usb") == 67)
        studio.slot(.a, for: "usb")
        precondition(studio.tuning.delay("usb") == 1680 && studio.tuning.delay("mac") == 2000)
        studio.choose("usb", on: false)
        precondition(!studio.canStart)
        studio.choose("usb", on: true)
        studio.air.setPreviewOutputs([.init(id: "42", name: "Living Room", selected: true, volume: 52),
                                      .init(id: "43", name: "Kitchen", selected: false, volume: 25)])
        studio.air.setRunning(true)
        studio.running = true
        studio.active = ["usb"]
        studio.hasSound = true
        studio.streaming = true
        studio.sampleRate = 48000
        studio.peak = 0.22
        precondition(studio.air.activeIDs == ["42"])
        print("Studio settings, A/B, migration, range, eligibility and persisted selection passed")
        guard let directory = CommandLine.arguments.dropFirst().first else { return }
        _ = NSApplication.shared
        for language in AppLanguage.allCases {
            studio.language = language
            try render(StudioView(studio: studio), 976, 712, directory, "studio-" + language.rawValue)
        }
        try render(StudioView(studio: studio), 820, 626, directory, "dark", dark: true)
        try render(Options(studio: studio, panel: .setup, checkUpdates: nil), 520, 500, directory, "setup")
        studio.stop()
        studio.devices = []
        studio.air.setPreviewOutputs([])
        studio.language = .ko
        try render(StudioView(studio: studio), 820, 626, directory, "empty")
    }

    @MainActor static func render<V: View>(_ view: V, _ w: CGFloat, _ h: CGFloat, _ dir: String,
                                            _ name: String, dark: Bool = false) throws {
        let rect = NSRect(x: 0, y: 0, width: w, height: h)
        let window = NSWindow(contentRect: rect, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let host = NSHostingView(rootView: view.environment(\.colorScheme, dark ? .dark : .light).frame(width: w, height: h).background(.background))
        window.contentView = host
        host.frame = rect
        window.layoutIfNeeded()
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.16))
        let image = host.bitmapImageRepForCachingDisplay(in: rect)!
        host.cacheDisplay(in: rect, to: image)
        try image.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: dir + "/" + name + ".png"))
    }
}

private final class FakeEngine: StudioEngine {
    var running = false
    var activeOutputUIDs: [String] = []
    var fifoConnected = false
    var framesCaptured: Int64 = 0
    var captureFormatChanged = false
    let captureSampleRate = 44100.0
    var onOutputLost: ((String) -> Void)?
    var send = false
    var rejectLocal = false
    let musicProbe = MusicProbe()
    func nextTones(louder: Bool) -> Bool { tonesSent }
    var tonesSent = false
    var lastDelay = 0.0
    func beginTones(louder: Bool) -> Bool { tonesSent = true; return true }
    func endTones() { tonesSent = false }
    func takePeak() -> Double { 0.21 }
    func start(airPlay: Bool) throws { running = true; send = airPlay }
    func stop() { running = false; activeOutputUIDs = []; send = false }
    func setAirPlayEnabled(_ enabled: Bool) throws { send = enabled }
    func hasOutput(uid: String) -> Bool { activeOutputUIDs.contains(uid) }
    func addOutput(uid: String, deviceID: UInt32, delayMs: Double, gain: Double) throws {
        if rejectLocal { throw CocoaError(.fileNoSuchFile) }
        activeOutputUIDs.append(uid)
    }
    func removeOutput(uid: String) { activeOutputUIDs.removeAll { $0 == uid } }
    func setDelay(uid: String, ms: Double) { lastDelay = ms }
    func setGain(uid: String, g: Double) {}
}

@MainActor private func checkRoutes() {
    var time = Date()
    var music = true
    let engine = FakeEngine()
    let studio = Studio(defaults: MemoryDefaults(), engine: engine, clock: { time },
                        scan: { (music, 1, [.init(id: 1, name: "USB", uid: "one")]) })
    let living = OwnToneClient.Output(id: "2", name: "Room", selected: true, volume: 40)
    let extra = OwnToneClient.Output(id: "3", name: "Other", selected: true, volume: 50)
    studio.air.setPreviewOutputs([living])
    studio.refresh()
    studio.choose("one", on: true)
    studio.toggle()
    precondition(studio.active == ["one"] && !engine.send)
    studio.chooseRemote("2", on: true)
    engine.fifoConnected = true
    studio.poll()
    precondition(studio.streaming && engine.send)
    precondition(!studio.startLiveTones(uid: "one", remote: "3", baseline: 300, louder: false))
    studio.calibrating = true
    studio.toggle()
    precondition(studio.startLiveTones(uid: "one", remote: "2", baseline: 300, louder: true))
    precondition(studio.tonesSent && engine.lastDelay == 300 && studio.tuning.delay("one") == 2000)
    precondition(studio.repeatLiveTones(uid: "one", remote: "2", delay: 940, louder: true))
    precondition(engine.lastDelay == 940 && studio.tuning.delay("one") == 2000)
    studio.endLiveTones(uid: "one")
    precondition(engine.lastDelay == 2000 && !studio.tonesSent && studio.running && studio.streaming)
    studio.hasSound = true
    precondition(studio.startMusicTest(uid: "one", remote: "2", delay: 930))
    precondition(engine.lastDelay == 930 && studio.tuning.delay("one") == 2000)
    studio.endMusicTest(uid: "one")
    precondition(engine.lastDelay == 2000 && studio.takeMusicTest().isEmpty)
    studio.calibrating = false
    studio.air.setPreviewOutputs([living, extra])
    studio.poll()
    precondition(!studio.streaming && !engine.send && studio.running)
    studio.chooseRemote("2", on: false)
    studio.choose("one", on: false)
    precondition(!engine.running && !studio.running)
    engine.rejectLocal = true
    studio.choose("one", on: true)
    studio.toggle()
    precondition(!engine.running && studio.issue != nil)
    engine.rejectLocal = false
    studio.toggle()
    engine.captureFormatChanged = true
    studio.refresh()
    precondition(!engine.running && studio.issue != nil)
    engine.captureFormatChanged = false
    studio.toggle()
    time.addTimeInterval(7)
    studio.poll()
    precondition(!engine.running && studio.issue != nil)
    studio.toggle()
    music = false
    studio.refresh()
    precondition(!engine.running && studio.issue != nil)
    music = true
    studio.choose("one", on: false)
    studio.air.setPreviewOutputs([living])
    studio.chooseRemote("2", on: true)
    engine.fifoConnected = false
    studio.toggle()
    precondition(engine.running && engine.send && !studio.streaming)
    time.addTimeInterval(6)
    engine.framesCaptured += 1
    studio.poll()
    precondition(!engine.running && studio.issue != nil)
    print("Route gating, extra speakers, last output, local failure, format change, stalled input, Music quit and offline pipe passed")
}

private func checkCorrection() {
    let rate = 48000.0
    var loop = CalibrationLoop(original: 903)
    for round in 1...2 {
        var samples = [Float](repeating: 0, count: 9 * 48_000)
        for remote in [false, true] {
            let pulse = CalibrationDSP.pulse(remote: remote, sampleRate: rate)
            let ms = remote ? 980 + (round > 1 ? 250 : 0) : Int(loop.trial)
            for n in 0..<3 {
                let start = 96000 + ms * 48 + 57600 * n
                for k in pulse.indices { samples[start + k] += pulse[k] }
            }
        }
        let reading = AutoTuneSession.analyze(round: round, trial: loop.trial, samples: samples, rate: rate,
                                              music: false, reference: [], referenceRate: rate, t: .en)
        let action = loop.accept(reading.residual)
        precondition(round == 1 ? action == .retry : action == .apply(980))
    }
    print("Two-round 903 → 980 ms tone correction and stagger compensation passed")
}
