#!/bin/sh
# Baut Ideenablage-x86_64.AppImage (+ .zsync) aus dem fertigen Linux-Build.
#   packaging/appimage/build-appimage.sh <bundle-ordner> <appimagetool>
# Das Selbst-Update steckt in der App (lib/updater.dart). Die eingebettete Update-Info und die .zsync-Datei
# sind für Werkzeuge wie AppImageUpdate oder Gear Lever, die nur die geänderten Teile laden.
set -eu
BUNDLE=$1
TOOL=$2
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
VERSION=$(grep '^version:' "$ROOT/pubspec.yaml" | sed 's/version: *//; s/+.*//')

APPDIR=$(mktemp -d)/Ideenablage.AppDir
mkdir -p "$APPDIR"
cp -r "$BUNDLE"/. "$APPDIR/"
cp "$ROOT/packaging/linux/ideenablage.png" "$APPDIR/ideenablage.png"
ln -sf ideenablage.png "$APPDIR/.DirIcon"
sed "s/^Exec=.*/Exec=ideenablage/" "$ROOT/packaging/linux/ideenablage.desktop" > "$APPDIR/ideenablage.desktop"
echo "X-AppImage-Version=$VERSION" >> "$APPDIR/ideenablage.desktop"
cp "$HERE/AppRun" "$APPDIR/AppRun"
chmod 755 "$APPDIR/AppRun" "$APPDIR/ideenablage"

UPDATE_INFO="gh-releases-zsync|XRK5|ideenablage|latest|Ideenablage-x86_64.AppImage.zsync"
ARCH=x86_64 VERSION=$VERSION "$TOOL" --appimage-extract-and-run --no-appstream \
  -u "$UPDATE_INFO" "$APPDIR" Ideenablage-x86_64.AppImage
ls -l Ideenablage-x86_64.AppImage*
