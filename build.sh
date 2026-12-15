#!/bin/bash
# Builds Volume Boost without Xcode — only Apple's Command Line Tools are needed.
#
#   bash build.sh            build, install to Applications and launch
#   bash build.sh --package  build for Apple Silicon and Intel and pack it
#                            into dist/ for GitHub Releases
set -euo pipefail
cd "$(dirname "$0")"

# Messages follow the same rule as the app: Russian if it comes before
# English in the macOS language list, otherwise English.
FIRST_LANG=$(defaults read -g AppleLanguages 2>/dev/null | tr -d ' ",()' | grep -E '^(ru|en)' | head -n 1 || true)
case "$FIRST_LANG" in ru*) RU=1 ;; *) RU=0 ;; esac
say() { if [ "$RU" = 1 ]; then echo "$2"; else echo "$1"; fi; }

usage() {
  if [ "$RU" = 1 ]; then
    cat <<'EOF'
  bash build.sh            собрать, установить в «Программы» и запустить
  bash build.sh --package  собрать версию для Apple Silicon и Intel
                           и упаковать её в dist/ (без нотаризации)
  bash build.sh --release  то же, но подписать Developer ID и нотаризовать
                           у Apple: этот zip открывается на любом Mac
EOF
  else
    cat <<'EOF'
  bash build.sh            build, install to Applications and launch
  bash build.sh --package  build for Apple Silicon and Intel and pack it
                           into dist/ (not notarized)
  bash build.sh --release  the same, signed with Developer ID and notarized
                           by Apple: this zip opens on any Mac
EOF
  fi
}

MODE="install"
case "${1:-}" in
  "") ;;
  --package) MODE="package" ;;
  --release) MODE="release" ;;
  -h|--help) usage; exit 0 ;;
  *)
    say "Unknown option: $1" "Неизвестный параметр: $1"
    usage
    exit 1
    ;;
esac

if ! xcrun --find swiftc >/dev/null 2>&1; then
  say "Apple's developer tools (Command Line Tools) are required." \
      "Нужны инструменты разработчика Apple (Command Line Tools)."
  say "An installer window will open. When it finishes, run this command again." \
      "Сейчас откроется окно установки. Когда установка закончится, запустите эту команду ещё раз."
  xcode-select --install || true
  exit 1
fi

MIN_MACOS="14.4"
BUNDLE_ID="local.volumeboost.app"
APP="build/Volume Boost.app"
BIN="$APP/Contents/MacOS/VolumeBoost"

rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

compile() { # $1 — architecture (arm64 or x86_64), $2 — output path
  xcrun swiftc -O -swift-version 5 -parse-as-library \
    -module-name VolumeBoost \
    -target "$1-apple-macos$MIN_MACOS" \
    Sources/*.swift -o "$2"
}

# Release: the "Developer ID Application" certificate and the notarization
# login saved in the keychain under this name (see CONTRIBUTING / README)
NOTARY_PROFILE="${NOTARY_PROFILE:-redz-tech-notary}"
if [ "$MODE" = "release" ]; then
  DEVELOPER_ID=$(security find-identity -v -p codesigning 2>/dev/null \
    | awk '/"Developer ID Application/ { print $2; exit }')
  if [ -z "$DEVELOPER_ID" ]; then
    say "No “Developer ID Application” certificate in the keychain." \
        "В связке ключей нет сертификата «Developer ID Application»."
    say "Create it in Xcode → Settings → Apple Accounts → Manage Certificates → + ." \
        "Создайте его: Xcode → Settings → Apple Accounts → Manage Certificates → + ."
    exit 1
  fi
  if ! xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" >/dev/null 2>&1; then
    say "No notarization login saved as “$NOTARY_PROFILE”. Save it once with:" \
        "Не сохранён вход для нотаризации «$NOTARY_PROFILE». Сохраните его один раз командой:"
    echo "  xcrun notarytool store-credentials $NOTARY_PROFILE --apple-id <Apple ID> --team-id <Team ID>"
    exit 1
  fi
fi

if [ "$MODE" != "install" ]; then
  say "Building Volume Boost for Apple Silicon and Intel…" \
      "Собираю Volume Boost для Apple Silicon и Intel…"
  compile arm64 build/VolumeBoost-arm64
  compile x86_64 build/VolumeBoost-x86_64
  lipo -create build/VolumeBoost-arm64 build/VolumeBoost-x86_64 -output "$BIN"
else
  say "Building Volume Boost…" "Собираю Volume Boost…"
  compile "$(uname -m)" "$BIN"
fi

cp -X Info.plist "$APP/Contents/Info.plist"
cp -RX Resources/. "$APP/Contents/Resources/"
find "$APP" -name .DS_Store -delete
# Some attributes (e.g. com.apple.provenance) are protected and can't be
# removed; that's fine — codesign only objects to Finder info and resource forks
xattr -cr "$APP" 2>/dev/null || true
# macOS ties privacy permissions to the app's signature. An ad-hoc signature
# changes with every build, so permissions would have to be granted again
# after each rebuild. A certificate keeps the signature stable: "Developer ID
# Application" first, the one releases are signed with, so a local build and
# a release share their permissions; else "Apple Development". SIGN_IDENTITY
# overrides the choice.
SIGN_IDENTITY="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning 2>/dev/null \
  | awk '/"Developer ID Application/ { print $2; exit }')}"
SIGN_IDENTITY="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning 2>/dev/null \
  | awk '/"Apple Development/ { print $2; exit }')}"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
SIGN_OPTIONS=()
if [ "$MODE" = "release" ]; then
  # Notarization needs Developer ID, the hardened runtime and a secure timestamp
  SIGN_IDENTITY="$DEVELOPER_ID"
  # The hardened runtime blocks audio input unless the app declares it;
  # Volume Boost reads system audio through a Core Audio tap
  SIGN_OPTIONS=(--options runtime --timestamp --entitlements VolumeBoost.entitlements)
fi
if ! SIGN_LOG=$(codesign --force --sign "$SIGN_IDENTITY" ${SIGN_OPTIONS[@]+"${SIGN_OPTIONS[@]}"} \
                  --identifier "$BUNDLE_ID" "$APP" 2>&1); then
  echo "$SIGN_LOG"
  say "Couldn't sign the app." "Не удалось подписать приложение."
  exit 1
fi

if [ "$MODE" != "install" ]; then
  VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Info.plist)
  ZIP="dist/VolumeBoost-$VERSION.zip"
  mkdir -p dist
  rm -f "$ZIP"
  ditto -c -k --keepParent "$APP" "$ZIP"

  if [ "$MODE" = "release" ]; then
    say "Sending to Apple for notarization (usually a few minutes)…" \
        "Отправляю в Apple на нотаризацию (обычно несколько минут)…"
    xcrun notarytool submit "$ZIP" --keychain-profile "$NOTARY_PROFILE" --wait > build/notary.log 2>&1 || true
    if ! grep -q "status: Accepted" build/notary.log; then
      cat build/notary.log
      ID=$(awk '/^  id:/ { print $2; exit }' build/notary.log)
      say "Apple didn't accept it. Details:" "Apple не приняла сборку. Подробности:"
      [ -n "$ID" ] && xcrun notarytool log "$ID" --keychain-profile "$NOTARY_PROFILE"
      exit 1
    fi
    # Attach the notarization ticket to the app, so it opens even offline
    xcrun stapler staple "$APP" >/dev/null
    xcrun stapler validate "$APP" >/dev/null
    rm -f "$ZIP"
    ditto -c -k --keepParent "$APP" "$ZIP"
    spctl --assess --type execute "$APP" 2>/dev/null \
      || { say "Gatekeeper rejects the app." "Gatekeeper не принимает приложение."; exit 1; }
  fi

  say "Done: $ZIP" "Готово: $ZIP"
  exit 0
fi

# Quit the old version if it is running, otherwise `open` would bring it back
if pgrep -x VolumeBoost >/dev/null; then
  say "Closing the running Volume Boost…" "Закрываю запущенный Volume Boost…"
  pkill -x VolumeBoost || true
  for _ in $(seq 1 25); do
    pgrep -x VolumeBoost >/dev/null || break
    sleep 0.2
  done
fi

if [ -w /Applications ]; then
  DEST="/Applications/Volume Boost.app"
else
  mkdir -p "$HOME/Applications"
  DEST="$HOME/Applications/Volume Boost.app"
fi
rm -rf "$DEST"
ditto "$APP" "$DEST"

say "Done: $DEST" "Готово: $DEST"
open "$DEST"
