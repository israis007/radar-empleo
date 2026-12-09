#!/bin/bash
# Re-sellado ad hoc para uso local en macOS. No es firma de distribución.
set -euo pipefail
project="$(cd "$(dirname "$0")/.." && pwd)"
base="$(dirname "$project")"
source="$project/build/macos/Build/Products/Release/radar_empleo.app"
destination="${1:-$base/Radar de Empleo.app}"
test -x "$source/Contents/MacOS/radar_empleo"
staging="$(mktemp -d "$base/.radar-package.XXXXXX")"
trap '/bin/rm -rf -- "$staging"' EXIT
app="$staging/Radar de Empleo.app"
/usr/bin/ditto "$source" "$app"
/usr/bin/codesign --force --sign - "$app/Contents/Frameworks/App.framework"
/usr/bin/codesign --force --sign - --entitlements "$project/macos/Runner/Release.entitlements" "$app"
/usr/bin/codesign --verify --deep --strict --verbose=2 "$app"
if [[ -e "$destination" ]]; then
  existing="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$destination/Contents/Info.plist")"
  [[ "$existing" == "mx.irisoft.radarEmpleo" ]] || { echo "El destino contiene otra aplicación." >&2; exit 1; }
  /bin/mv "$destination" "$staging/previous.app"
fi
if ! /bin/mv "$app" "$destination"; then
  if [[ -e "$staging/previous.app" ]]; then /bin/mv "$staging/previous.app" "$destination"; fi
  exit 1
fi
printf 'APP_FINAL=%s\n' "$destination"
