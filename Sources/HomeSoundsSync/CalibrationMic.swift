import AVFoundation
import CoreAudio
import Foundation
import Synchronization

/// Only an explicit calibration request should create a microphone engine.
/// No tap is connected to a mixer or output. The microphone never feeds AirPlay.
@MainActor final class CalibrationMic {
    enum Failure: LocalizedError {
        case permission, unavailable, invalidFormat
        var errorDescription: String? {
            let ko = Locale.preferredLanguages.first?.hasPrefix("ko") == true
            switch self {
            case .permission: return ko ? "마이크 권한을 허용하세요." : "Allow microphone access to calibrate."
            case .unavailable: return ko ? "시스템 설정에서 마이크를 선택하세요." : "Choose a microphone in System Settings."
            case .invalidFormat: return ko ? "다른 마이크를 선택하세요." : "Unsupported input format. Choose another microphone."
            }
        }
    }

    private var recording: MicRecording?
    private var timeout: Task<Void, Never>?

    static func requestAccess() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .audio)
        default: return false
        }
    }

    private var inputID: AudioDeviceID {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                                mScope: kAudioObjectPropertyScopeGlobal,
                                                mElement: kAudioObjectPropertyElementMain)
        var device = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil,
                                         &size, &device) == noErr else { return kAudioObjectUnknown }
        return device
    }

    var inputName: String {
        let id = inputID
        var address = AudioObjectPropertyAddress(mSelector: kAudioObjectPropertyName,
                                                mScope: kAudioObjectPropertyScopeGlobal,
                                                mElement: kAudioObjectPropertyElementMain)
        var name: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard id != kAudioObjectUnknown,
              AudioObjectGetPropertyData(id, &address, 0, nil, &size, &name) == noErr,
              let name else { return Locale.preferredLanguages.first?.hasPrefix("ko") == true ? "입력 없음" : "No input" }
        return name.takeRetainedValue() as String
    }

    func start(music: Bool = false) throws {
        abort()
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else { throw Failure.permission }
        guard inputID != kAudioObjectUnknown else { throw Failure.unavailable }
        let cutoff = music ? 16 : 10
        let session = try MicRecording(cutoff: cutoff)
        recording = session
        timeout = Task { @MainActor [weak self, weak session] in
            do { try await Task.sleep(for: .seconds(cutoff)) } catch { return }
            guard let session, self?.recording === session else { return }
            session.finish()
        }
    }

    func stop() -> (samples: [Float], sampleRate: Double) {
        guard let session = recording else { return ([], 0) }
        abort()
        return (session.buffer.snapshot(), session.buffer.rate)
    }

    func abort() {
        timeout?.cancel()
        timeout = nil
        recording?.finish()
        recording = nil
    }
}

/// Keep tap creation outside the main actor to avoid implicitly isolating the audio callback.
private final class MicRecording {
    private var engine: AVAudioEngine?
    let buffer: MicSamples

    init(cutoff: Int) throws {
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let hardware = input.inputFormat(forBus: 0)
        guard hardware.channelCount > 0, hardware.sampleRate > 0 else {
            throw CalibrationMic.Failure.unavailable
        }
        let stream = input.outputFormat(forBus: 0)
        guard stream.channelCount > 0, stream.commonFormat == .pcmFormatFloat32,
              (8000...192000).contains(stream.sampleRate) else {
            throw CalibrationMic.Failure.invalidFormat
        }
        let target = MicSamples(rate: stream.sampleRate, cutoff: cutoff)
        self.buffer = target
        self.engine = engine
        input.installTap(onBus: 0, bufferSize: 1024, format: nil) { [target] audio, _ in
            target.append(audio)
        }
        do { try engine.start() }
        catch { finish(); throw error }
    }

    func finish() {
        guard let engine else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        self.engine = nil
    }

    deinit { finish() }
}

/// One tap writer publishes only the initialized prefix. A late callback can
/// never overwrite anything already returned by snapshot().
private final class MicSamples: @unchecked Sendable {
    let rate: Double
    private let capacity: Int
    private let samples: UnsafeMutablePointer<Float>
    private let length = Atomic<Int>(0)
    private let invalid = Atomic<Bool>(false)

    init(rate: Double, cutoff: Int) {
        self.rate = rate
        capacity = Int(rate * Double(cutoff))
        samples = .allocate(capacity: capacity)
        samples.initialize(repeating: 0, count: capacity)
    }

    deinit { samples.deallocate() }

    func append(_ audio: AVAudioPCMBuffer) {
        guard audio.frameLength > 0 else { return }
        guard audio.format.sampleRate == rate, audio.format.channelCount > 0,
              let data = audio.floatChannelData, audio.stride > 0 else {
            invalid.store(true, ordering: .releasing)
            return
        }
        let index = length.load(ordering: .relaxed)
        let n = min(capacity - index, Int(audio.frameLength))
        guard n > 0 else { return }
        let channel = data[0]
        let stride = audio.stride
        for i in 0..<n {
            let value = channel[i * stride]
            samples[index + i] = value.isFinite ? value : 0
        }
        length.store(index + n, ordering: .releasing)
    }

    func snapshot() -> [Float] {
        let count = length.load(ordering: .acquiring)
        guard !invalid.load(ordering: .acquiring) else { return [] }
        return Array(UnsafeBufferPointer(start: samples, count: count))
    }
}
