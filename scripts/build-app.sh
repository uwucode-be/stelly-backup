#!/bin/sh
# Builds "Stelly Backup.app" outside ~/Documents (iCloud attributes break code signing).
set -eu
cd "$(dirname "$0")/.."
build="$HOME/Library/Caches/stelly-build"
app="${APP_DIR:-$HOME/Library/Caches/stelly-dist}/Stelly Backup.app"
restic="${RESTIC_BINARY:-/opt/homebrew/bin/restic}"

"$restic" version | grep -q "^restic 0.20.0 " || { echo "restic 0.20.0 attendu" >&2; exit 1; }
swift build -c release --product StellyBackup --scratch-path "$build"

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp "$(swift build -c release --scratch-path "$build" --show-bin-path)/StellyBackup" "$app/Contents/MacOS/"
cp -L "$restic" "$app/Contents/Resources/restic"
chmod u+w "$app/Contents/Resources/restic"
cp Resources/LICENSE-restic "$app/Contents/Resources/"
mkdir -p "$app/Contents/Library/LaunchAgents"
cp Resources/local.stelly.backup.agent.plist "$app/Contents/Library/LaunchAgents/"

identity="${SIGN_ID:-Stelly Dev}"
if ! security find-identity -p codesigning | grep -qF "\"$identity\""; then
    echo "Certificat « $identity » absent : signature ad hoc, les autorisations macOS seront redemandées à chaque build." >&2
    identity="-"
fi
codesign --force --sign "$identity" "$app/Contents/Resources/restic"
codesign --force --sign "$identity" "$app"
codesign --verify --deep --strict "$app"
echo "$app"
