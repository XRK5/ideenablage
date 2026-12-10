#!/bin/sh
# Installiert Ideenablage für den aktuellen Benutzer (ohne root).
set -e
SRC="$(cd "$(dirname "$0")" && pwd)"
DEST="$HOME/.local/opt/ideenablage"
mkdir -p "$DEST" "$HOME/.local/bin" "$HOME/.local/share/applications" "$HOME/.local/share/icons/hicolor/256x256/apps"
cp -r "$SRC"/* "$DEST"/
ln -sf "$DEST/ideenablage" "$HOME/.local/bin/ideenablage"
cp "$SRC/ideenablage.png" "$HOME/.local/share/icons/hicolor/256x256/apps/ideenablage.png" 2>/dev/null || true
sed "s|^Exec=.*|Exec=$DEST/ideenablage|" "$SRC/ideenablage.desktop" > "$HOME/.local/share/applications/ideenablage.desktop"
sed "s|^Exec=.*|Exec=$DEST/ideenablage --widget|" "$SRC/ideenablage-minikalender.desktop" > "$HOME/.local/share/applications/ideenablage-minikalender.desktop"
echo "Fertig. Ideenablage ist jetzt im Anwendungsmenü."
