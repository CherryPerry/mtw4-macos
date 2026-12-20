#!/bin/sh
# Export AppIcon.icon with ictool and install AppIcon.icns.
set -eu

icon="${SRCROOT}/AppIcon.icon"
dst="${TARGET_BUILD_DIR}/${UNLOCALIZED_RESOURCES_FOLDER_PATH}/AppIcon.icns"
app="${TARGET_BUILD_DIR}/${WRAPPER_NAME}"
ictool="$(xcode-select -p)/../Applications/Icon Composer.app/Contents/Executables/ictool"

if [ ! -x "$ictool" ]; then
  echo "error: Icon Composer ictool not found" >&2
  exit 1
fi

work="$(mktemp -d "${TMPDIR:-/tmp}/mtw4-icon.XXXXXX")"
iconset="${work}/AppIcon.iconset"
mkdir -p "$iconset"
trap 'rm -rf "$work"' EXIT

export_png() {
  "$ictool" "$icon" --export-image --output-file "$iconset/$1" \
    --platform macOS --rendition Default --width "$2" --height "$2" --scale "$3" >/dev/null
}

export_png icon_16x16.png 16 1
export_png icon_16x16@2x.png 16 2
export_png icon_32x32.png 32 1
export_png icon_32x32@2x.png 32 2
export_png icon_128x128.png 128 1
export_png icon_128x128@2x.png 128 2
export_png icon_256x256.png 256 1
export_png icon_256x256@2x.png 256 2
export_png icon_512x512.png 512 1
export_png icon_512x512@2x.png 512 2

mkdir -p "$(dirname "$dst")"
iconutil -c icns "$iconset" -o "$dst"

if [ -d "$app" ]; then
  touch "$app"
fi
