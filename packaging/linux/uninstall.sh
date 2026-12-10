#!/bin/sh
# Entfernt Ideenablage (deine Daten in ~/Documents/Ideenablage bleiben erhalten).
rm -rf "$HOME/.local/opt/ideenablage"
rm -f "$HOME/.local/bin/ideenablage" "$HOME/.local/share/applications/ideenablage.desktop" \
      "$HOME/.local/share/applications/ideenablage-minikalender.desktop" \
      "$HOME/.config/autostart/ideenablage-minikalender.desktop" \
      "$HOME/.local/share/icons/hicolor/256x256/apps/ideenablage.png"
echo "Ideenablage wurde entfernt. Deine Daten sind noch da."
