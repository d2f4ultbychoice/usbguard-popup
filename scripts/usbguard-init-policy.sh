#!/bin/bash
# usbguard-init-policy.sh — génère la policy initiale USBGuard :
#   1. une règle `allow` pour chaque périphérique actuellement connecté
#      (sortie de `usbguard generate-policy`),
#   2. suivie des 3 règles `block` du projet (stockage, HID, catch-all).
#
# ⚠ À lancer UNIQUEMENT avec vos périphériques de confiance branchés
#   (webcam, clavier USB légitime, etc.). Débranchez toute clé inconnue
#   avant : generate-policy inclut les périphériques présents.
#
# Usage : sudo ./scripts/usbguard-init-policy.sh
#         (relance automatiquement via sudo si vous n'êtes pas root)
# Une sauvegarde datée de l'ancien rules.conf part dans /root/.
set -euo pipefail

if [[ $EUID -ne 0 ]]; then
  exec sudo "$0" "$@"
fi

CONF=/etc/usbguard/rules.conf
mkdir -p "$(dirname "$CONF")"

if [[ -s "$CONF" ]]; then
  cp -a "$CONF" "/root/rules.conf.bak-$(date +%Y%m%d-%H%M%S)"
  echo "Sauvegarde : /root/rules.conf.bak-$(date +%Y%m%d-%H%M%S)"
fi

TMP=$(mktemp)
trap 'rm -f "$TMP"' EXIT

# 1) Allow-list des périphériques de confiance actuellement connectés
usbguard generate-policy > "$TMP" || true

# 2) Blocages par défaut (première règle qui matche gagne : ils vont en fin)
cat >> "$TMP" <<'EOF'
block id *:* with-interface 08:*:*
block id *:* with-interface 03:*:*
block id *:*
EOF

install -m 0644 "$TMP" "$CONF"
echo "Policy écrite dans $CONF :"
cat "$CONF"

# Appliquer sans redémarrer tout le service si possible
usbguard reload-policy 2>/dev/null || systemctl restart usbguard 2>/dev/null || true
echo "USBGuard : $(usbguard list-devices 2>/dev/null | grep -cE '^[0-9]+: ' || true) périphérique(s) reconnu(s)."
