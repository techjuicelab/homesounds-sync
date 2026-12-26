import SwiftUI

struct Tuner: View {
    let studio: Studio
    var t: AppLanguage { studio.language }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text(t("싱크 조절", "Sync tuning")).font(.system(size: 18, weight: .bold))
                    Spacer()
                    if let d = studio.selectedDevice {
                        Button { studio.panel = .calibration } label: {
                            Label(t("자동 보정", "Auto tune"), systemImage: "mic")
                        }.controlSize(.small).buttonStyle(.borderedProminent)
                        Menu {
                            ForEach([0, 500, 1000, 1500, 1800, 2000, 2500], id: \.self) { n in
                                Button("\(n) ms") { studio.delay(Double(n), for: d.uid) }
                            }
                        } label: { Text(t("빠른 설정", "Presets")) }
                            .fixedSize().controlSize(.small)
                    }
                }
                if let d = studio.selectedDevice {
                    DelayEditor(studio: studio, device: d).id(d.uid)
                } else {
                    ContentUnavailableView(t("Mac 출력 없음", "No Mac output"), systemImage: "hifispeaker",
                        description: Text(t("스피커를 연결하면 지연을 설정할 수 있어요.", "Connect a speaker to adjust its delay.")))
                }
            }.padding(20)
        }
    }
}

private struct DelayEditor: View {
    let studio: Studio
    let device: AudioDevices.Device
    @ViewState private var editing = false
    @ViewState private var input = ""
    @ViewState private var invalid = false
    @FocusState private var focused: Bool
    var t: AppLanguage { studio.language }
    var uid: String { device.uid }
    var ms: Int { Int(studio.tuning.delay(uid).rounded()) }
    var slot: Tuning.Slot { studio.tuning.slot(uid) }

    var body: some View {
        VStack(spacing: 16) {
            HStack(spacing: 6) {
                Image(systemName: "hifispeaker.fill").foregroundStyle(Color.iris)
                Text(device.name).lineLimit(1).truncationMode(.middle).fontWeight(.semibold)
                Spacer()
                if !studio.tuning.enabled.contains(uid) {
                    Button(t("출력 켜기", "Enable")) { studio.choose(uid, on: true) }.controlSize(.small)
                } else {
                    Text(t("로컬 지연", "Local delay")).foregroundStyle(.secondary)
                }
            }.font(.system(size: 13))
            VStack(spacing: 4) {
                if editing {
                    HStack {
                        TextField("0–20000", text: $input).font(.system(size: 25, weight: .bold, design: .rounded))
                            .multilineTextAlignment(.center).frame(width: 137).focused($focused)
                            .onSubmit(commit).onExitCommand { editing = false }
                            .accessibilityLabel(t("지연 밀리초", "Delay in milliseconds"))
                        Text("ms")
                        Button(t("적용", "Apply"), action: commit)
                        Button(t("취소", "Cancel")) { editing = false }
                    }.frame(height: 62)
                    if invalid { Text(t("0~20000 사이의 정수를 입력하세요.", "Use a whole number from 0 to 20000.")).foregroundStyle(.red) }
                } else {
                    Button {
                        input = String(ms); invalid = false; editing = true
                        Task { @MainActor in focused = true }
                    } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 7) {
                            Text(String(ms)).font(.system(size: 54, weight: .bold, design: .rounded)).monospacedDigit()
                            Text("ms").font(.system(size: 19, weight: .semibold)).foregroundStyle(.secondary)
                            Image(systemName: "pencil").foregroundStyle(.secondary)
                        }.frame(height: 62)
                    }.buttonStyle(.plain).help(t("숫자 직접 입력", "Enter a value"))
                        .accessibilityLabel(t("지연 직접 입력", "Edit delay")).accessibilityValue("\(ms) ms")
                }
                Ruler(value: ms, t: t) { studio.delay(Double($0), for: uid) }.allowsHitTesting(!editing)
            }
            HStack(spacing: 6) {
                ForEach([-10, -5, -1, 1, 5, 10], id: \.self) { n in
                    Button { studio.delay(Double(ms + n), for: uid) } label: {
                        Text((n > 0 ? "+" : "−") + String(abs(n)))
                            .font(.system(size: 14, weight: .semibold, design: .rounded))
                            .frame(maxWidth: .infinity).frame(height: 33)
                            .background(Color.iris.opacity(0.10), in: RoundedRectangle(cornerRadius: 9))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).disabled(!(0...Tuning.maximum).contains(ms + n) || editing)
                        .accessibilityLabel("\(n > 0 ? "+" : "")\(n) ms")
                }
            }
            HStack {
                Text(t("A/B 비교", "A/B comparison")).fontWeight(.semibold)
                Spacer()
                let delta = Int(studio.tuning.delay(uid, at: .b).rounded()) - Int(studio.tuning.delay(uid, at: .a).rounded())
                Text(delta == 0 ? t("같은 지연값", "Matching delays") : "B  " + (delta > 0 ? "+" : "−") + String(abs(delta)) + " ms")
                    .foregroundStyle(.secondary).monospacedDigit()
            }.font(.system(size: 12))
            HStack(spacing: 10) {
                ForEach(Tuning.Slot.allCases, id: \.self) { s in
                    let selected = slot == s
                    Button { studio.slot(s, for: uid) } label: {
                        HStack {
                            Text(s.rawValue).fontWeight(.bold)
                                .frame(width: 21, height: 21).foregroundStyle(selected ? Color.white : .primary)
                                .background(selected ? Color.iris : Color.secondary.opacity(0.14), in: Circle())
                            Spacer()
                            Text(String(Int(studio.tuning.delay(uid, at: s).rounded())) + " ms")
                                .monospacedDigit().fontWeight(.medium)
                        }.padding(.horizontal, 12).frame(height: 42)
                            .background(selected ? Color.iris.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 11))
                            .overlay(RoundedRectangle(cornerRadius: 11).stroke(selected ? Color.iris : Color.secondary.opacity(0.25)))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).disabled(editing)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .help(t("A와 B를 번갈아 들어보세요.", "Switch between A and B to compare delays."))
                }
            }
            Divider()
            HStack(alignment: .top, spacing: 9) {
                Image(systemName: "ear").font(.system(size: 16)).foregroundStyle(Color.iris)
                VStack(alignment: .leading, spacing: 4) {
                    Text(t("Mac이 먼저 들리면 +, 늦게 들리면 −", "Mac sound early? Add delay. Late? Subtract.")).fontWeight(.semibold)
                    Text(t("눈금을 드래그해 조절하고 A와 B를 비교하세요.", "Drag the scale to adjust, then compare A and B."))
                        .foregroundStyle(.secondary)
                }.font(.system(size: 12.5)).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
        }
    }
    private func commit() {
        guard let number = Int(input), (0...Tuning.maximum).contains(number) else { invalid = true; return }
        studio.delay(Double(number), for: uid)
        editing = false
    }
}

private struct Ruler: View {
    let value: Int
    let t: AppLanguage
    let change: (Int) -> Void
    @ViewState private var origin: Int?
    var body: some View {
        GeometryReader { proxy in
            Canvas { context, size in
                let spacing = size.width / 200
                for i in stride(from: value / 5 * 5 - 105, through: value + 105, by: 5) where (0...Tuning.maximum).contains(i) {
                    let x = size.width / 2 + CGFloat(i - value) * spacing
                    let major = i.isMultiple(of: 50)
                    let h: CGFloat = major ? 23 : i.isMultiple(of: 10) ? 13 : 8
                    let line = CGRect(x: x - 0.7, y: 29 - h, width: 1.4, height: h)
                    context.fill(Path(roundedRect: line, cornerRadius: 0.7), with: .color(.secondary.opacity(major ? 0.8 : 0.44)))
                    if major {
                        context.draw(Text(String(i)).font(.system(size: 10, design: .monospaced)).foregroundColor(.secondary),
                                     at: CGPoint(x: x, y: 42))
                    }
                }
                context.fill(Path(roundedRect: CGRect(x: size.width/2 - 1.6, y: 0, width: 3.2, height: 32), cornerRadius: 2), with: .color(.iris))
            }
            .frame(height: 51)
            .mask(LinearGradient(colors: [.clear,.black,.black,.black,.black,.black,.clear], startPoint: .leading, endPoint: .trailing))
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 1).onChanged { event in
                let start = origin ?? value
                origin = start
                change(start - Int((event.translation.width * 200 / max(1, proxy.size.width)).rounded()))
            }.onEnded { _ in origin = nil })
        }.frame(height: 51)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(t("지연 눈금", "Delay scale")).accessibilityValue("\(value) ms")
        .accessibilityAdjustableAction { change(value + ($0 == .increment ? 1 : -1)) }
    }
}
