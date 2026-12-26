import SwiftUI

struct CalibrationSheet: View {
    let studio: Studio
    @Environment(\.dismiss) private var dismiss
    @ViewState private var mic = CalibrationMic()
    @ViewState private var task: Task<Void, Never>?
    @ViewState private var status = ""
    @ViewState private var elapsed = 0
    @ViewState private var applied = false
    @ViewState private var louder = false
    @ViewState private var details = ""
    private var t: AppLanguage { studio.language }
    private var air: AirPlayManager { studio.air }
    private var local: AudioDevices.Device? {
        studio.devices.first { studio.localPicks.contains($0.uid) }
    }
    private var remote: OwnToneClient.Output? {
        air.outputs.first { studio.remotePicks.contains($0.id) }
    }
    private var instruction: String? {
        if studio.running && (!studio.streaming || studio.active.count != 1) {
            return t("동기화 연결을 확인하세요.", "Wait for both speakers to connect.")
        }
        if !air.online || !air.unexpectedNames.isEmpty { return air.errorMessage ?? t("OwnTone을 확인하세요.", "Check OwnTone.") }
        guard studio.localPicks.count == 1, air.desired.count == 1, let local, let remote else {
            return t("스피커 목록에서 Mac 출력과 AirPlay 출력을 하나씩 켜세요.",
                     "Select one Mac speaker and one AirPlay speaker in the mixer.")
        }
        if studio.tuning.gain(local.uid) == 0 || air.volume(for: remote.id) == 0 {
            return t("두 스피커의 음량을 확인하세요.", "Check both speaker volumes.")
        }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Label(t("자동 보정", "Auto tune"), systemImage: "waveform")
                .font(.title2.bold()).foregroundStyle(Color.iris)
            VStack(spacing: 10) {
                LabeledContent("Mac", value: local?.name ?? "—")
                LabeledContent("AirPlay", value: remote?.name ?? "—")
                LabeledContent(t("마이크", "Microphone"), value: mic.inputName)
            }.padding(16).surface()
            if studio.running {
                Label(t("현재 연결을 유지합니다. 기준음이 나오는 동안 곡은 계속 진행될 수 있습니다.",
                        "Using the current connection. Your track may advance during the test."),
                      systemImage: "airplayaudio").foregroundStyle(Color.sea)
            }
            Text(t("음악을 잠시 멈추고 마이크를 듣는 위치에 두세요. 약 9초간 두 스피커에서 짧은 기준음이 세 번씩 울립니다. 소리는 이 Mac의 메모리에서만 분석합니다.",
                   "Pause music and place the mic where you listen. Each speaker plays three short tones over 9 seconds. Microphone audio is analyzed in memory on this Mac only."))
            Text(t("측정이 일치하면 B를 덮어쓰고 적용합니다. A는 유지됩니다.",
                   "Consistent readings replace and activate B. A stays unchanged."))
                .foregroundStyle(.secondary)
            Toggle(t("기준음만 더 크게 (+6 dB)", "Louder test tones (+6 dB)"), isOn: $louder)
                .disabled(task != nil)
            if !details.isEmpty {
                DisclosureGroup(t("측정 세부 정보", "Measurement details")) {
                    Text(details).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
            }
            if task != nil && elapsed > 0 {
                ProgressView(value: Double(elapsed), total: 90).tint(.iris)
            }
            if !status.isEmpty || instruction != nil {
                Text(status.isEmpty ? instruction ?? "" : status)
                    .fontWeight(.medium).foregroundStyle(applied ? Color.sea : Color.primary)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            HStack {
                if task != nil {
                    ProgressView().controlSize(.small)
                    Spacer()
                    Button(t("측정 취소", "Cancel measurement")) { task?.cancel() }
                } else {
                    Button(t("닫기", "Close")) { dismiss() }.keyboardShortcut(.cancelAction)
                    Spacer()
                    Button(t("측정 시작", "Measure")) {
                        task = Task { await measure() }
                    }.disabled(instruction != nil).buttonStyle(.borderedProminent).tint(.iris)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true).padding(26).frame(width: 470)
        .interactiveDismissDisabled(task != nil)
        .onDisappear { task?.cancel() }
    }

    @MainActor private func measure() async {
        defer { task = nil }
        guard !studio.calibrating, instruction == nil, let local, let remote else { return }
        let input = mic.inputName
        let uid = local.uid
        // Use a known short delay so an old setting never shifts a tone
        // outside the recording or obscures the other speaker.
        let baseline = 300.0
        let live = studio.running
        var injecting = false
        let player = live ? nil : CalibrationPlayer()
        studio.calibrating = true
        applied = false
        details = ""
        elapsed = 0
        defer {
            mic.abort()
            if injecting { studio.endLiveTones(uid: uid) }
            player?.stop()
            if !live { air.setRunning(false) }
            studio.calibrating = false
        }
        let changed = t("연결이 바뀌어 측정을 중단했습니다.", "Route changed. Measurement stopped.")
        func valid() -> Bool {
            !Task.isCancelled && studio.running == live
                && (!live || (studio.streaming && studio.active == [uid]))
                && air.activeIDs == [remote.id] && air.desired == [remote.id]
                && studio.localPicks == [uid] && self.local?.id == local.id && mic.inputName == input
        }
        do {
            status = t("마이크 접근 대기 중…", "Waiting for microphone access…")
            guard await CalibrationMic.requestAccess() else {
                status = t("시스템 설정의 개인정보 보호 및 보안에서 마이크를 허용하세요.",
                           "Allow Microphone in System Settings → Privacy & Security.")
                return
            }
            try Task.checkCancellation()
            guard studio.running == live, instruction == nil, air.desired == [remote.id] else { status = changed; return }
            status = t("스피커 연결 중…", "Connecting speakers…")
            if live { air.refresh() } else { air.setRunning(true) }
            await air.waitUntilIdle()
            try Task.checkCancellation()
            if air.online, air.activeIDs.isEmpty, air.unexpectedNames.isEmpty,
               air.desired == [remote.id], !remote.needsAuth {
                // Network permission or discovery can still be settling.
                try await Task.sleep(for: .seconds(1))
                air.refresh()
                await air.waitUntilIdle()
                try Task.checkCancellation()
            }
            guard valid() else { status = air.errorMessage ?? changed; return }
            try mic.start()
            if let player {
                try player.start(deviceID: local.id, gain: studio.tuning.gain(uid) / 100, delayMs: baseline, louder: louder)
            } else {
                injecting = studio.startLiveTones(uid: uid, remote: remote.id, baseline: baseline, louder: louder)
                guard injecting else { status = changed; return }
            }
            status = t("측정 중 · 잠시 조용히 해주세요.", "Listening · Keep the room quiet.")
            let clock = ContinuousClock()
            let start = clock.now
            for tick in 1...90 {
                try await clock.sleep(until: start.advanced(by: .milliseconds(tick * 100)))
                elapsed = tick
                if tick % 10 == 0 { air.refresh() }
                guard valid() else { status = air.errorMessage ?? changed; return }
            }
            let recording = mic.stop()
            let connected = player?.connected ?? studio.tonesSent
            player?.stop()
            guard connected else {
                status = t("AirPlay 전송을 확인하세요.", "Check the AirPlay feed.")
                return
            }
            status = t("도착 시간 비교 중…", "Comparing arrivals…")
            let report = await Task.detached(priority: .userInitiated) {
                CalibrationDSP.diagnostics(samples: recording.samples, sampleRate: recording.sampleRate)
            }.value
            await air.waitUntilIdle()
            try Task.checkCancellation()
            guard valid(), !live || studio.tonesSent else { status = changed; return }
            details = report.summary
            if recording.samples.isEmpty || report.peakDB < -85 {
                status = t("마이크 신호가 거의 없습니다. 입력 음소거와 소음 제거 설정을 확인하세요.",
                           "Almost no microphone input. Check mute and noise suppression.")
                return
            }
            switch report.result {
            case .success(let offset):
                let target = (baseline + offset).rounded()
                guard (0...4000).contains(target) else {
                    status = t("자동 보정 범위를 벗어났습니다. 수동 조절을 사용하세요.", "Outside the automatic range. Tune manually.")
                    return
                }
                studio.focus = uid
                studio.slot(.b, for: uid)
                studio.delay(target, for: uid)
                applied = true
                status = t("세 번 일치 · B 적용 ", "Three consistent readings · Applied B ") + "\(Int(target)) ms"
            case .noLocal:
                status = t("Mac 기준음이 약합니다. 출력과 음량을 확인하세요.", "Mac tones missing. Check the speaker and volume.")
            case .noRemote:
                status = t("AirPlay 기준음이 약합니다. 연결과 음량을 확인하세요.", "AirPlay tones missing. Check the connection and volume.")
            case .neither:
                status = t("기준음이 부족합니다. 마이크 위치와 음량을 확인하세요.", "Not enough tones. Check mic placement and volume.")
            case .unstable:
                status = t("시간차가 일정하지 않아 저장하지 않았습니다. 다시 측정하세요.", "Timing varied. Nothing saved. Try again.")
            }
        } catch is CancellationError {
            status = t("측정을 취소했습니다.", "Measurement cancelled.")
        } catch {
            status = t("측정을 시작할 수 없습니다. ", "Could not start measurement. ") + error.localizedDescription
        }
    }
}
