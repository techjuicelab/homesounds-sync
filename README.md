# HomeSounds Sync 1.2.0

[한국어](#한국어) · [English](#english) · [Contributing](CONTRIBUTING.md) · [Releases](RELEASE.md) · [Privacy](SECURITY.md)

## 한국어

Mac과 HomePod에서 같은 곡을 틀었을 때 박자가 두 번 들리면, Mac 스피커마다 지연을 조절해 한 박자로 맞출 수 있습니다. 음악 감상용 macOS 앱입니다. 기준음과 마이크로 자동 보정하거나 귀로 비교해 맞춥니다.

![스피커 선택과 A/B 비교 화면. 기기와 신호는 예시입니다.](site/studio-ko.png)

### 처음 듣기

1. **음악 앱의 AirPlay 메뉴에서 이 Mac만 선택**하세요. HomePod은 아래 단계에서 연결합니다. 연결 가이드의 **출력 확인**은 Music의 선택을 읽으며 자동화 권한이 필요할 수 있습니다. 직접 메뉴를 확인해도 됩니다.
2. HomeSounds Sync에서 **AirPlay** 아래 HomePod과 **이 Mac** 아래 로컬 스피커를 켭니다. Mac의 내장 스피커와 USB 스피커는 별도 출력입니다. 페어링이 필요하면 [이 Mac의 OwnTone](http://127.0.0.1:3689/)에서 진행합니다.
3. **동기화 시작**을 누르고 처음 한 번 시스템 오디오 녹음 권한을 허용합니다. 음악을 재생하고 아래쪽 입력 미터와 전송 상태를 확인합니다. 앱은 Music의 로컬 원음을 잠시 음소거한 후 조절한 소리로 바꿉니다. 동기화를 중지하면 원래 출력으로 돌아갑니다.
4. 박수가 또렷한 노래를 고릅니다. **Mac이 먼저 들리면 +, 늦게 들리면 −**를 누릅니다. 빠른 설정으로 대략 맞추고, 눈금을 끌거나 1·5·10 ms 단위로 조절하세요. 큰 숫자를 누르면 0~20,000 ms를 직접 입력할 수 있습니다. 0으로 설정해도 출력 장치와 오디오 처리의 지연은 남습니다.
5. A를 기준으로 맞춘 다음 처음 B를 누르면 A 값이 복사됩니다. B를 바꾼 후 번갈아 비교하세요. 두 값과 마지막 선택은 스피커별로 저장됩니다. 기존 v0.2 로컬 지연값은 A에 유지됩니다.

⌘↩로 시작·중지하고 ⌘R로 기기를 새로고침합니다. 메뉴 막대의 파형 아이콘에서 믹서를 다시 열거나 선택한 로컬 출력을 ±5 ms 조절할 수 있습니다. 설정(⌘,)에서 언어와 신호 정보를 확인합니다.

### 자동 보정

Mac 출력 하나와 AirPlay 출력 하나를 선택하고 마이크를 듣는 위치에 두세요. 가능하면 곡을 재생하고 동기화를 시작해 실제 연결을 유지하세요. **자동 보정**에서 방식을 고르고 **측정 시작**을 누릅니다.

| 방식 | 시간 | 사용법 |
| --- | --- | --- |
| 기준음 보정 | 18~36초 | 음악을 잠시 멈추세요. 매회 세 쌍의 짧은 기준음으로 지연을 맞추고 다시 확인합니다. 작게 들리면 기준음 +6 dB를 선택하세요. |
| 음악 보정 | 30~60초 | 동기화 중에 곡을 계속 재생하세요. 15초마다 원곡을 Mac, AirPlay, 양쪽 순서로 내보내 마이크 신호와 비교합니다. |
| 빠른 측정 | 약 9초 | 음악을 잠시 멈추세요. 기준음 한 회로 0~4,000 ms를 추정해 추가 검증 없이 B에 적용합니다. |

반복 보정은 현재 지연에서 시작해 300~3,500 ms 안에서 최대 네 번 시험합니다. 두 측정이 가리키는 목표값이 8 ms 이내로 일치하고 마지막 잔차가 3 ms 이내일 때만 **실제로 시험한 지연**을 B에 저장하고 선택합니다. A는 유지합니다. 취소하거나 결과가 불확실하면 이전 설정으로 돌아갑니다. 이는 저장 기준이며 모든 청취 위치나 재연결 후의 오차를 보장하지 않습니다.

기준음은 재측정 때 두 소리를 250 ms 간격으로 분리하고 그 차이를 계산에서 뺍니다. 음악 모드는 미세 조정용이며 차이가 500 ms를 넘거나 잡음, 반복 구간, 마이크의 음성 분리 등으로 일치 여부가 불확실하면 기준음 보정을 권합니다. 마이크와 원곡 샘플은 이 Mac의 메모리에서만 분석합니다.

### 설치와 개발

[1.2.0 소스 ZIP](https://github.com/techjuicelab/homesounds-sync/archive/refs/tags/v1.2.0.zip)을 풀고 해당 폴더에서 실행합니다. 이번 릴리스는 소스로 배포하며 공증된 앱이나 자동 업데이트는 제공하지 않습니다. macOS 15 이상과 Swift 6가 포함된 Xcode 명령줄 도구가 필요합니다. OwnTone 설치에는 Homebrew와 Python 3도 필요합니다. **아래 명령 중 목적에 맞는 하나를 선택합니다.**

| 목적 | 명령 | 동작 |
| --- | --- | --- |
| 설치 없이 패키지 생성 | `./build.sh` | 현재 폴더에 HomeSoundsSync.app을 생성합니다. |
| 처음 설치 | `./setup.sh` | Homebrew 의존성, OwnTone 29.4, 로그인 서비스, 앱을 설치합니다. |
| v1 앱이 이미 있는 경우 | `./setup.sh --backend-only` | OwnTone만 설치하거나 갱신합니다. |
| 앱만 교체 | `./build.sh --install` | /Applications 또는 사용자 Applications에 앱을 설치합니다. |

앱 ZIP에는 OwnTone이 포함되지 않습니다. v0.2.0 ZIP은 이전 앱입니다. 앱 자동 업데이트는 OwnTone을 갱신하지 않습니다. 이전 설치에서 온 경우 송신기 설정은 `~/owntone_data/backup.*`에 백업되며 사용자 설정은 다시 확인해야 합니다. 이번 버전은 OwnTone의 기본 페어링 절차를 사용합니다.

### 소리가 나오지 않을 때

- **입력 미터가 움직이지 않으면** Music의 재생과 Mac 단독 출력, 시스템 설정의 오디오 녹음 권한을 확인하세요. 일시정지나 무음 구간에서도 미터가 멈출 수 있습니다.
- **AirPlay가 연결되지 않으면** 같은 네트워크에서 OwnTone이 실행 중인지, 페어링이 필요한지 확인하세요. 앱에서 선택하지 않은 출력이 OwnTone에 켜져 있으면 전송을 보류합니다. 외부 변경은 약 3초 간격으로 조회합니다. 전송 표시는 Mac의 파이프 쓰기 상태이며 실제 스피커 재생 시점은 측정하지 않습니다.
- **장치를 바꾸거나 긴 시간 뒤 어긋나면** 동기화를 중지했다가 다시 켜고 값을 조절하세요. 자동 보정은 한 번씩 측정하며 장시간의 기기별 시계 오차를 계속 추적하지 않습니다. 영상 통화처럼 지연 자체를 줄여야 하는 용도에는 적합하지 않습니다.

## English

HomeSounds Sync plays Apple Music through local Mac speakers and HomePod together. Measure the local delay with a microphone or tune by ear. AirPlay buffering adds latency to playback.

![HomeSounds Sync with example devices, A/B slots and signal levels](site/studio-en.png)

### First session

1. In Music’s AirPlay menu select **only this Mac**. The optional **Check selection** action in the connection guide reads Music’s selected outputs and may request Automation permission.
2. In HomeSounds Sync enable the HomePod and a local speaker. If pairing is required, use [OwnTone on this Mac](http://127.0.0.1:3689/).
3. Start sync and grant system audio recording permission. Play a song with a clear beat. The app temporarily mutes Music’s direct local output and plays delayed copies. Stop sync to restore normal playback.
4. Select a Mac speaker name. **Add delay if the Mac leads, subtract if it trails.** Use a preset, drag the ruler, nudge by 1, 5 or 10 ms, or click the number to enter 0–20,000 ms. Zero still includes hardware and processing latency.
5. The first switch to B copies A. Adjust B and switch between the two values to compare. The app remembers both values, the active slot, local volume and speaker selection. Existing v0.2 local delays become A.

Use Command-Return to toggle sync, Command-R to refresh and Command-comma for language and signal status. The menu bar offers quick access and 5 ms adjustments.

### Auto tune

Select one Mac and one AirPlay speaker. Place the default mic near your listening position. For best results play a song and start sync first, then keep the connection open. Choose **Auto tune** and a method, then click **Measure**.

| Method | Duration | Playback |
| --- | --- | --- |
| Test tones | 18–36 s | Pause Music. Three pairs of sweeps per round adjust and recheck delay. Enable Tones +6 dB for quiet rooms with weak signals. |
| Music | 30–60 s | Keep sync and music playing. Each 15-second round plays the Mac, AirPlay, then both, comparing the original song with the mic. |
| Quick | About 9 s | Pause Music. Estimate 0–4,000 ms in one sweep sequence and replace B without rechecking. |

The two iterative modes start from the current delay within 300–3,500 ms and run up to four rounds. Two valid target estimates must agree within 8 ms and the final measured residual must be within 3 ms. Only then does the tested delay replace and activate B. A stays unchanged. Cancellation or insufficient confidence restores the original settings. These thresholds do not guarantee alignment after reconnecting or moving the mic.

On repeat rounds the AirPlay sweep starts 250 ms later to separate nearly simultaneous arrivals. The estimator subtracts that offset. Music mode is for fine tuning within 500 ms. For weak or ambiguous matches, try Test tones. Repetition, noise and mic voice isolation can affect recognition. Audio analysis runs in memory on this Mac.

### Build and setup

Use macOS 15 or later and Xcode Command Line Tools with Swift 6. Homebrew and Python 3 are required to install the backend. Extract the [1.2.0 source ZIP](https://github.com/techjuicelab/homesounds-sync/archive/refs/tags/v1.2.0.zip) and run one command in the extracted folder. This source release does not include a notarized app or an automatic update.

| Goal | Command |
| --- | --- |
| Package in the checkout without installing | `./build.sh` |
| Install the app, dependencies and OwnTone login service | `./setup.sh` |
| Install or upgrade only OwnTone 29.4 | `./setup.sh --backend-only` |
| Install only the Mac app | `./build.sh --install` |

The app ZIP and Sparkle updates do not include OwnTone. The v0.2.0 download predates this interface. The installer backs up existing configuration under `~/owntone_data/backup.*`. Review custom settings after an upgrade. v1 uses upstream pairing, including PIN requests.

### Audio path and limits

Music → Core Audio process tap → shared delay buffer with a reader for each Mac output. A separate worker converts the captured signal to 48 kHz stereo PCM16 and writes it to OwnTone for AirPlay. Local-only playback needs no server. The input meter reports signal peaks. A sending indicator requires confirmed selection and recent pipe writes. The app checks for changes made by other controllers roughly every three seconds and withholds the feed if other outputs are detected.

If the meter stays still, check playback, macOS recording permission and Music’s output selection. If an AirPlay device is missing, check the local server, pairing and network. Device changes and long sessions can require retuning. Auto tune measures a single session and does not continuously compensate for clock drift. It is designed for music listening.

### Service removal

Quit the app, then unload the dedicated service and remove its login entry if you installed it.

```bash
launchctl bootout "gui/$(id -u)/com.techjuice.owntone"
rm -f "$HOME/Library/LaunchAgents/com.techjuice.owntone.plist"
```

Move the installed HomeSoundsSync.app to Trash. Review `~/owntone_data` and `~/.homesounds-build` before removing them. They may contain custom files and backups. Homebrew dependencies can be shared with other software.

### Verification and licensing

Run `bash Tests/run.sh` for synthetic audio, mocked routing, UI state and packaging checks. To render the SwiftUI fixtures without starting Music or the backend, create an output directory and pass it to `bash Tests/studio.sh`. See [CONTRIBUTING.md](CONTRIBUTING.md) and [RELEASE.md](RELEASE.md) for hardware and release checks.

[MIT](LICENSE) · TechJuiceLab. OwnTone runs separately under its own license.
