import CoreAudio

/// Device-independent surface used by the mixer. The test engine needs no audio permissions.
protocol StudioEngine: AnyObject {
    var running: Bool { get }
    var activeOutputUIDs: [String] { get }
    var fifoConnected: Bool { get }
    var framesCaptured: Int64 { get }
    var captureFormatChanged: Bool { get }
    var captureSampleRate: Double { get }
    var onOutputLost: ((String) -> Void)? { get set }
    var musicProbe: MusicProbe { get }
    func nextTones(louder: Bool) -> Bool
    func beginTones(louder: Bool) -> Bool
    func endTones()
    var tonesSent: Bool { get }
    func takePeak() -> Double
    func start(airPlay: Bool) throws
    func stop()
    func setAirPlayEnabled(_ enabled: Bool) throws
    func hasOutput(uid: String) -> Bool
    func addOutput(uid: String, deviceID: AudioObjectID, delayMs: Double, gain: Double) throws
    func removeOutput(uid: String)
    func setDelay(uid: String, ms: Double)
    func setGain(uid: String, g: Double)
}

extension SyncEngine: StudioEngine {}
