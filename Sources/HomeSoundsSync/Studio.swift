import AppKit
import Observation

@MainActor @Observable
final class Studio {
    enum Panel: String, Identifiable {
        case settings, setup, calibration
        var id: String { rawValue }
    }
    var panel: Panel?
    var language: AppLanguage {
        didSet {
            defaults.set(language.rawValue, forKey: "appLanguage")
            air.languageCode = language.rawValue
        }
    }
    private(set) var tuning: Tuning
    var devices: [AudioDevices.Device] = []
    var defaultID: UInt32 = 0
    var focus: String = ""
    var musicOpen = false
    var route: MusicRoute = .unknown
    var calibrating = false
    var running = false
    var active: Set<String> = []
    var streaming = false
    var sampleRate = 0
    var peak = 0.0
    var hasSound = false
    var issue: String?
    let air: AirPlayManager
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let engine: StudioEngine
    @ObservationIgnored private let scan: () -> (Bool, UInt32, [AudioDevices.Device])
    @ObservationIgnored private let clock: () -> Date
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var lastRefresh = Date.distantPast
    @ObservationIgnored private var lastSound = Date.distantPast
    @ObservationIgnored private var lastFrames: Int64 = 0
    @ObservationIgnored private var lastFlow = Date.distantPast
    @ObservationIgnored private var noOutputSince: Date?
    @ObservationIgnored private var started = Date.distantPast
    @ObservationIgnored private var failed: Set<String> = []

    init(defaults: UserDefaults = .standard, engine: StudioEngine = SyncEngine(),
         clock: @escaping () -> Date = Date.init,
         scan: @escaping () -> (Bool, UInt32, [AudioDevices.Device]) = {
             let devices = AudioDevices()
             return (MusicRoute.running, devices.defaultOutputDevice(), devices.allOutputDevices())
         }) {
        self.engine = engine
        self.clock = clock
        self.scan = scan
        self.defaults = defaults
        tuning = Tuning(defaults)
        language = AppLanguage(defaults.string(forKey: "appLanguage"))
        air = AirPlayManager(defaults: defaults)
        air.languageCode = language.rawValue
        engine.onOutputLost = { [weak self] _ in
            self?.lastRefresh = .distantPast
        }
    }

    var selectedDevice: AudioDevices.Device? { devices.first { $0.uid == focus } }
    var localPicks: Set<String> { tuning.enabled.intersection(devices.map(\.uid)) }
    var remotePicks: Set<String> {
        guard air.online else { return [] }
        return air.desired.intersection(air.outputs.filter { !$0.needsAuth }.map(\.id))
    }
    var canStart: Bool { !localPicks.isEmpty || !remotePicks.isEmpty }
    var stateTitle: String {
        let t = language
        if calibrating { return t("스피커 측정 중", "Measuring speakers") }
        if !running {
            if !canStart { return t("스피커를 선택하세요", "Choose your speakers") }
            return musicOpen ? t("동기화 준비 완료", "Ready to sync") : t("음악 앱을 열어 주세요", "Open Apple Music")
        }
        if active.isEmpty && !streaming { return t("출력 연결 중", "Connecting outputs") }
        if !hasSound { return t("음악 신호 대기 중", "Waiting for music") }
        if !remotePicks.isEmpty && !streaming { return t("AirPlay 연결 중", "Connecting AirPlay") }
        return t("재생 중", "Playing")
    }
    var subtitle: String {
        let t = language
        if !running { return t("음악 앱의 AirPlay 메뉴에서 이 Mac만 선택하세요.", "In Music’s AirPlay menu, select only this Mac.") }
        if !hasSound { return t("곡을 재생하거나 시스템 오디오 녹음 권한을 확인하세요.", "Play a track or check system audio recording permission.") }
        let local = t("Mac 출력 ", "Mac outputs ") + String(active.count)
        let remote = "AirPlay " + String(streaming ? air.activeIDs.count : 0)
        return "\(local)   ·   \(remote)   ·   \(Double(sampleRate) / 1000) kHz"
    }

    func beginPolling() {
        guard timer == nil else { return }
        refresh()
        let tick = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        RunLoop.main.add(tick, forMode: .common)
        timer = tick
    }
    func endPolling() {
        timer?.invalidate()
        timer = nil
    }
    func refresh() {
        lastRefresh = clock()
        let snapshot = scan()
        musicOpen = snapshot.0
        if !musicOpen { route = .unknown }
        var seen = Set<String>()
        defaultID = snapshot.1
        devices = snapshot.2.filter {
            !$0.uid.isEmpty && !$0.name.contains("HomeSoundsSync") && seen.insert($0.uid).inserted
        }.sorted { a,b in
            if (a.id == defaultID) != (b.id == defaultID) { return a.id == defaultID }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
        if selectedDevice == nil {
            focus = devices.first { tuning.enabled.contains($0.uid) }?.uid ?? devices.first?.uid ?? ""
        }
        air.refresh()
        if running {
            guard musicOpen else { stop(reason: language("음악 앱이 종료되었습니다.", "Music closed.")); return }
            if engine.running && engine.captureFormatChanged {
                stop(reason: language("출력 형식이 바뀌었습니다. 동기화를 다시 시작하세요.", "Audio format changed. Start sync again."))
                return
            }
            attachLocals()
        }
    }
    func choose(_ id: String, on: Bool) {
        issue = nil
        failed.remove(id)
        tuning.select(id, on: on)
        if on { focus = id }
        if running { attachLocals(); checkSelection() }
    }
    func chooseRemote(_ id: String, on: Bool) {
        issue = nil
        if running { try? engine.setAirPlayEnabled(false); streaming = false }
        air.setSelected(id, on: on)
        if running { checkSelection() }
    }
    private func checkSelection() {
        if localPicks.isEmpty && remotePicks.isEmpty { stop() }
    }
    func delay(_ ms: Double, for id: String) {
        guard Tuning.clamped(ms).rounded() != tuning.delay(id) else { return }
        tuning.setDelay(ms, for: id)
        engine.setDelay(uid: id, ms: tuning.delay(id))
    }
    func slot(_ slot: Tuning.Slot, for id: String) {
        tuning.setSlot(slot, for: id)
        engine.setDelay(uid: id, ms: tuning.delay(id))
    }
    func volume(_ percent: Double, for id: String) {
        tuning.setGain(percent, for: id)
        engine.setGain(uid: id, g: tuning.gain(id) / 100)
    }
    func checkMusicSelection() {
        route = MusicRoute.inspect()
        if route == .other && running {
            stop(reason: language("음악 앱에서 이 Mac만 선택한 뒤 다시 시작하세요.",
                                  "Select only this Mac in Music, then start again."))
        }
    }
    var tonesSent: Bool { engine.tonesSent }
    func startMusicTest(uid: String, remote: String, delay: Double) -> Bool {
        guard running, hasSound, streaming, active == [uid], air.activeIDs == [remote],
              !engine.captureFormatChanged, engine.musicProbe.begin(rate: engine.captureSampleRate) else { return false }
        engine.setDelay(uid: uid, ms: delay)
        return true
    }
    func takeMusicTest() -> [Float] { engine.musicProbe.finish() }
    func endMusicTest(uid: String) {
        engine.musicProbe.cancel()
        engine.setDelay(uid: uid, ms: tuning.delay(uid))
    }
    func repeatLiveTones(uid: String, remote: String, delay: Double, louder: Bool) -> Bool {
        guard running, streaming, active == [uid], air.activeIDs == [remote],
              !engine.captureFormatChanged, engine.nextTones(louder: louder) else { return false }
        engine.setDelay(uid: uid, ms: delay)
        return true
    }
    func startLiveTones(uid: String, remote: String, baseline: Double, louder: Bool) -> Bool {
        guard running, streaming, active == [uid], air.activeIDs == [remote],
              !engine.captureFormatChanged, engine.beginTones(louder: louder) else { return false }
        engine.setDelay(uid: uid, ms: baseline)
        engine.setGain(uid: uid, g: min(1, tuning.gain(uid) / 100))
        return true
    }
    func endLiveTones(uid: String) {
        engine.endTones()
        engine.setDelay(uid: uid, ms: tuning.delay(uid))
        engine.setGain(uid: uid, g: tuning.gain(uid) / 100)
    }

    func toggle() {
        guard !calibrating, panel != .calibration else { return }
        if running { stop(); return }
        issue = nil
        refresh()
        guard canStart else { return }
        guard musicOpen else { openMusic(); return }
        if route == .other {
            panel = .setup
            return
        }
        failed.removeAll()
        started = clock()
        running = true
        air.setRunning(true)
        poll()
    }
    func stop(reason: String? = nil) {
        running = false
        engine.stop()
        air.setRunning(false)
        active = []
        streaming = false
        hasSound = false
        peak = 0
        sampleRate = 0
        lastSound = .distantPast
        noOutputSince = nil
        issue = reason
    }
    func openMusic() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Music") {
            NSWorkspace.shared.open(url)
        }
    }
    private func attachLocals() {
        guard engine.running else { return }
        let wanted = localPicks
        for id in engine.activeOutputUIDs where !wanted.contains(id) { engine.removeOutput(uid: id) }
        for dev in devices where wanted.contains(dev.uid) && !failed.contains(dev.uid) && !engine.hasOutput(uid: dev.uid) {
            do {
                try engine.addOutput(uid: dev.uid, deviceID: dev.id,
                                     delayMs: tuning.delay(dev.uid), gain: tuning.gain(dev.uid) / 100)
            } catch {
                failed.insert(dev.uid)
                issue = dev.name + language(" 출력을 시작하지 못했습니다. 다시 선택하세요.", " could not start. Toggle it to retry.")
            }
        }
        active = Set(engine.activeOutputUIDs)
    }
    func poll() {
        let now = clock()
        if now.timeIntervalSince(lastRefresh) >= 3 { refresh() }
        guard running else { return }
        let send = !air.activeIDs.isEmpty
        if !engine.running {
            // Never mute Music just because a saved remote id exists.
            guard send || !localPicks.isEmpty else {
                if now.timeIntervalSince(started) > 8 { stop(reason: air.errorMessage ?? noSpeakers) }
                return
            }
            do {
                try engine.start(airPlay: false)
                sampleRate = Int(engine.captureSampleRate)
                lastFlow = now
                lastFrames = 0
                attachLocals()
            } catch {
                stop(reason: language("음악 캡처를 시작할 수 없습니다. 음악 앱과 녹음 권한을 확인하세요.",
                                      "Capture failed. Check Music and system audio permission."))
                return
            }
        }
        do { try engine.setAirPlayEnabled(send) }
        catch {
            stop(reason: language("AirPlay 전송을 시작할 수 없습니다.", "Could not start the AirPlay feed."))
            return
        }
        streaming = send && engine.fifoConnected
        if active.isEmpty && !streaming {
            if noOutputSince == nil { noOutputSince = now }
            if (!send && remotePicks.isEmpty) || now.timeIntervalSince(noOutputSince ?? now) > 5 {
                stop(reason: issue ?? air.errorMessage ?? noSpeakers)
                return
            }
        } else { noOutputSince = nil }
        let frames = engine.framesCaptured
        if frames != lastFrames { lastFlow = now; lastFrames = frames }
        if now.timeIntervalSince(lastFlow) > 6 {
            stop(reason: language("캡처가 멈춰 원음을 복원했습니다. 오디오 녹음 권한을 확인하세요.",
                                  "Capture stopped. Music output restored. Check audio recording permission."))
            return
        }
        let value = engine.takePeak()
        peak = max(value, peak * 0.68)
        if peak < 0.0001 { peak = 0 }
        if value > 0.0001 { lastSound = now }
        hasSound = now.timeIntervalSince(lastSound) < 2
    }
    private var noSpeakers: String {
        language("출력을 확인할 수 없어 동기화를 중지했습니다. 스피커와 OwnTone을 확인하세요.",
                 "Sync stopped. Check your speakers and OwnTone connection.")
    }
}
