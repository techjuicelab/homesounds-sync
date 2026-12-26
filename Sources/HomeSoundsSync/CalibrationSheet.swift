import SwiftUI

struct CalibrationSheet: View {
    let studio: Studio
    @Environment(\.dismiss) private var dismiss
    @ViewState private var session = AutoTuneSession()
    private var t: AppLanguage { studio.language }
    private var music: Bool { session.mode == .music }
    private var quick: Bool { session.mode == .quick }
    private var local: AudioDevices.Device? { studio.devices.first { studio.localPicks.contains($0.uid) } }
    private var remote: OwnToneClient.Output? { studio.air.outputs.first { studio.remotePicks.contains($0.id) } }

    var body: some View {
        @Bindable var session = session
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Label(t("자동 보정", "Auto tune"), systemImage: "waveform")
                    .font(.title2.bold()).foregroundStyle(Color.iris)
                Spacer()
                Text(music ? "30–60 s" : (quick ? "9 s" : "18–36 s"))
                    .monospacedDigit().foregroundStyle(.secondary)
            }
            Picker(t("측정 방식", "Method"), selection: $session.mode) {
                ForEach(AutoTuneSession.Mode.allCases, id: \.self) { mode in
                    Text(mode.label(t)).tag(mode)
                }
            }.pickerStyle(.segmented).labelsHidden().disabled(session.busy)
                .onChange(of: session.mode) { _, _ in session.reset() }
            VStack(spacing: 10) {
                LabeledContent("Mac", value: local?.name ?? "—")
                LabeledContent("AirPlay", value: remote?.name ?? "—")
                LabeledContent(t("마이크", "Microphone"), value: session.mic.inputName)
            }.lineLimit(1).padding(14).surface()
            if session.busy && session.round > 0 {
                HStack {
                    Text(t("측정", "Round") + " \(session.round) / \(session.mode.rounds)")
                    Spacer()
                    Text(t("시험 지연", "Trial delay") + "  \(session.trial) ms")
                }.fontWeight(.medium).monospacedDigit()
                ProgressView(value: Double(session.tick), total: music ? 150 : 88).tint(.iris)
            } else if !session.busy && session.rows.isEmpty {
                instructions
            }
            if !session.rows.isEmpty {
                VStack(spacing: 9) {
                    ForEach(session.rows) { row in
                        HStack(spacing: 12) {
                            Text("\(row.id)").fontWeight(.semibold).frame(width: 22, height: 22)
                                .background(Color.iris.opacity(0.12), in: Circle())
                            Text("\(row.trial) ms").fontWeight(.medium)
                            Spacer()
                            if let error = row.residual {
                                Text(residualLabel(error))
                                    .foregroundStyle(abs(error) <= 3 ? Color.sea : Color.primary)
                            } else {
                                Text(row.issue).foregroundStyle(.secondary)
                            }
                        }
                    }
                }.monospacedDigit().padding(12).surface()
            }
            if !session.status.isEmpty {
                Label(session.status, systemImage: session.applied ? "checkmark.circle.fill" : "waveform")
                    .foregroundStyle(session.applied ? Color.sea : Color.primary).fontWeight(.medium)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            if !session.busy, let issue = session.instruction(studio), !session.applied {
                Label(issue, systemImage: "info.circle").foregroundStyle(.secondary)
            }
            HStack {
                if session.busy {
                    ProgressView().controlSize(.small)
                    Text(t("마이크 사용 중 · 기기 내 분석", "On-device analysis")).foregroundStyle(.secondary)
                    Spacer()
                    Button(t("측정 취소", "Cancel measurement")) { session.cancel() }
                } else {
                    Button(t("닫기", "Close")) { dismiss() }.keyboardShortcut(.cancelAction)
                    Spacer()
                    if !music {
                        Toggle(t("기준음 +6 dB", "Tones +6 dB"), isOn: $session.louder)
                            .help(t("음악 음량은 그대로 둡니다.", "Leaves music volume unchanged."))
                    }
                    Button(t("측정 시작", "Measure")) { session.start(studio) }
                        .disabled(session.instruction(studio) != nil)
                        .buttonStyle(.borderedProminent).tint(.iris)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true).padding(24).frame(width: 486)
        .interactiveDismissDisabled(session.busy)
        .onDisappear { session.cancel() }
    }

    private var instructions: some View {
        VStack(alignment: .leading, spacing: 9) {
            if music {
                Text(t("곡을 계속 재생하세요. 15초씩 최대 4회, Mac과 AirPlay를 번갈아 재생한 뒤 함께 들려줍니다. 두 신호가 선명할 때만 조정합니다.",
                       "Keep music playing. Each 15-second round plays the Mac, AirPlay, then both. Up to four rounds match the song to the mic signal."))
            } else if quick {
                Text(t("음악을 잠시 멈춰 주세요. 한 번에 세 쌍의 기준음을 비교해 재검증 없이 B에 저장합니다.",
                       "Pause music. A single pass compares three pairs of tones and saves to B without a follow-up check."))
            } else {
                Text(t("음악을 잠시 멈추고 마이크를 듣는 위치에 두세요. 짧은 기준음으로 최대 4회 지연을 조정하고 다시 확인합니다.",
                       "Pause music and position the mic where you listen. Up to four rounds of short tones adjust and recheck the delay."))
            }
            if !quick {
                Text(t("두 측정이 일치하고 마지막 오차가 3 ms 이내이면 B를 교체합니다. A는 유지됩니다.",
                       "Two readings must agree and the final offset must be within 3 ms to replace B. A stays unchanged."))
                    .foregroundStyle(.secondary)
            }
            Label(t("마이크 소리는 이 Mac의 메모리에서만 분석합니다.", "Mic audio stays in memory on this Mac."),
                  systemImage: "lock").font(.callout).foregroundStyle(.secondary)
        }
    }

    private func residualLabel(_ error: Double) -> String {
        let value = String(format: "%.1f ms", abs(error))
        if abs(error) <= 3 { return t("남은 오차 ", "Residual ") + value }
        return (error > 0 ? t("Mac이 빠름 ", "Mac early by ") : t("Mac이 늦음 ", "Mac late by ")) + value
    }
}
