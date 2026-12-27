#!/bin/zsh
# Baut Steno.app und packt sie als build/Steno.dmg. Das Fenster kommt fertig aus Resources/dmg/template.dmg: Verknüpfungen zu
# „Applications“ und zur Hilfeseite, dahinter ein Hintergrund, der durch den ersten Start führt (siehe tools/make-dmg-template.py).
# Der Dateiname bleibt über Versionen gleich, damit die Download-Links immer passen.
set -euo pipefail
cd "$(dirname "$0")"
rm -f build/Steno.dmg  # bricht etwas ab, soll kein altes Paket liegen bleiben, das wie das neue aussieht
./build.sh

WORK="$(mktemp -d)"
MOUNT="$WORK/Steno"
cleanup() {
  [[ -d "$MOUNT" ]] && command hdiutil detach "$MOUNT" -force >/dev/null 2>&1
  rm -rf "$WORK"
}
trap cleanup EXIT
# Bricht zsh in einer Funktion ab, überspringt es den EXIT-Trap – deshalb hier ausdrücklich aufräumen.
trap 'cleanup; trap - EXIT; exit 130' INT
trap 'cleanup; trap - EXIT; exit 143' TERM

# hdiutil meldet auch im Erfolgsfall etwas; zu sehen ist es nur, wenn etwas schiefgeht.
hdiutil() {
  local output
  output="$(command hdiutil "$@" 2>&1)" || { echo "hdiutil $1 fehlgeschlagen:\n$output" >&2; exit 1; }
}
hdiutil convert Resources/dmg/template.dmg -format UDRW -o "$WORK/steno.dmg"
hdiutil attach "$WORK/steno.dmg" -nobrowse -noautoopen -mountpoint "$MOUNT"
ditto build/app.noindex/Steno.app "$MOUNT/Steno.app"
codesign --verify --strict "$MOUNT/Steno.app"
hdiutil detach "$MOUNT"
hdiutil convert "$WORK/steno.dmg" -format UDZO -o build/Steno.dmg
shasum -a 256 build/Steno.dmg
