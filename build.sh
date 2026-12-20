#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")"

APP="HomeSoundsSync.app"
BIN="HomeSoundsSync"

# Sparkle — the auto-updater. Linked against at build time and embedded in the
# bundle. It is deliberately *not* a SwiftPM dependency: Sparkle has to ship as
# a real framework inside Contents/Frameworks, because its updater app, helper
# tool and XPC services must exist as bundles at install time. If it cannot be
# fetched (offline, say) the build still succeeds — the Swift sources guard the
# updater on `#if canImport(Sparkle)`, so the app simply ships without update
# checking.
SPARKLE_VERSION=2.9.5
SPARKLE_SHA256=015336b601493e05c237964954bff6191370003d94edefe663724c88840d73cc
# Only the signed archive is cached, never an extracted tree. ~/Library/Caches is
# ordinary user-writable space with no TCC protection — unlike the source repo,
# anything running as this user can write there without a consent prompt — and
# whatever comes out of it is re-signed with the release certificate and shipped.
# A tree cached between runs would therefore be a place to drop code that we then
# sign ourselves. Re-verifying costs 60ms and re-extracting 840ms.
SPARKLE_TARBALL="$HOME/Library/Caches/space.techjuicelab.sparkle/Sparkle-${SPARKLE_VERSION}.tar.xz"

SPARKLE_FRAMEWORKS=""
SPARKLE_TMP=""

sparkle_cleanup() {
  [ -n "$SPARKLE_TMP" ] && [ -d "$SPARKLE_TMP" ] && rm -rf "$SPARKLE_TMP"
  SPARKLE_TMP=""
}
trap sparkle_cleanup EXIT

sparkle_fetch() {
  # An explicit override wins, so release.sh can hand down a copy it has already
  # verified instead of every build re-doing the work.
  if [ -n "${SPARKLE_DIR:-}" ] && [ -d "$SPARKLE_DIR/Sparkle.framework" ]; then
    printf '%s\n' "$SPARKLE_DIR"
    return 0
  fi

  mkdir -p "$(dirname "$SPARKLE_TARBALL")"
  if [ ! -f "$SPARKLE_TARBALL" ]; then
    curl -fsSL -o "$SPARKLE_TARBALL" \
      "https://github.com/sparkle-project/Sparkle/releases/download/${SPARKLE_VERSION}/Sparkle-${SPARKLE_VERSION}.tar.xz" \
      || { rm -f "$SPARKLE_TARBALL"; return 1; }
  fi

  # Checked on every build, not once at download time. The pinned hash is the
  # trust anchor, so verifying a cached archive is exactly as strong as fetching
  # it again.
  local actual
  actual=$(shasum -a 256 "$SPARKLE_TARBALL" | awk '{print $1}')
  if [ "$actual" != "$SPARKLE_SHA256" ]; then
    echo "❌ Sparkle 아카이브 검증 실패 (기대 $SPARKLE_SHA256, 실제 $actual)" >&2
    rm -f "$SPARKLE_TARBALL"
    return 1
  fi

  local dir
  dir=$(mktemp -d "${TMPDIR:-/tmp}/sparkle-XXXXXX") || return 1
  if ! tar -xf "$SPARKLE_TARBALL" -C "$dir" || [ ! -d "$dir/Sparkle.framework" ]; then
    rm -rf "$dir"
    return 1
  fi
  printf '%s\n' "$dir"
}

if SPARKLE_SRC=$(sparkle_fetch); then
  SPARKLE_FRAMEWORKS="$SPARKLE_SRC"
  # `sparkle_fetch` runs in a command substitution, i.e. a subshell, so it cannot
  # record the temp directory for us — the caller does it. Ownership follows what
  # actually came back, not whether SPARKLE_DIR merely happens to be set: the
  # override is only taken when that directory really holds a Sparkle.framework,
  # and otherwise sparkle_fetch falls through and extracts a fresh tree that is
  # ours to delete. Testing the variable instead of the returned path leaks a
  # ~90MB tree on every build whenever SPARKLE_DIR points somewhere unusable.
  if [ "$SPARKLE_SRC" = "${SPARKLE_DIR:-}" ]; then
    echo "▶ Sparkle ${SPARKLE_VERSION} 준비됨 (SPARKLE_DIR 로 전달받음 — 검증은 넘겨준 쪽 책임)"
  else
    SPARKLE_TMP="$SPARKLE_SRC"
    echo "▶ Sparkle ${SPARKLE_VERSION} 준비됨 (아카이브 체크섬 검증 완료)"
  fi
else
  echo "▶ Sparkle 사용 불가 — 자동 업데이터 없이 빌드합니다"
fi

# SwiftPM drives both the compile and the link through swiftc, so the framework
# search path goes in with -Xswiftc (for `import Sparkle`) and the link/runtime
# search paths with -Xlinker.
SPARKLE_FLAGS=()
if [ -n "$SPARKLE_FRAMEWORKS" ]; then
  SPARKLE_FLAGS=(-Xswiftc -F -Xswiftc "$SPARKLE_FRAMEWORKS"
                 -Xlinker -F -Xlinker "$SPARKLE_FRAMEWORKS"
                 -Xlinker -framework -Xlinker Sparkle
                 -Xlinker -rpath -Xlinker @executable_path/../Frameworks)
fi

echo "▶ Swift 빌드 (release)…"
swift build -c release ${SPARKLE_FLAGS[@]+"${SPARKLE_FLAGS[@]}"}

echo "▶ .app 번들 구성…"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp ".build/release/$BIN" "$APP/Contents/MacOS/$BIN"
cp "Info.plist" "$APP/Contents/Info.plist"
if [ -f "AppIcon.icns" ]; then
  cp "AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
fi
if [ -n "$SPARKLE_FRAMEWORKS" ]; then
  mkdir -p "$APP/Contents/Frameworks"
  ditto "$SPARKLE_FRAMEWORKS/Sparkle.framework" "$APP/Contents/Frameworks/Sparkle.framework"
  echo "   Sparkle ${SPARKLE_VERSION} 임베드됨"
  # The extracted tree has served its purpose; nothing survives to be trusted by
  # the next build.
  sparkle_cleanup
fi

# 코드 서명 identity. 배포 빌드는 CODESIGN_IDENTITY 로 릴리스 인증서를 주입한다
# (RELEASE.md). 없으면 로컬 서명 인증서를 쓰고, 그것도 없으면 ad-hoc 으로 떨어진다.
# 명시된 인증서는 키체인 조회로 거르지 않는다 — 이름이든 해시든 그대로 codesign
# 에 넘겨서, 없으면 요란하게 실패하게 둔다. 조용히 ad-hoc 으로 떨어지면 서명되지
# 않은 빌드가 릴리스로 나가버린다.
SIGN_IDENTITY="${CODESIGN_IDENTITY:-}"
if [ -n "$SIGN_IDENTITY" ]; then
  echo "▶ 코드 서명: $SIGN_IDENTITY (배포 인증서)"
elif security find-identity -v -p codesigning 2>/dev/null | grep -Fq '"TechJuice Local Code Signing"'; then
  SIGN_IDENTITY="TechJuice Local Code Signing"
  echo "▶ 코드 서명: $SIGN_IDENTITY (업데이트 후에도 권한 유지)"
else
  SIGN_IDENTITY=-
  echo "▶ 코드 서명: ad-hoc (업데이트 후 권한 재승인이 필요할 수 있음)"
fi

# Hardened Runtime 과 보안 타임스탬프는 notarization 의 전제 조건이므로 Developer
# ID 서명일 때만 켠다(RELEASE.md 의 notarytool/stapler 절차가 여기에 기댄다).
# 로컬 자체 서명이나 ad-hoc 에는 팀 ID 가 없어서, Hardened Runtime 이 딸려오는
# 라이브러리 검증이 임베드한 Sparkle 을 로드 시점에 거부할 수 있다.
CODESIGN_OPTS=(--timestamp=none)
case "$SIGN_IDENTITY" in
  "Developer ID Application"*) CODESIGN_OPTS=(--options runtime --timestamp) ;;
esac

# 안쪽부터 서명한다. codesign 은 중첩 번들을 바깥 서명에 봉인하므로, Sparkle 의
# 업데이터 앱·헬퍼·XPC 서비스가 앱보다 먼저 우리 서명을 달고 있어야 한다.
# 순서가 뒤바뀌면 빌드와 설치는 멀쩡히 끝나고 업데이트를 적용하는 순간 실패한다.
if [ -d "$APP/Contents/Frameworks/Sparkle.framework" ]; then
  for nested in \
      "$APP/Contents/Frameworks/Sparkle.framework/Versions/B/XPCServices/Downloader.xpc" \
      "$APP/Contents/Frameworks/Sparkle.framework/Versions/B/XPCServices/Installer.xpc" \
      "$APP/Contents/Frameworks/Sparkle.framework/Versions/B/Updater.app" \
      "$APP/Contents/Frameworks/Sparkle.framework/Versions/B/Autoupdate"; do
    [ -e "$nested" ] || continue
    codesign --force --sign "$SIGN_IDENTITY" "${CODESIGN_OPTS[@]}" "$nested"
  done
  codesign --force --sign "$SIGN_IDENTITY" "${CODESIGN_OPTS[@]}" \
    "$APP/Contents/Frameworks/Sparkle.framework/Versions/B"
fi
codesign --force --sign "$SIGN_IDENTITY" "${CODESIGN_OPTS[@]}" \
  ${ENTITLEMENTS:+--entitlements "$ENTITLEMENTS"} "$APP"

# /Applications 에 설치하고 LaunchServices 에 등록한다. 관리자 계정이면 sudo 가
# 필요 없고, 잠긴 관리형 Mac 은 ~/Applications 로 물러난다. 위치 지정:
#   HOMESOUNDS_INSTALL_DIR=~/Applications ./build.sh
INSTALL_DIR="${HOMESOUNDS_INSTALL_DIR:-}"
if [ -z "$INSTALL_DIR" ]; then
  if [ -w /Applications ]; then
    INSTALL_DIR=/Applications
  else
    INSTALL_DIR="$HOME/Applications"
  fi
fi
INSTALL_DIR="${INSTALL_DIR%/}"
INSTALLED="$INSTALL_DIR/$APP"

mkdir -p "$INSTALL_DIR"
rm -rf "$INSTALLED"
ditto "$APP" "$INSTALLED"
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
[ -x "$LSREGISTER" ] && "$LSREGISTER" -f "$INSTALLED" || true

# 같은 번들 ID 의 사본이 두 곳에 있으면 open -a 와 TCC 신원이 모호해진다.
# 빌드 트리 사본과 다른 Applications 위치의 이전 설치본을 정리한다.
[ -x "$LSREGISTER" ] && "$LSREGISTER" -f -u "$PWD/$APP" || true
rm -rf "$APP"
for other in /Applications "$HOME/Applications"; do
  [ "$other" = "$INSTALL_DIR" ] && continue
  [ -e "$other/$APP" ] || continue
  [ -x "$LSREGISTER" ] && "$LSREGISTER" -f -u "$other/$APP" || true
  rm -rf "${other:?}/$APP"
  echo "   정리: 이전 설치본 제거 — $other/$APP"
done

echo "✅ 완료: $INSTALLED   (실행: open -a HomeSoundsSync)"
echo "   업데이트 피드: Info.plist 의 SUFeedURL (appcast.xml). 배포는 RELEASE.md 참고."
