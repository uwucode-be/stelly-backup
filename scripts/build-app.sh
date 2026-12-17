#!/bin/sh
# Builds "Stelly Backup.app" outside ~/Documents (iCloud attributes break code signing).
set -eu
cd "$(dirname "$0")/.."
build="$HOME/Library/Caches/stelly-build"
app="${APP_DIR:-$HOME/Library/Caches/stelly-dist}/Stelly Backup.app"
restic="${RESTIC_BINARY:-/opt/homebrew/bin/restic}"

"$restic" version | grep -q "^restic 0.20.0 " || { echo "restic 0.20.0 attendu" >&2; exit 1; }
# The binary is bundled and handed the repository password: pin its exact bytes.
# Another build of 0.20.0 (new architecture, new Homebrew bottle): set RESTIC_SHA256 after checking it.
expected="${RESTIC_SHA256:-4a787dda31c29c9ce7380d67b8f99b5f5df98b12437529acbe83961a4ff252d6}"
actual="$(shasum -a 256 "$restic" | cut -d' ' -f1)"
[ "$actual" = "$expected" ] || { echo "restic : empreinte SHA-256 inattendue ($actual)" >&2; exit 1; }
swift build -c release --product StellyBackup --scratch-path "$build"

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp "$(swift build -c release --scratch-path "$build" --show-bin-path)/StellyBackup" "$app/Contents/MacOS/"
cp -L "$restic" "$app/Contents/Resources/restic"
chmod u+w "$app/Contents/Resources/restic"
cp Resources/LICENSE-restic "$app/Contents/Resources/"
cp Resources/avatar.jpg Resources/mascot.jpg docs/manuel.md "$app/Contents/Resources/"
icons="$build/AppIcon.iconset"
rm -rf "$icons" && mkdir -p "$icons"
for size in 16 32 128 256 512; do
    sips -s format png -z $size $size Resources/avatar.jpg --out "$icons/icon_${size}x${size}.png" >/dev/null
    sips -s format png -z $((size * 2)) $((size * 2)) Resources/avatar.jpg --out "$icons/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$icons" -o "$app/Contents/Resources/AppIcon.icns"
mkdir -p "$app/Contents/Library/LaunchAgents"
cp Resources/local.stelly.backup.agent.plist "$app/Contents/Library/LaunchAgents/"

identity="${SIGN_ID:-Stelly Dev}"
if ! security find-identity -p codesigning | grep -qF "\"$identity\""; then
    echo "Certificat « $identity » absent : signature ad hoc, les autorisations macOS seront redemandées à chaque build." >&2
    identity="-"
fi
codesign --force --options runtime --sign "$identity" "$app/Contents/Resources/restic"
codesign --force --options runtime --sign "$identity" "$app"
codesign --verify --deep --strict "$app"
echo "$app"
