# 🔒 usbguard-popup — Accepter/Rejeter une clé USB par fenêtre pop-up

Bloque **tout** périphérique USB inconnu dès le branchement (avant même le
pilote), puis demande à l'utilisateur, dans une fenêtre graphique :

- **❌ Rejeter** → rien à taper, la clé reste bloquée ;
- **✅ Autoriser** → choix *Permanente* (cette clé exacte sera toujours
  acceptée) ou *Temporaire* (jusqu'au débranchement), puis **mot de passe
  système** via le dialogue Polkit (`pkexec`) — jamais de mot de passe dans
  un script.

Après autorisation, la clé est montée automatiquement (`udisksctl`).

Testé sur **Ubuntu + GNOME (Wayland)**, `usbguard 1.1.4`, `zenity`.

## Principe

```
Clé USB branchée
   │
   ▼
USBGuard (/etc/usbguard/rules.conf)
   ├─ périphérique de confiance (allow) ──► il fonctionne normalement
   └─ inconnu ──► blocked AVANT le pilote (pas de /dev/sd*, pas de montage)
                     │
                     ▼
            usbguard-popup (service utilisateur, polling 2 s)
                     │
         ┌───────────┴───────────┐
      Rejeter                 Autoriser
   (aucun mot de                      │
    passe, choix sûr)      Permanente │ Temporaire
                           └─────┬─────┘
                     pkexec + mot de passe Polkit
                           │
              ┌────────────┴────────────┐
        usbguard-persist          usbguard allow-device
        (règle allow insérée      (session uniquement,
         AVANT les block)          jusqu'au débranchement)
```

Pourquoi « avant les block » ? USBGuard applique la **première règle qui
matche**. Un `allow` ajouté en fin de fichier, après le catch-all
`block id *:*`, ne servirait jamais — d'où l'insertion ciblée de
`usbguard-persist`.

## Protection intégrée (règles `block`)

En fin de `rules.conf`, après les `allow` des périphériques de confiance :

```ini
block id *:* with-interface 08:*:*   # stockage de masse : aucune clé ne monte sans validation
block id *:* with-interface 03:*:*   # HID (clavier/souris) : anti-BadUSB
block id *:*                         # catch-all : tout le reste est bloqué
```

L'automontage GNOME est aussi désactivé (`automount=false`,
`autorun-never=true`) : même autorisée *temporairement*, une clé n'est
montée que par action explicite.

## Installation

```bash
git clone https://github.com/<votre-compte>/usbguard-popup.git
cd usbguard-popup
./install.sh
```

`install.sh` (idempotent) :

1. installe `usbguard zenity libnotify-bin udisks2 policykit-1` ;
2. copie les scripts dans `~/.local/bin` et le service dans
   `~/.config/systemd/user/` (démarrage auto à la session) ;
3. ajoute l'utilisateur au groupe `plugdev` et installe l'ACL IPC fine
   `/etc/usbguard/IPCAccessControl.d/:plugdev`
   (`Devices=list,modify,listen`, `Policy=list`, `Exceptions=listen`) —
   l'IPC USBGuard n'est donc **pas** ouvert à tous les utilisateurs locaux ;
4. ajoute les clés daemon nécessaires si absentes
   (`IPCAllowedGroups`, `IPCAccessControlFiles`, `ImplicitPolicyTarget=block`)
   — voir `usbguard/usbguard-daemon.conf.example` ;
5. génère la policy initiale (**uniquement si aucune règle `allow`
   n'existe**) via `scripts/usbguard-init-policy.sh` ;
6. désactive l'automontage GNOME et démarre daemon + popup.

> ⚠ **Étape 5 critique :** la policy initiale est générée à partir des
> périphériques *actuellement branchés*. Débranchez toute clé inconnue et
> ne laissez que vos périphériques de confiance (webcam, clavier USB, …).
> Pour régénérer plus tard : `sudo ./scripts/usbguard-init-policy.sh`
> (sauvegarde datée de l'ancien fichier dans `/root/`).

## Usage

Branchez une clé inconnue → la fenêtre apparaît :

| Bouton | Mot de passe | Effet |
|---|---|---|
| ❌ Rejeter | non (choix sûr) | la clé reste bloquée |
| ✅ Autoriser → Permanente | oui (Polkit) | règle `allow` persistante pour cette clé exacte |
| ✅ Autoriser → Temporaire | oui (Polkit) | utilisable jusqu'au débranchement |

Équivalent CLI :

```bash
usb-val --list   # liste les périphériques bloqués (ne modifie rien)
usb-val          # autorise temporairement (+ monte la clé)
usb-val -p       # autorise temporairement ET rend permanent
```

## Fichiers

```
scripts/
  usbguard-popup           fenêtre Accepter/Rejeter (service utilisateur)
  usb-val                  équivalent en ligne de commande
  usbguard-persist         helper root (pkexec) : règle allow avant les block
  usbguard-init-policy.sh  génère la policy initiale + règles block
systemd/
  usbguard-popup.service   unité utilisateur (ExecStart=%h/.local/bin/…)
usbguard/
  rules.conf.example       modèle de policy (les block exacts, allow en placeholders)
  usbguard-daemon.conf.example
  IPCAccessControl.d/plugdev.example   (installé sous le nom :plugdev)
install.sh / uninstall.sh
```

Les scripts localisent `usbguard-persist` dans leur propre dossier
(compatible `~/.local/bin` comme dépôt cloné) ; surcharge possible avec la
variable d'environnement `USBGUARD_PERSIST`.

## Sécurité

- **Aucun mot de passe n'est géré par le projet** : l'élévation passe par
  le dialogue système Polkit (`pkexec`), le daemon `usbguard` tourne en root.
  Par conception, il n'y a donc **aucun secret à configurer** (ni clé API,
  ni token) : `.env.example` documente les deux seules variables
  optionnelles réellement lues (`DISPLAY`, `USBGUARD_PERSIST`), et `.env`
  est exclu par `.gitignore` par principe.
- L'IPC USBGuard est restreint au groupe `plugdev` avec des droits fins par
  section (voir `IPCAccessControl.d/plugdev.example`) — ne pas laisser l'ACL
  par défaut ouverte à tous les utilisateurs locaux.
- `RestoreControllerDeviceState=false` : l'arrêt du daemon ne restaure pas
  l'état permissif par défaut du contrôleur hôte.
- Chaque modification de `rules.conf` est précédée d'une sauvegarde datée
  dans `/root/rules.conf.bak-<date>`.
- Un `allow` permanent couvre **exactement** le descripteur du périphérique
  (hash + interface + connect-type) : une autre clé du même modèle n'est
  pas acceptée automatiquement.

## Désinstallation / rollback

```bash
./uninstall.sh      # retire popup + scripts (USBGuard et rules.conf intacts)

# Rollback complet :
sudo systemctl disable --now usbguard
sudo cp /root/rules.conf.bak-<date> /etc/usbguard/rules.conf   # si backup
gsettings set org.gnome.desktop.media-handling automount true
```

## Dépannage

```bash
journalctl --user -u usbguard-popup.service -f   # logs du popup
usbguard list-devices                             # état des périphériques
usbguard list-rules                               # policy effective (1 = première règle)
usb-val --list                                    # bloqués en attente
```

- **Pas de popup ?** Vérifiez que le service tourne
  (`systemctl --user status usbguard-popup`), que `zenity` est installé et
  que `DISPLAY` est défini (le script retombe sur `:0`).
- **Clé bloquée pour toujours ?** `usb-val` (temporaire) ou
  `usb-val -p` (permanent), ou rebranchez-la pour obtenir un nouveau popup
  (la déduplication par ID est oubliée au débranchement).

## Licence

MIT — voir [LICENSE](LICENSE).
