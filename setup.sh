#!/bin/bash
# Explicit installer. Use ./build.sh to package the app without installing it.
set -euo pipefail

BACKEND_ONLY=0
case "$#" in
  0) ;;
  1) case "$1" in
       --backend-only) BACKEND_ONLY=1 ;;
       -h|--help) echo "Usage: ./setup.sh [--backend-only]"; exit 0 ;;
       *) echo "Usage: ./setup.sh [--backend-only]" >&2; exit 2 ;;
     esac ;;
  *) echo "Usage: ./setup.sh [--backend-only]" >&2; exit 2 ;;
esac

OWNTONE_VER="29.4"
LIBINOTIFY_VER="20240724"
# Pinned source checksums (supply-chain integrity). If you bump a version above,
# update the matching SHA256 (shasum -a 256 <file>).
OWNTONE_SHA256="124f22ede1ab6c5ee256feb4b3a75443e1c15e447829632befe309db2a3bed8c"
LIBINOTIFY_SHA256="5cc3fb7af407b17b7daa871cc98bb882716c4b5c296fadfb66bfe86c37cc599c"
DATA="$HOME/owntone_data"
PREFIX="$DATA/usr"
WORK="$HOME/.homesounds-build"
APP_SRC="$(cd "$(dirname "$0")" && pwd)"
LABEL="com.techjuice.owntone"

say() { printf "\n\033[1;36m▶ %s\033[0m\n" "$1"; }

# verify_sha256 <file> <expected-hex> — abort on mismatch (tamper / wrong version).
verify_sha256() {
  local got
  got="$(shasum -a 256 "$1" | awk '{print $1}')"
  if [ "$got" != "$2" ]; then
    echo "❌ 체크섬 불일치: $1"
    echo "   기대값: $2"
    echo "   실제값: $got"
    echo "   다운로드가 변조됐거나 버전이 바뀌었을 수 있어 설치를 중단합니다."
    exit 1
  fi
  echo "  ✓ 체크섬 확인: $(basename "$1")"
}

command -v brew >/dev/null || { echo "Homebrew가 필요합니다: https://brew.sh"; exit 1; }
command -v swift >/dev/null || { echo "Xcode Command Line Tools가 필요합니다: xcode-select --install"; exit 1; }

command -v python3 >/dev/null || { echo "Python 3가 필요합니다."; exit 1; }
BREW="$(brew --prefix)"
MACOSX_DEPLOYMENT_TARGET="$(sw_vers -productVersion)"
export MACOSX_DEPLOYMENT_TARGET

say "1/7  Homebrew 의존성 설치 (ffmpeg 등 — 시간이 걸릴 수 있습니다)"
brew install pkg-config gettext libunistring confuse libplist libwebsockets \
  libevent libgcrypt json-c protobuf-c libsodium gnutls openssl@3 ffmpeg sqlite

original_umask="$(umask)"
umask 077
mkdir -p "$PREFIX" "$WORK" "$DATA/media" "$DATA/etc" "$DATA/var/log" "$DATA/var/cache/owntone"
WORK="$(mktemp -d "$WORK/build.XXXXXX")"
trap 'rm -rf "${WORK:?}"' EXIT

say "2/7  libinotify-kqueue 빌드"
cd "$WORK"
curl -fsSL -o libinotify.tar.gz \
  "https://github.com/libinotify-kqueue/libinotify-kqueue/releases/download/${LIBINOTIFY_VER}/libinotify-${LIBINOTIFY_VER}.tar.gz"
verify_sha256 libinotify.tar.gz "$LIBINOTIFY_SHA256"
tar xf libinotify.tar.gz
cd "libinotify-${LIBINOTIFY_VER}"
./configure --prefix="$PREFIX" CFLAGS="-g -O2 -Wno-error" >/dev/null
make >/dev/null
make install >/dev/null

say "3/7  OwnTone ${OWNTONE_VER} 다운로드 및 빌드"
cd "$WORK"
curl -fsSL -o "owntone.tar.xz" \
  "https://github.com/owntone/owntone-server/releases/download/${OWNTONE_VER}/owntone-${OWNTONE_VER}.tar.xz"
verify_sha256 owntone.tar.xz "$OWNTONE_SHA256"
tar xf owntone.tar.xz
cd "owntone-${OWNTONE_VER}"
python3 "$APP_SRC/tools/prepare_owntone.py" "$PWD" "$DATA/media"
SQLITE="$(brew --prefix sqlite)"; OSSL="$(brew --prefix openssl@3)"; GTXT="$(brew --prefix gettext)"
export CFLAGS="-I$BREW/include -I$SQLITE/include -I$OSSL/include -I$GTXT/include -I$PREFIX/include"
export LDFLAGS="-L$BREW/lib -L$SQLITE/lib -L$OSSL/lib -L$GTXT/lib -L$PREFIX/lib"
export PKG_CONFIG_PATH="$BREW/lib/pkgconfig:$SQLITE/lib/pkgconfig:$OSSL/lib/pkgconfig:$PREFIX/lib/pkgconfig"
./configure --prefix="$PREFIX" --sysconfdir="$DATA/etc" --localstatedir="$DATA/var" \
  --without-avahi --disable-install_conf_file --disable-mpd --disable-spotify --disable-lastfm >/dev/null
make -j"$(sysctl -n hw.ncpu)" >/dev/null

say "4/7  설정 백업 및 OwnTone 설치"
CONF="$DATA/etc/owntone.conf"
PLIST="$HOME/Library/LaunchAgents/${LABEL}.plist"
DOMAIN="gui/$(id -u)"
SERVICE="$DOMAIN/$LABEL"
PIPE="$DATA/media/homesync.pipe"
if [ -L "$CONF" ] || [ -L "$PLIST" ]; then
  echo "심볼릭 링크로 연결된 설정 파일은 변경하지 않습니다." >&2
  exit 1
fi
if [ -L "$PIPE" ] || { [ -e "$PIPE" ] && [ ! -p "$PIPE" ]; }; then
  echo "기존 항목을 덮어쓸 수 없습니다 — $PIPE" >&2
  exit 1
fi
if [ -e "$CONF" ] || [ -e "$PLIST" ]; then
  BACKUP="$(mktemp -d "$DATA/backup.XXXXXX")"
  if [ -e "$CONF" ]; then cp -p "$CONF" "$BACKUP/"; fi
  if [ -e "$PLIST" ]; then cp -p "$PLIST" "$BACKUP/"; fi
  echo "기존 설정 백업 — $BACKUP"
fi
if launchctl print "$SERVICE" >/dev/null 2>&1; then
  launchctl bootout "$SERVICE"
fi
make install >/dev/null
install -m 600 homesounds.conf "$CONF"
cmp homesounds.conf "$CONF"

say "5/7  48 kHz 스테레오 전송 경로 준비"
if [ ! -p "$PIPE" ]; then mkfifo -m 600 "$PIPE"; fi
chmod 600 "$PIPE"

say "6/7  OwnTone 로그인 자동 실행 등록"
mkdir -p "$HOME/Library/LaunchAgents"
python3 - "$WORK/agent.plist" "$LABEL" "$DATA" "$BREW" "$CONF" <<'PY'
import plistlib
import sys

path, label, data, brew, conf = sys.argv[1:]
with open(path, 'wb') as out:
    plistlib.dump({
        'Label': label,
        'ProgramArguments': [data + '/usr/sbin/owntone', '-f', '-c', conf,
                             '--mdns-no-rsp', '--mdns-no-daap', '--mdns-no-cname', '--mdns-no-web'],
        'EnvironmentVariables': {'DYLD_FALLBACK_LIBRARY_PATH': data + '/usr/lib:' + brew + '/lib'},
        'RunAtLoad': True, 'KeepAlive': True,
        'StandardOutPath': data + '/var/log/owntone.out.log',
        'StandardErrorPath': data + '/var/log/owntone.err.log',
    }, out)
PY
plutil -lint "$WORK/agent.plist"
install -m 600 "$WORK/agent.plist" "$PLIST"
if ! launchctl bootstrap "$DOMAIN" "$PLIST"; then
  echo "OwnTone 등록 실패 — $PLIST" >&2
  exit 1
fi

# A successful bootstrap only means launchd accepted the job. Confirm that
# this exact process has started its loopback API and answers our requests.
ready=0
for ((attempt=0; attempt<25; attempt++)); do
  sleep 1
  pid="$(launchctl print "$SERVICE" | awk '/^[[:space:]]*pid = [0-9]+$/ && !pid {pid=$3} END {print pid}')" || continue
  [ -n "$pid" ] || continue
  listeners="$(lsof -nP -a -p "$pid" -iTCP -sTCP:LISTEN -Fn | grep '^n')" || continue
  if grep -Evq '^n127\.0\.0\.1:(3688|3689)$' <<<"$listeners"; then
    echo "예상하지 못한 수신 주소가 있어 OwnTone을 중지합니다." >&2
    break
  fi
  grep -Fxq 'n127.0.0.1:3689' <<<"$listeners" || continue
  if curl --noproxy '*' --max-time 2 -fsS http://127.0.0.1:3689/api/outputs 2>/dev/null |
    python3 -c 'import json,sys; sys.exit(0 if isinstance(json.load(sys.stdin).get("outputs"),list) else 1)' 2>/dev/null; then
    ready=1
    break
  fi
done
if [ "$ready" != 1 ]; then
  launchctl bootout "$SERVICE" || echo "자동 실행 중지 실패 — $SERVICE" >&2
  echo "OwnTone 연결 확인 실패 — $DATA/var/log/owntone.err.log" >&2
  exit 1
fi

if [ "$BACKEND_ONLY" = 0 ]; then
  umask "$original_umask"
  say "7/7  HomeSounds Sync 빌드 및 설치"
  "$APP_SRC/build.sh" --install
else
  say "7/7  OwnTone 준비 완료. 앱은 변경하지 않았습니다."
fi
echo "Apple Music에서는 이 Mac만 선택하고 HomeSounds Sync에서 스피커를 선택하세요."
echo "추가 인증이 필요한 경우 http://127.0.0.1:3689 에서 기기를 확인하세요."
