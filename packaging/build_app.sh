#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
source env.sh
blood build macamp.main -o ./bin/macamp
blood build macamp.main --target x86_64-apple-darwin -o ./bin/macamp-x86_64
lipo -create ./bin/macamp ./bin/macamp-x86_64 -output ./bin/macamp-universal
APP="packaging/MacAMP.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp ./bin/macamp-universal "$APP/Contents/MacOS/MacAMP-bin"
cat > "$APP/Contents/MacOS/MacAMP" <<'LAUNCHER'
#!/bin/sh
HERE="$(cd "$(dirname "$0")" && pwd)"
cd "$HERE/../Resources" || exit 1
exec "$HERE/MacAMP-bin" "$@"
LAUNCHER
chmod +x "$APP/Contents/MacOS/MacAMP"
rm -rf "$APP/Contents/Resources/assets"
mkdir -p "$APP/Contents/Resources/assets"
cp -R assets/skin "$APP/Contents/Resources/assets/skin"
cp -R assets/icon "$APP/Contents/Resources/assets/icon"
cp packaging/Info.plist "$APP/Contents/Info.plist"
cp packaging/PkgInfo "$APP/Contents/PkgInfo"
ICONSET="packaging/icon.iconset"
mkdir -p "$ICONSET"
while read -r name size; do
    sips -Z "$size" packaging/icon-1024.png --out "$ICONSET/$name" >/dev/null
done <<'EOF'
icon_16x16.png 16
icon_16x16@2x.png 32
icon_32x32.png 32
icon_32x32@2x.png 64
icon_128x128.png 128
icon_128x128@2x.png 256
icon_256x256.png 256
icon_256x256@2x.png 512
icon_512x512.png 512
icon_512x512@2x.png 1024
EOF
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
plutil -lint "$APP/Contents/Info.plist"
file "$APP/Contents/MacOS/MacAMP-bin" "$APP/Contents/Resources/AppIcon.icns"
codesign --sign - --force --deep "$APP"
codesign --verify --deep --strict "$APP"
