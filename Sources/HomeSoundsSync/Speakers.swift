import SwiftUI

struct Speakers: View {
    let studio: Studio
    var t: AppLanguage { studio.language }
    @ViewState private var refreshing = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(t("출력 스피커", "Speakers")).font(.system(size: 18, weight: .bold))
                Spacer()
                Button {
                    refreshing = true
                    studio.refresh()
                    Task { try? await Task.sleep(for: .milliseconds(700)); refreshing = false }
                } label: {
                    Image(systemName: "arrow.clockwise").rotationEffect(.degrees(refreshing ? 360 : 0))
                        .animation(.easeInOut(duration: refreshing ? 0.55 : 0), value: refreshing)
                        .frame(width: 25, height: 25)
                }.buttonStyle(.plain).disabled(refreshing).keyboardShortcut("r")
                    .help(t("기기 새로고침", "Refresh speakers"))
                    .accessibilityLabel(t("기기 새로고침", "Refresh speakers"))
            }.padding(.horizontal, 20).padding(.top, 17).padding(.bottom, 9)
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    groupLabel("AirPlay", detail: t("시간 기준", "Reference"))
                    ForEach(studio.air.outputs) { speaker in airRow(speaker) }
                    if let problem = studio.air.errorMessage {
                        notice(problem)
                    } else if studio.air.outputs.isEmpty {
                        notice(studio.air.online ? t("연결 가능한 기기가 없습니다.", "No speakers discovered.") :
                                t("OwnTone 연결 확인 중…", "Checking OwnTone…"))
                    } else if studio.running && !studio.air.activeIDs.isEmpty && !studio.streaming {
                        notice(t("전송 신호를 기다리는 중입니다.", "Waiting for audio at the pipe."))
                    }
                    groupLabel(t("이 Mac", "This Mac"), detail: t("이름을 눌러 지연 조절", "Select a name to tune"))
                        .padding(.top, 9)
                    ForEach(studio.devices, id: \.uid) { device in macRow(device) }
                    if studio.devices.isEmpty { notice(t("연결된 출력이 없습니다.", "No connected local outputs.")) }
                }.padding(.horizontal, 14).padding(.bottom, 16)
            }
        }
    }
    private func groupLabel(_ title: String, detail: String) -> some View {
        HStack {
            Text(title).fontWeight(.semibold)
            Spacer()
            Text(detail).font(.system(size: 11))
        }.foregroundStyle(.secondary).padding(.horizontal, 7).padding(.vertical, 4)
    }
    private func notice(_ text: String) -> some View {
        Button { studio.panel = .setup } label: {
            HStack {
                Image(systemName: "info.circle")
                Text(text).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Image(systemName: "chevron.right")
            }.font(.system(size: 12)).padding(11)
                .background(.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
        }.buttonStyle(.plain)
    }
    private func airRow(_ output: OwnToneClient.Output) -> some View {
        let isOn = studio.air.desired.contains(output.id)
        let active = studio.air.activeIDs.contains(output.id) && studio.streaming
        let kind = MusicRoute.kind(for: output.id)
        let symbol = switch kind {
        case .homePod: "homepod.fill"
        case .appleTV: "appletv"
        case .tv: "tv"
        case nil: "airplayaudio"
        }
        let status = output.needsAuth ? t("페어링 필요", "Pairing required") :
            active ? t("전송 중", "Sending") : nil
        let detail = [kind?.rawValue ?? output.type, status].compactMap { $0 }.joined(separator: " · ")
        return SpeakerCell(name: output.name, symbol: symbol,
            detail: detail, accent: .sea, focused: false, live: active,
            enabled: Binding(get: { isOn }, set: { studio.chooseRemote(output.id, on: $0) }),
            gain: Binding(get: { Double(studio.air.volume(for: output.id)) },
                          set: { studio.air.setVolume(output.id, volume: Int($0)) }),
            maximum: 100, t: t, action: nil)
    }
    private func macRow(_ device: AudioDevices.Device) -> some View {
        let id = device.uid
        let current = studio.defaultID == device.id
        let label = current ? t("기본 출력", "Default") : t("로컬", "Local")
        let icon = device.name.contains("Mac") ? "macstudio" : "hifispeaker.fill"
        return SpeakerCell(name: device.name, symbol: icon,
            detail: label + "  ·  " + String(Int(studio.tuning.delay(id).rounded())) + " ms",
            accent: .iris, focused: studio.focus == id, live: studio.active.contains(id),
            enabled: Binding(get: { studio.tuning.enabled.contains(id) }, set: { studio.choose(id, on: $0) }),
            gain: Binding(get: { studio.tuning.gain(id) }, set: { studio.volume($0, for: id) }),
            maximum: 150, t: t, action: { studio.focus = id })
    }
}

private struct SpeakerCell: View {
    let name: String
    let symbol: String
    let detail: String
    let accent: Color
    let focused: Bool
    let live: Bool
    @Binding var enabled: Bool
    @Binding var gain: Double
    let maximum: Double
    let t: AppLanguage
    let action: (() -> Void)?

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 10) {
                if let action {
                    Button(action: action) { identity }.buttonStyle(.plain)
                        .help(t("지연 조절", "Tune delay") + " · " + name)
                } else { identity }
                Toggle(name, isOn: $enabled).labelsHidden().toggleStyle(RouteSwitch(accent: accent))
                    .tint(accent).accessibilityLabel(name).accessibilityIdentifier("speaker-" + name)
            }
            if enabled {
                HStack(spacing: 8) {
                    Image(systemName: gain == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill").font(.system(size: 11))
                    VolumeFader(gain: $gain, maximum: maximum, accent: accent)
                        .accessibilityLabel(name + t(" 음량", " volume"))
                    Text("\(Int(gain))%").monospacedDigit().frame(width: 39, alignment: .trailing)
                }.font(.system(size: 12)).foregroundStyle(.secondary).padding(.leading, 44)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(focused ? accent.opacity(0.085) : Color.secondary.opacity(0.045),
                    in: RoundedRectangle(cornerRadius: 13))
        .overlay(RoundedRectangle(cornerRadius: 13).stroke(focused ? accent.opacity(0.48) : .clear))
    }
    private var identity: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 17, weight: .medium))
                .frame(width: 34, height: 34).foregroundStyle(enabled || focused ? accent : .secondary)
                .background(accent.opacity(enabled || focused ? 0.13 : 0.04), in: RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 3) {
                Text(name).font(.system(size: 14, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                HStack(spacing: 5) {
                    if live { Circle().fill(Color.sea).frame(width: 6, height: 6) }
                    Text(detail).font(.system(size: 11.5)).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }.contentShape(Rectangle())
    }
}

private struct RouteSwitch: ToggleStyle {
    let accent: Color
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            Capsule().fill(configuration.isOn ? accent : Color.secondary.opacity(0.25))
                .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                    Circle().fill(.white).padding(2.5).shadow(color: .black.opacity(0.14), radius: 1, y: 1)
                }
                .frame(width: 36, height: 21).padding(.vertical, 3).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.switch) }
    }
}

private struct VolumeFader: View {
    @Binding var gain: Double
    let maximum: Double
    let accent: Color
    var body: some View {
        GeometryReader { proxy in
            let track = max(1, proxy.size.width - 12)
            let position = gain / maximum * track
            ZStack(alignment: .leading) {
                Capsule().fill(.secondary.opacity(0.16)).frame(height: 4)
                Capsule().fill(accent).frame(width: position + 6, height: 4)
                if maximum > 100 {
                    Rectangle().fill(.primary.opacity(0.45)).frame(width: 1, height: 8).offset(x: track * 100 / maximum + 6)
                }
                Circle().fill(.white).overlay(Circle().stroke(accent, lineWidth: 2))
                    .frame(width: 11, height: 11).offset(x: position)
            }
            .frame(height: 20).contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { event in
                gain = min(maximum, max(0, ((event.location.x - 6) / track * maximum).rounded()))
            })
        }
        .frame(height: 20)
        .focusable()
        .onMoveCommand { direction in
            if direction == .right || direction == .up { gain = min(maximum, gain + 1) }
            if direction == .left || direction == .down { gain = max(0, gain - 1) }
        }
        .accessibilityRepresentation { Slider(value: $gain, in: 0...maximum, step: 1) }
        .accessibilityValue(Text("\(Int(gain))%"))
    }
}
