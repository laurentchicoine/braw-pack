#!/usr/bin/env bash
# Native builds only; the Actions matrix supplies Apple Silicon and Intel Macs.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"
[ "$(uname -s)" = Darwin ] || { echo 'Mac packaging requires macOS (use GitHub Actions)' >&2; exit 2; }
ARCH="${1:-$(go env GOARCH)}"
case "$ARCH" in
  arm64) NATIVE=arm64 ;;
  amd64) NATIVE=x86_64 ;;
  *) echo "unsupported architecture: $ARCH" >&2; exit 2 ;;
esac
[ "$(uname -m)" = "$NATIVE" ] || { echo 'use a native runner for this architecture' >&2; exit 2; }
export GOOS=darwin GOARCH="$ARCH" MACOSX_DEPLOYMENT_TARGET=12.0
export CGO_CFLAGS="${CGO_CFLAGS:-} -mmacosx-version-min=12.0"
export CGO_LDFLAGS="${CGO_LDFLAGS:-} -mmacosx-version-min=12.0"
export GOFLAGS=-buildvcs=false
VERSION="$(sed -n 's/^const Version = "\(.*\)"$/\1/p' internal/core/archive.go)"
NAME="braw-pack-$VERSION-macos-$ARCH"
STAGE="$ROOT/dist/$NAME"
APP="$STAGE/braw-pack.app"
FFDIR="$ROOT/build/ffmpeg/dist/macos-$ARCH"
[ -f "$FFDIR/ffmpeg" ] || { echo "build ffmpeg first: ARCH=$ARCH bash build/ffmpeg/build.sh macos" >&2; exit 1; }
# All outputs are inside this target's fixed dist directory; no caller-controlled deletion.
rm -rf "$STAGE"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
CGO_ENABLED=0 go build -trimpath -ldflags '-s -w' -o "$STAGE/braw-pack" ./cmd/braw-pack
CGO_ENABLED=1 go build -trimpath -tags desktop,production -ldflags '-s -w' \
  -o "$APP/Contents/MacOS/braw-pack-gui" ./cmd/braw-pack-gui
cp "$FFDIR/ffmpeg" "$APP/Contents/MacOS/ffmpeg"
# A separate copy serves the portable CLI; moving the app never breaks its helper lookup.
cp "$FFDIR/ffmpeg" "$STAGE/ffmpeg"
sed "s/@VERSION@/$VERSION/g" build/macos/Info.plist.in > "$APP/Contents/Info.plist"
plutil -lint "$APP/Contents/Info.plist"
ICONSET="$ROOT/dist/macos-$ARCH.iconset"
mkdir -p "$ICONSET"
for SIZE in 16 32 128 256 512; do
  sips -z "$SIZE" "$SIZE" cmd/braw-pack-gui/icon/icon.png --out "$ICONSET/icon_${SIZE}x${SIZE}.png" >/dev/null
  DOUBLE=$((SIZE * 2))
  sips -z "$DOUBLE" "$DOUBLE" cmd/braw-pack-gui/icon/icon.png --out "$ICONSET/icon_${SIZE}x${SIZE}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
cp README.md LICENSE THIRD_PARTY_NOTICES.txt "$STAGE/"
cp -R LICENSES docs "$STAGE/"
cp "$FFDIR/BUILD-INFO.txt" "$STAGE/ffmpeg-BUILD-INFO.txt"
cp LICENSES/GPL-2.0.txt "$STAGE/ffmpeg-COPYING.txt"
cp README.md LICENSE THIRD_PARTY_NOTICES.txt "$APP/Contents/Resources/"
cp -R LICENSES "$APP/Contents/Resources/"
cp "$STAGE/ffmpeg-BUILD-INFO.txt" "$STAGE/ffmpeg-COPYING.txt" "$APP/Contents/Resources/"
chmod +x "$STAGE/braw-pack" "$STAGE/ffmpeg" "$APP/Contents/MacOS/"*
# MACOS_SIGN_IDENTITY (a Developer ID Application identity in the keychain search list) signs for
# distribution; APPLE_API_KEY_PATH, APPLE_API_KEY_ID and APPLE_API_ISSUER_ID then notarize.
# Without an identity (local builds, pull requests from forks) the signatures are ad-hoc: enough to
# make arm64 executables loadable, but Gatekeeper warns about a downloaded copy.
SIGN_ID="${MACOS_SIGN_IDENTITY:-}"
LEAVES=("$STAGE/braw-pack" "$STAGE/ffmpeg" "$APP/Contents/MacOS/ffmpeg")
if [ -z "$SIGN_ID" ]; then
  for BIN in "${LEAVES[@]}"; do
    codesign --force --sign - "$BIN"
  done
  codesign --force --sign - "$APP"
else
  # Notarization requires the hardened runtime and a secure timestamp. Inside out: the app's
  # signature seals the ffmpeg inside it, and signing the app signs braw-pack-gui, its main executable.
  for BIN in "${LEAVES[@]}"; do
    codesign --force --options runtime --timestamp --sign "$SIGN_ID" "$BIN"
  done
  codesign --force --options runtime --timestamp --sign "$SIGN_ID" "$APP"
  for BIN in "${LEAVES[@]}" "$APP/Contents/MacOS/braw-pack-gui"; do
    INFO="$(codesign -dvv "$BIN" 2>&1)"
    grep -q '^Authority=Developer ID Application:' <<<"$INFO" || { echo "not Developer ID signed: $BIN" >&2; exit 1; }
    grep -q 'flags=.*runtime' <<<"$INFO" || { echo "no hardened runtime: $BIN" >&2; exit 1; }
  done
  # braw-pack starts ffmpeg with MallocLargeCache=0, which keeps 12K and 17K packing to a few GB
  # instead of 18-24 GB. The hardened runtime strips some environment variables, so check that
  # libmalloc still reads Malloc* settings in the signed ffmpeg as it does in the unsigned build.
  malloc_lines() { env MallocStackLogging=1 MallocHelp=1 "$1" -hide_banner -version 2>&1 >/dev/null | grep -ci malloc || true; }
  BASE="$(malloc_lines "$FFDIR/ffmpeg")"
  if [ "$BASE" -eq 0 ]; then
    echo "::warning::Malloc environment probe printed nothing even for the unsigned ffmpeg; MallocLargeCache under the hardened runtime is unverified"
  else
    for FF in "$STAGE/ffmpeg" "$APP/Contents/MacOS/ffmpeg"; do
      [ "$(malloc_lines "$FF")" -gt 0 ] || { echo "hardened runtime hides Malloc* settings from $FF; MallocLargeCache=0 would be ignored" >&2; exit 1; }
    done
  fi
fi
codesign --verify --deep --strict "$APP"
bash build/macos/check.sh "$STAGE" "$ARCH"
if [ -n "$SIGN_ID" ] && [ -n "${APPLE_API_KEY_PATH:-}" ]; then
  : "${APPLE_API_KEY_ID:?set APPLE_API_KEY_ID to notarize}" "${APPLE_API_ISSUER_ID:?set APPLE_API_ISSUER_ID to notarize}"
  # One submission covers the app and the separate CLI binaries. Only the app can carry a stapled
  # ticket; Gatekeeper looks the bare binaries up online.
  SUBMIT="$ROOT/dist/$NAME-notarize.zip"
  rm -f "$SUBMIT"
  ditto -c -k --sequesterRsrc --keepParent "$STAGE" "$SUBMIT"
  RESULT="$(xcrun notarytool submit "$SUBMIT" --key "$APPLE_API_KEY_PATH" --key-id "$APPLE_API_KEY_ID" \
    --issuer "$APPLE_API_ISSUER_ID" --wait --timeout 1h --output-format json)" || true
  rm -f "$SUBMIT"
  echo "$RESULT"
  read -r SUB_ID SUB_STATUS < <(python3 -c 'import json,sys
try: d = json.loads(sys.stdin.read())
except ValueError: d = {}
print(d.get("id") or "-", d.get("status") or "-")' <<<"$RESULT")
  if [ "$SUB_STATUS" != Accepted ]; then
    [ "$SUB_ID" = - ] || xcrun notarytool log "$SUB_ID" --key "$APPLE_API_KEY_PATH" \
      --key-id "$APPLE_API_KEY_ID" --issuer "$APPLE_API_ISSUER_ID" || true
    echo "notarization failed: $SUB_STATUS" >&2
    exit 1
  fi
  # Stapling adds the ticket to the bundle without touching its signature; nothing is re-signed after.
  xcrun stapler staple "$APP"
  xcrun stapler validate "$APP"
  spctl --assess --type execute -vv "$APP"
elif [ -n "$SIGN_ID" ]; then
  echo "::warning::signed but not notarized (no APPLE_API_KEY_PATH); Gatekeeper still warns about downloads"
fi
ditto -c -k --sequesterRsrc --keepParent "$STAGE" "$ROOT/dist/$NAME.zip"
(cd "$ROOT/dist" && shasum -a 256 "$NAME.zip" > "$NAME.zip.sha256")
ls -lh "$ROOT/dist/$NAME.zip"
