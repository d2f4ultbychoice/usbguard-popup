#!/bin/bash
# uninstall.sh — retire le popup et les scripts utilisateur.
# Ne touche PAS à USBGuard lui-même ni à /etc/usbguard/rules.conf
# (voir le README, section Rollback, pour désactiver aussi le blocage).
set -euo pipefail

systemctl --user disable --now usbguard-popup.service 2>/dev/null || true
rm -f "$HOME/.config/systemd/user/usbguard-popup.service"
systemctl --user daemon-reload || true
rm -f "$HOME/.local/bin/usbguard-popup" "$HOME/.local/bin/usb-val" "$HOME/.local/bin/usbguard-persist"
systemctl --user unmask usbguard-notifier.service 2>/dev/null || true

echo "Popup et scripts retirés."
echo "USBGuard + rules.conf inchangés. Pour tout désactiver :"
echo "  sudo systemctl disable --now usbguard"
echo "  PKEXEC ou sudo cp /root/rules.conf.bak-<date> /etc/usbguard/rules.conf"
echo "  gsettings set org.gnome.desktop.media-handling automount true"
