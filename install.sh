#!/bin/bash
# install.sh — installe usbguard-popup sur une session graphique Linux
# (Ubuntu/GNOME testé). Idempotent : peut être relancé.
#
#   ./install.sh
#
# Vous allez devoir entrer votre mot de passe sudo à quelques étapes,
# et une confirmation Polkit pour la génération de policy si nécessaire.
set -euo pipefail

cd "$(dirname "$0")"

echo "==> Paquets (usbguard, zenity, notifications, udisks, polkit)"
sudo apt-get update
sudo apt-get install -y usbguard zenity libnotify-bin udisks2 policykit-1

echo "==> Scripts -> ~/.local/bin"
mkdir -p "$HOME/.local/bin" "$HOME/.config/systemd/user"
install -m 0755 scripts/usbguard-popup "$HOME/.local/bin/usbguard-popup"
install -m 0755 scripts/usb-val "$HOME/.local/bin/usb-val"
install -m 0755 scripts/usbguard-persist "$HOME/.local/bin/usbguard-persist"

echo "==> Service utilisateur popup"
install -m 0644 systemd/usbguard-popup.service "$HOME/.config/systemd/user/usbguard-popup.service"
systemctl --user daemon-reload
systemctl --user enable usbguard-popup.service
# Évite un doublon de notification si usbguard-notifier est installé
systemctl --user mask usbguard-notifier.service 2>/dev/null || true

echo "==> Groupe plugdev (accès IPC USBGuard sans sudo, droits fins ci-dessous)"
if ! id -nG "$USER" | grep -qw plugdev; then
  sudo usermod -aG plugdev "$USER"
  echo "    ⚠ Groupe ajouté : reconnectez-vous (ou relancez la session) pour l'activer."
fi

echo "==> ACL IPC USBGuard (/etc/usbguard/IPCAccessControl.d/:plugdev)"
sudo install -D -m 0644 usbguard/IPCAccessControl.d/plugdev.example \
  "/etc/usbguard/IPCAccessControl.d/:plugdev"

echo "==> Clés daemon (ajoutées seulement si absentes)"
CONF=/etc/usbguard/usbguard-daemon.conf
sudo touch "$CONF"
grep -q '^IPCAllowedGroups=' "$CONF" || echo 'IPCAllowedGroups=root plugdev' | sudo tee -a "$CONF" >/dev/null
grep -q '^IPCAccessControlFiles=' "$CONF" || echo 'IPCAccessControlFiles=/etc/usbguard/IPCAccessControl.d' | sudo tee -a "$CONF" >/dev/null
grep -q '^ImplicitPolicyTarget=' "$CONF" || echo 'ImplicitPolicyTarget=block' | sudo tee -a "$CONF" >/dev/null

echo "==> Policy initiale"
if [[ -s /etc/usbguard/rules.conf ]] && grep -q '^allow' /etc/usbguard/rules.conf; then
  echo "    rules.conf contient déjà des allow : laissé inchangé."
  echo "    (Pour régénérer : sudo ./scripts/usbguard-init-policy.sh)"
else
  echo "    ⚠ Génération depuis les périphériques CURRENT : seuls vos"
  echo "      périphériques de confiance doivent être branchés maintenant."
  sudo ./scripts/usbguard-init-policy.sh
fi

echo "==> Démarrage du daemon USBGuard"
sudo systemctl enable usbguard
sudo systemctl restart usbguard

echo "==> Désactivation de l'automontage GNOME (rien ne monte tout seul)"
if command -v gsettings >/dev/null; then
  gsettings set org.gnome.desktop.media-handling automount false
  gsettings set org.gnome.desktop.media-handling automount-open false
  gsettings set org.gnome.desktop.media-handling autorun-never true
fi

echo "==> Démarrage du popup"
systemctl --user start usbguard-popup.service

cat <<'EOF'

✅ Terminé. Testez en branchant une clé USB inconnue :
   - fenêtre « Autoriser / Rejeter » -> Rejeter = rien à taper, la clé reste bloquée
   - Autoriser -> choix Permanente/Temporaire -> mot de passe système (Polkit)
Test CLI équivalent : usb-val --list
EOF
