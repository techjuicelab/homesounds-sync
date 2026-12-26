import Foundation
import Observation

/// All trial settings live on the renderer. Only the final commit touches A/B.
@MainActor @Observable final class AutoTuneSession {
    enum Mode: CaseIterable {
        case precision, music, quick
        var seconds: Int { self == .music ? 15 : 9 }
        var rounds: Int { self == .quick ? 1 : 4 }
        func label(_ t: AppLanguage) -> String {
            switch self {
            case .precision: return t("기준음 보정", "Test tones")
            case .music: return t("음악 보정", "Music")
            case .quick: return t("빠른 측정", "Quick")
            }
        }
    }

    struct Reading: Identifiable {
        let id: Int
        let trial: Int
        let residual: Double?
        let issue: String
    }

    let mic = CalibrationMic()
    var mode = Mode.precision
    var louder = false
    private(set) var rows: [Reading] = []
    private(set) var status = ""
    private(set) var applied = false
    private(set) var tick = 0
    private(set) var round = 0
    private(set) var trial = 0
    private(set) var task: Task<Void, Never>?
    var busy: Bool { task != nil }

    func reset() {
        rows.removeAll()
        status = ""
        applied = false
        tick = 0
        round = 0
    }

    func instruction(_ studio: Studio) -> String? {
        let t = studio.language, air = studio.air
        if mode == .music && (!studio.running || !studio.hasSound) {
            return t("음악을 재생하고 동기화를 시작한 뒤 측정하세요.", "Play a song and start sync to measure with music.")
        }
        if studio.running && (!studio.streaming || studio.active.count != 1) {
            return t("스피커 두 대가 연결될 때까지 기다려 주세요.", "Wait for both speakers to connect.")
        }
        guard air.online, air.unexpectedNames.isEmpty else { return air.errorMessage ?? t("OwnTone을 확인하세요.", "Check OwnTone.") }
        guard studio.localPicks.count == 1, air.desired.count == 1, let uid = studio.localPicks.first,
              let remote = studio.remotePicks.first else {
            return t("Mac 출력과 AirPlay 출력을 하나씩 선택하세요.", "Select one Mac speaker and one AirPlay speaker.")
        }
        if studio.tuning.gain(uid) == 0 || air.volume(for: remote) == 0 {
            return t("두 스피커의 음량을 확인하세요.", "Check both speaker volumes.")
        }
        return nil
    }

    func start(_ studio: Studio) {
        guard !busy, !studio.calibrating, instruction(studio) == nil else { return }
        reset()
        task = Task { await run(studio) }
    }
    func cancel() { task?.cancel() }

    private func run(_ studio: Studio) async {
        defer { task = nil }
        let t = studio.language, air = studio.air
        guard !studio.calibrating, instruction(studio) == nil,
              let local = studio.devices.first(where: { studio.localPicks.contains($0.uid) }),
              let remote = studio.remotePicks.first else { return }
        let uid = local.uid, input = mic.inputName
        let live = studio.running, music = mode == .music
        let rate = Double(studio.sampleRate)
        let player = live ? nil : CalibrationPlayer()
        var injecting = false
        var loop = CalibrationLoop(original: studio.tuning.delay(uid))
        studio.calibrating = true
        defer {
            mic.abort()
            if injecting {
                if music { studio.endMusicTest(uid: uid) }
                else { studio.endLiveTones(uid: uid) }
            }
            player?.stop()
            if !live { air.setRunning(false) }
            studio.calibrating = false
        }
        let changed = t("연결이 바뀌어 중단했습니다. 기존 설정을 유지합니다.", "Route changed. Previous settings kept.")
        func valid() -> Bool {
            !Task.isCancelled && studio.running == live
                && (!live || (studio.streaming && studio.active == [uid] && Double(studio.sampleRate) == rate))
                && air.activeIDs == [remote] && air.desired == [remote]
                && studio.localPicks == [uid] && studio.devices.contains { $0.id == local.id && $0.uid == uid }
                && mic.inputName == input
        }
        do {
            try Task.checkCancellation()
            status = t("마이크 접근 대기 중…", "Waiting for microphone access…")
            guard await CalibrationMic.requestAccess() else {
                status = t("시스템 설정의 개인정보 보호 및 보안에서 마이크를 허용하세요.",
                           "Allow Microphone in System Settings → Privacy & Security.")
                return
            }
            try Task.checkCancellation()
            guard studio.running == live, instruction(studio) == nil, air.desired == [remote] else { status = changed; return }
            status = t("스피커 연결 중…", "Connecting speakers…")
            if live { air.refresh() } else { air.setRunning(true) }
            await air.waitUntilIdle()
            if air.online && air.activeIDs.isEmpty && air.unexpectedNames.isEmpty && air.desired == [remote] {
                try await Task.sleep(for: .seconds(1))
                air.refresh()
                await air.waitUntilIdle()
            }

            for index in 1...mode.rounds {
                try Task.checkCancellation()
                guard valid() else { status = air.errorMessage ?? changed; return }
                if music && !studio.hasSound {
                    status = t("곡이 멈췄습니다. 기존 설정을 유지합니다.", "Music stopped. Previous settings kept.")
                    return
                }
                round = index
                tick = 0
                let delay = mode == .quick ? 300.0 : loop.trial
                trial = Int(delay)
                try mic.start(music: music)
                if music {
                    guard studio.startMusicTest(uid: uid, remote: remote, delay: delay) else { status = changed; return }
                    injecting = true
                } else if let player {
                    if index == 1 {
                        try player.start(deviceID: local.id, gain: studio.tuning.gain(uid) / 100, delayMs: delay, louder: louder)
                    } else if !player.nextRound(delayMs: delay, louder: louder) { status = changed; return }
                } else if index == 1 {
                    injecting = studio.startLiveTones(uid: uid, remote: remote, baseline: delay, louder: louder)
                    guard injecting else { status = changed; return }
                } else if !studio.repeatLiveTones(uid: uid, remote: remote, delay: delay, louder: louder) {
                    status = changed
                    return
                }
                let clock = ContinuousClock()
                let start = clock.now
                status = index == 1 ? t("도착 시간 측정 중", "Measuring arrivals") : t("보정값 확인 중", "Checking alignment")
                // Leave headroom before the 10 s fail-safe on the tone injector.
                let steps = music ? 150 : 88
                for step in 1...steps {
                    try await clock.sleep(until: start.advanced(by: .milliseconds(step * 100)))
                    tick = step
                    if step % 10 == 0 && step < steps - 8 { air.refresh() }
                    guard valid() else { status = air.errorMessage ?? changed; return }
                }
                let recording = mic.stop()
                guard music || (player.map { $0.connected && $0.tonesSent } ?? studio.tonesSent) else {
                    status = t("전송이 중단됐습니다. 기존 설정을 유지합니다.", "Feed interrupted. Previous settings kept.")
                    return
                }
                status = t("신호 비교 중…", "Comparing signals…")
                let reference = music ? studio.takeMusicTest() : []
                let reading = await Task.detached(priority: .userInitiated) {
                    Self.analyze(round: index, trial: delay, samples: recording.samples, rate: recording.sampleRate,
                                 music: music, reference: reference, referenceRate: rate, t: t)
                }.value
                try Task.checkCancellation()
                guard valid(), !music || studio.hasSound, music || !live || studio.tonesSent else { status = changed; return }
                rows.append(reading)
                let decision: CalibrationLoop.Decision
                if mode == .quick {
                    if let value = reading.residual, (0...4000).contains((delay + value).rounded()) {
                        decision = .apply((delay + value).rounded())
                    } else { decision = .fail }
                } else {
                    decision = loop.accept(reading.residual)
                }
                switch decision {
                case .retry: continue
                case .fail:
                    status = music
                        ? t("검증하지 못해 기존 값을 유지했습니다. 기준음 보정을 시도하세요.", "Previous settings kept. Try Test tones for a clearer signal.")
                        : t("검증하지 못해 기존 값을 유지했습니다. 마이크 위치와 음량을 확인하세요.", "Previous settings kept. Check mic placement and speaker levels.")
                    return
                case .apply(let ms):
                    air.refresh()
                    await air.waitUntilIdle()
                    try Task.checkCancellation()
                    guard valid(), !music || studio.hasSound, music || !live || studio.tonesSent else { status = changed; return }
                    studio.focus = uid
                    studio.slot(.b, for: uid)
                    studio.delay(ms, for: uid)
                    applied = true
                    status = t("B 적용 완료", "Applied to B") + " · \(Int(ms)) ms"
                    return
                }
            }
        } catch is CancellationError {
            status = t("취소했습니다. 기존 설정을 유지합니다.", "Cancelled. Previous settings kept.")
        } catch {
            status = t("측정 실패 · ", "Measurement failed · ") + error.localizedDescription
        }
    }

    nonisolated static func analyze(round: Int, trial: Double, samples: [Float], rate: Double, music: Bool,
                                    reference: [Float], referenceRate: Double, t: AppLanguage) -> Reading {
        var residual: Double?
        var issue = ""
        if music {
            residual = MusicAnalysis.compare(reference: reference, mic: samples, referenceRate: referenceRate,
                                             micRate: rate, trial: trial)
            if residual == nil { issue = t("음악 신호 불확실", "Weak music match") }
        } else {
            let report = CalibrationDSP.diagnostics(samples: samples, sampleRate: rate)
            switch report.result {
            case .success(let raw):
                // Repeats intentionally stagger the two sweeps to separate nearly simultaneous arrivals.
                residual = raw - (round > 1 ? 250 : 0)
            case .noLocal: issue = t("Mac 신호 부족", "Weak Mac signal")
            case .noRemote: issue = t("AirPlay 신호 부족", "Weak AirPlay signal")
            case .neither: issue = t("기준음 부족", "Missing tones")
            case .unstable: issue = t("시간차 불안정", "Unstable timing")
            }
            if report.peakDB < -85 { residual = nil; issue = t("마이크 입력 부족", "Low mic input") }
        }
        return Reading(id: round, trial: Int(trial), residual: residual, issue: issue)
    }
}
