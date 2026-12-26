import SwiftUI

struct Options: View {
    let studio: Studio
    let panel: Studio.Panel
    let checkUpdates: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    var t: AppLanguage { studio.language }
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                Text(panel == .setup ? t("연결 가이드", "Connection guide") : t("설정", "Settings")).font(.title2.bold())
                Spacer()
                Button(t("완료", "Done")) { dismiss() }.keyboardShortcut(.defaultAction)
            }
            if panel == .setup { setup } else { settings }
        }.padding(26).frame(width: 520)
    }
    private var setup: some View {
        VStack(alignment: .leading, spacing: 17) {
            step("1", t("음악 앱에서 이 Mac만 선택", "Select only this Mac in Music"),
                 t("AirPlay 메뉴에서 HomePod 선택을 해제하세요. 출력 확인은 자동화 권한을 요청할 수 있습니다.",
                   "Deselect HomePod in Music’s AirPlay menu. Checking the selection may request Automation permission."))
            HStack {
                Button(t("음악 앱 열기", "Open Music")) { studio.openMusic() }
                Button(t("출력 확인", "Check selection")) { studio.checkMusicSelection() }
                Text(routeHint).foregroundStyle(studio.route == .computer ? Color.sea : .secondary).font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            }.padding(.leading, 35)
            Divider()
            step("2", t("거실 스피커 연결", "Connect AirPlay speakers"),
                 t("OwnTone 29.4에서 페어링하고 왼쪽 목록에서 스피커를 켜세요. 로컬 출력만 쓸 때는 이 단계를 건너뛰세요.",
                   "Pair in OwnTone 29.4, then enable the speaker in the list. Skip this step for local outputs only."))
            HStack {
                if studio.air.online {
                    Link(t("OwnTone 열기", "Open OwnTone"), destination: URL(string: "http://127.0.0.1:3689/")!)
                } else {
                    Link(t("설정 안내 보기", "Setup instructions"), destination: URL(string: "https://github.com/techjuicelab/homesounds-sync#readme")!)
                }
                Button(t("다시 검색", "Refresh")) { studio.refresh() }
            }.padding(.leading, 35)
            if let message = studio.air.errorMessage {
                Text(message).font(.callout).foregroundStyle(.secondary).padding(.leading, 35).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            step("3", t("Mac 스피커 선택 후 동기화 시작", "Enable a Mac speaker and start sync"),
                 t("처음에는 시스템 오디오 녹음 권한이 필요합니다. 박자가 뚜렷한 곡을 틀고 Mac 소리가 먼저 들리면 지연을 늘리세요. 실제 시간차는 귀로 맞춥니다.",
                   "Allow system audio recording on first use. Play a track with a clear beat. If the Mac leads, add delay. Tune by ear."))
        }
    }
    private func step(_ number: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 11) {
            Text(number).fontWeight(.bold).frame(width: 24, height: 24)
                .foregroundStyle(Color.iris).background(Color.iris.opacity(0.12), in: Circle())
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.headline)
                Text(detail).foregroundStyle(.secondary).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
    private var routeHint: String {
        switch studio.route {
        case .unknown: return t("메뉴에서 직접 확인할 수도 있습니다.", "Or check in Music manually.")
        case .computer: return t("Mac 단독 출력 확인", "Mac only")
        case .other: return t("다른 출력을 해제한 뒤 다시 확인하세요.", "Deselect other outputs and recheck.")
        case .unavailable: return t("음악 앱을 먼저 여세요.", "Open Music first.")
        case .denied: return t("확인할 수 없습니다. 메뉴에서 직접 확인하세요.", "Check the AirPlay menu manually.")
        }
    }
    private var settings: some View {
        VStack(alignment: .leading, spacing: 17) {
            Picker(t("언어", "Language"), selection: Binding(get: { studio.language }, set: { studio.language = $0 })) {
                Text("한국어").tag(AppLanguage.ko)
                Text("English").tag(AppLanguage.en)
            }.pickerStyle(.segmented)
            Divider()
            Text(t("신호 상태", "Signal status")).font(.headline)
            LabeledContent("Apple Music", value: studio.musicOpen ? t("실행 중", "Running") : t("실행 안 됨", "Closed"))
            LabeledContent(t("입력", "Capture"), value: studio.sampleRate > 0 ? "\(studio.sampleRate) Hz" : "—")
            LabeledContent(t("로컬 출력 수", "Active local outputs"), value: String(studio.active.count))
            LabeledContent("OwnTone", value: studio.air.online ? t("연결됨", "Online") : t("연결 안 됨", "Offline"))
            LabeledContent(t("전송 경로", "Audio pipe"), value: studio.streaming ? "48 kHz · PCM 16" : "—")
            Text(t("전송 상태는 Mac에서 확인한 정보입니다. 스피커에서 소리가 나는 시점은 측정하지 않습니다.",
                   "Status reflects the Mac’s audio path. It does not measure sound reaching the listener."))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Divider()
            HStack {
                Text("HomeSounds Sync 1.0.0").fontWeight(.medium)
                Spacer()
                if let checkUpdates {
                    Button(t("업데이트 확인", "Check for updates")) { dismiss(); checkUpdates() }
                }
                Link("GitHub", destination: URL(string: "https://github.com/techjuicelab/homesounds-sync")!)
            }
        }
    }
}
