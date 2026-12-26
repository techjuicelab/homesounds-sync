#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")"

INSTALL=0
case "$#" in
  0) ;;
  1) case "$1" in
       --install) INSTALL=1 ;;
       --help|-h) echo "Usage: ./build.sh [--install]"; exit 0 ;;
       *) echo "Usage: ./build.sh [--install]" >&2; exit 2 ;;
     esac ;;
  *) echo "Usage: ./build.sh [--install]" >&2; exit 2 ;;
esac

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

  # Offline builds only use a framework explicitly supplied by the caller.
  [ "${HSS_OFFLINE:-0}" != 1 ] || return 1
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

# Local packages are ad hoc by default. Only use a keychain identity when
# the caller has explicitly selected one. Developer ID needs Hardened Runtime
# and Apple Events permission for the optional Music route check.
SIGN_IDENTITY="${CODESIGN_IDENTITY:--}"
CODESIGN_OPTS=(--timestamp=none)
APP_OPTS=()
case "$SIGN_IDENTITY" in
  "Developer ID Application"*)
    CODESIGN_OPTS=(--options runtime --timestamp)
    ENTITLEMENTS="${ENTITLEMENTS:-Release.entitlements}"
    ;;
esac
if [ -n "${ENTITLEMENTS:-}" ]; then APP_OPTS=(--entitlements "$ENTITLEMENTS"); fi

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
  ${APP_OPTS[@]+"${APP_OPTS[@]}"} "$APP"
codesign --verify --strict --deep "$APP"

echo "패키지 생성 완료 — $PWD/$APP"
if [ "$INSTALL" -eq 0 ]; then exit 0; fi

# Installation is opt-in. Stage and verify the new bundle before touching
# the selected destination. Other installed copies are never removed.
INSTALL_DIR="${HOMESOUNDS_INSTALL_DIR:-}"
if [ -z "$INSTALL_DIR" ]; then
  if [ -w /Applications ]; then INSTALL_DIR=/Applications; else INSTALL_DIR="$HOME/Applications"; fi
fi
mkdir -p "$INSTALL_DIR"
INSTALL_DIR="$(cd "$INSTALL_DIR" && pwd -P)"
INSTALLED="$INSTALL_DIR/$APP"
if [ "$INSTALL_DIR" = "$(pwd -P)" ] || [ -L "$INSTALLED" ]; then
  echo "잘못된 설치 위치 — $INSTALLED" >&2
  exit 1
fi
if [ -e "$INSTALLED" ] && [ "$(plutil -extract CFBundleIdentifier raw "$INSTALLED/Contents/Info.plist")" != "com.techjuice.homesoundssync" ]; then
  echo "대상 앱의 번들 식별자가 다릅니다 — $INSTALLED" >&2
  exit 1
fi
STAGE="$(mktemp -d "$INSTALL_DIR/.homesounds-XXXXXX")"
ditto "$APP" "$STAGE/$APP"
codesign --verify --strict --deep "$STAGE/$APP"
if [ -e "$INSTALLED" ]; then mv "$INSTALLED" "$STAGE/previous.app"; fi
if ! mv "$STAGE/$APP" "$INSTALLED"; then
  if [ -e "$STAGE/previous.app" ]; then mv "$STAGE/previous.app" "$INSTALLED"; fi
  exit 1
fi
rm -rf "${STAGE:?}"
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
if [ -x "$LSREGISTER" ]; then "$LSREGISTER" -f "$INSTALLED"; fi
echo "설치 완료 — $INSTALLED"
