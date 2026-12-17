#!/bin/bash
# NotepadPlus.app 을 만든다.
#   scripts/build-app.sh               → build/NotepadPlus.app (이 맥의 CPU용)
#   scripts/build-app.sh --universal   → 애플 실리콘 + 인텔 겸용 (배포용)
#   scripts/build-app.sh --install     → 만든 뒤 /Applications 에 설치
#   VERSION=1.2.0 scripts/build-app.sh → 앱 버전 지정 (기본: Info.plist 값)
set -euo pipefail
cd "$(dirname "$0")/.."

APP="build/NotepadPlus.app"
UNIVERSAL=0
INSTALL=0
for arg in "$@"; do
  case "$arg" in
    --universal) UNIVERSAL=1 ;;
    --install) INSTALL=1 ;;
    *) echo "알 수 없는 옵션: $arg" >&2; exit 1 ;;
  esac
done

echo "▶ 테스트"
TEST_FLAGS=()
PLUGINS="$(xcode-select -p)/usr/lib/swift/host/plugins/testing"
[ -d "$PLUGINS" ] && TEST_FLAGS=(-Xswiftc -plugin-path -Xswiftc "$PLUGINS")
TEST_LOG="$(swift test "${TEST_FLAGS[@]}" 2>&1)" || { echo "$TEST_LOG" | tail -30; echo "테스트 실패" >&2; exit 1; }
echo "$TEST_LOG" | grep -E "Test run" | sort -u || true

echo "▶ 릴리스 빌드"
swift build -c release
BIN="$(swift build -c release --show-bin-path)/NotepadPlus"

echo "▶ 앱 점검 (--selftest)"
"$BIN" --selftest | tail -1

if [ "$UNIVERSAL" = 1 ]; then
  echo "▶ 유니버설 빌드 (arm64 + x86_64)"
  mkdir -p build
  for arch in arm64 x86_64; do
    swift build -c release --triple "$arch-apple-macosx13.0" --scratch-path ".build/$arch" 2>&1 | tail -1
    cp "$(swift build -c release --triple "$arch-apple-macosx13.0" --scratch-path ".build/$arch" --show-bin-path)/NotepadPlus" "build/NotepadPlus-$arch"
  done
  lipo -create build/NotepadPlus-arm64 build/NotepadPlus-x86_64 -output build/NotepadPlus-universal
  BIN="build/NotepadPlus-universal"
  lipo -info "$BIN"
fi

echo "▶ 아이콘"
if [ ! -f build/AppIcon.icns ]; then
  mkdir -p build/AppIcon.iconset
  swift scripts/make-icon.swift build/icon-1024.png
  for s in 16 32 128 256 512; do
    sips -z $s $s build/icon-1024.png --out "build/AppIcon.iconset/icon_${s}x${s}.png" >/dev/null
    d=$((s * 2))
    sips -z $d $d build/icon-1024.png --out "build/AppIcon.iconset/icon_${s}x${s}@2x.png" >/dev/null
  done
  iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns
fi

echo "▶ 앱 번들"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/NotepadPlus"
cp Resources/Info.plist "$APP/Contents/Info.plist"
if [ -n "${VERSION:-}" ]; then
  plutil -replace CFBundleShortVersionString -string "$VERSION" "$APP/Contents/Info.plist"
  plutil -replace CFBundleVersion -string "$VERSION" "$APP/Contents/Info.plist"
fi
cp -R Resources/ko.lproj "$APP/Contents/Resources/"
cp build/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
codesign --force --sign - "$APP" >/dev/null
echo "   $APP ($(plutil -extract CFBundleShortVersionString raw "$APP/Contents/Info.plist"))"

if [ "$INSTALL" = 1 ]; then
  DEST="/Applications"
  [ -w "$DEST" ] || DEST="$HOME/Applications"
  mkdir -p "$DEST"
  osascript -e 'tell application id "local.notepadplus.editor" to quit' >/dev/null 2>&1 || true
  rm -rf "$DEST/NotepadPlus.app"
  cp -R "$APP" "$DEST/"
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$DEST/NotepadPlus.app" || true
  echo "▶ 설치 완료: $DEST/NotepadPlus.app"
fi
