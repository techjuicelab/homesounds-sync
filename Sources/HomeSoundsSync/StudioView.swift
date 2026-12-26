import SwiftUI

extension Color {
    static let iris = Color(red: 0.42, green: 0.33, blue: 0.91)
    static let sea = Color(red: 0.06, green: 0.61, blue: 0.55)
    static let mintLight = Color(red: 0.53, green: 0.98, blue: 0.84)
}

extension View {
    func surface() -> some View {
        background(.background, in: RoundedRectangle(cornerRadius: 20))
            .overlay(RoundedRectangle(cornerRadius: 20).stroke(.primary.opacity(0.07)))
    }
}

struct StudioView: View {
    @Bindable var studio: Studio
    var checkUpdates: (() -> Void)? = nil
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = studio.language
        VStack(spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: "waveform").font(.system(size: 17, weight: .bold))
                    .foregroundStyle(.white).frame(width: 31, height: 31)
                    .background(LinearGradient(colors: [.iris, .indigo], startPoint: .topLeading, endPoint: .bottomTrailing),
                                in: RoundedRectangle(cornerRadius: 10))
                HStack(spacing: 0) { Text("HomeSounds").bold(); Text(" Sync").foregroundStyle(.secondary) }
                    .font(.system(size: 19, design: .rounded))
                Spacer()
                Button { studio.panel = .setup } label: {
                    Label(t("연결 가이드", "Connection guide"), systemImage: "questionmark.circle")
                }.buttonStyle(.plain)
                Divider().frame(height: 17)
                Button { studio.panel = .settings } label: {
                    Image(systemName: "gearshape").font(.system(size: 16))
                }.buttonStyle(.plain).help(t("설정", "Settings"))
                    .accessibilityLabel(t("설정", "Settings"))
            }
            .padding(.horizontal, 3)
            StatusDeck(studio: studio)
            if let issue = studio.issue {
                HStack {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text(issue).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button(t("자세히", "Details")) { studio.panel = .setup }
                    Button { studio.issue = nil } label: { Image(systemName: "xmark") }
                        .buttonStyle(.plain).accessibilityLabel(t("닫기", "Dismiss"))
                }.padding(.horizontal, 6)
            }
            HStack(alignment: .top, spacing: 16) {
                Speakers(studio: studio)
                    .frame(minWidth: 330, maxWidth: .infinity, maxHeight: .infinity).surface()
                Tuner(studio: studio)
                    .frame(minWidth: 400, maxWidth: .infinity, maxHeight: .infinity).surface()
            }
            HStack(spacing: 14) {
                Button { studio.openMusic() } label: {
                    Label("Apple Music", systemImage: "music.note")
                }.buttonStyle(.plain).help(t("음악 앱 열기", "Open Music"))
                SignalMeter(studio: studio)
                Spacer()
                Circle().fill(studio.air.online ? Color.sea : Color.secondary.opacity(0.6)).frame(width: 7, height: 7)
                Text(studio.air.online ? t("OwnTone 연결됨", "OwnTone online") : t("OwnTone 연결 안 됨", "OwnTone offline"))
                Divider().frame(height: 13)
                Text(t("변경 시 자동 저장", "Auto-save on"))
            }.font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary).padding(.horizontal, 4)
        }
        .padding(.horizontal, 23).padding(.top, 12).padding(.bottom, 18)
        .frame(minWidth: 820, minHeight: 626)
        .background((scheme == .dark ? Color(white: 0.09) : Color(red: 0.954, green: 0.958, blue: 0.981)).ignoresSafeArea())
        .tint(.iris)
        .sheet(item: $studio.panel) { panel in
            if panel == .calibration {
                CalibrationSheet(studio: studio)
            } else {
                Options(studio: studio, panel: panel, checkUpdates: checkUpdates)
            }
        }
    }
}

private struct SignalMeter: View {
    let studio: Studio
    var body: some View {
        let value = max(0, 1 + 20 * log10(max(0.0001, studio.peak)) / 60)
        HStack(spacing: 2) {
            ForEach(0..<24, id: \.self) { i in
                RoundedRectangle(cornerRadius: 1)
                    .fill(i < Int(24 * value) ? (i > 21 ? Color.orange : Color.sea) : Color.secondary.opacity(0.20))
                    .frame(width: 3, height: 11)
            }
        }.accessibilityElement(children: .ignore)
            .accessibilityLabel(studio.language("음악 입력 레벨", "Music input level"))
            .accessibilityValue(Text("\(Int(100 * value))%"))
    }
}

private struct StatusDeck: View {
    let studio: Studio
    var body: some View {
        let t = studio.language
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 7) {
                    Circle().fill(studio.hasSound ? Color.mintLight : Color.white.opacity(0.7)).frame(width: 7, height: 7)
                    Text("APPLE MUSIC").tracking(1.4).font(.system(size: 10, weight: .bold))
                }.foregroundStyle(Color.mintLight)
                Text(studio.stateTitle).font(.system(size: 27, weight: .bold, design: .rounded))
                Text(studio.subtitle).font(.system(size: 13)).foregroundStyle(.white.opacity(0.84))
            }
            Spacer()
            Button {
                if !studio.running && !studio.canStart { studio.panel = .setup } else { studio.toggle() }
            } label: {
                let open = !studio.running && !studio.musicOpen && studio.canStart
                let setup = !studio.running && !studio.canStart
                Label(studio.running ? t("동기화 중지", "Stop sync") :
                        setup ? t("설정 방법", "Get started") : open ? t("음악 앱 열기", "Open Music") : t("동기화 시작", "Start sync"),
                      systemImage: studio.running ? "stop.fill" : setup ? "book" : open ? "arrow.up.forward" : "play.fill")
                    .font(.system(size: 14, weight: .bold)).foregroundStyle(Color(white: 0.12))
                    .padding(.horizontal, 21).frame(height: 43)
                    .background(studio.running ? Color.white : Color.mintLight, in: Capsule())
                    .contentShape(Capsule())
            }.buttonStyle(.plain).keyboardShortcut(.return, modifiers: [.command])
                .accessibilityIdentifier("syncToggle")
        }
        .padding(.horizontal, 26).frame(height: 129)
        .foregroundStyle(.white)
        .background {
            ZStack {
                LinearGradient(colors: [Color(red: 0.095, green: 0.09, blue: 0.19),
                                        Color(red: 0.19, green: 0.14, blue: 0.43),
                                        Color(red: 0.13, green: 0.16, blue: 0.30)],
                               startPoint: .leading, endPoint: .trailing)
                WaveArt(level: studio.peak)
            }
        }.clipShape(RoundedRectangle(cornerRadius: 21))
    }
}

/// Decorative wave field. Only the separate segmented meter represents the peak reading.
private struct WaveArt: View {
    let level: Double
    var body: some View {
        Canvas { context, size in
            let w = size.width, h = size.height
            for line in 0..<38 {
                let t = Double(line) / 37
                var path = Path()
                path.move(to: CGPoint(x: w * 0.24, y: h * 1.20))
                path.addCurve(to: CGPoint(x: w * 0.61, y: h * (0.18 + t * 0.65 - level * 0.14)),
                              control1: CGPoint(x: w * 0.49, y: h * (1.26 - t * 0.84)),
                              control2: CGPoint(x: w * 0.48, y: h * (0.01 + t * 1.12)))
                path.addCurve(to: CGPoint(x: w * 1.1, y: h * (0.85 - t)),
                              control1: CGPoint(x: w * 0.76, y: h * (0.08 + t * 0.34)),
                              control2: CGPoint(x: w * 0.68, y: h * (1.85 - t * 2.05)))
                context.stroke(path, with: .linearGradient(
                    Gradient(colors: [.clear, .purple.opacity(0.42), Color(red: 0.57, green: 0.56, blue: 1).opacity(0.83), .mintLight.opacity(0.46)]),
                    startPoint: CGPoint(x: w * 0.39, y: 0), endPoint: CGPoint(x: w, y: 0)), lineWidth: 0.85)
            }
        }.accessibilityHidden(true)
    }
}

// Force the property wrapper on Command Line Tools SDKs without SwiftUI macro plugins.
typealias ViewState<Value> = SwiftUI.State<Value>
