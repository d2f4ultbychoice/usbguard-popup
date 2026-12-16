# usbguard-popup — version Windows (prototype de test)

Équivalent Windows du projet Linux (USBGuard + popup zenity + Polkit) :
un script PowerShell surveille les disques USB branchés et affiche une
popup **Autoriser / Rejeter**, avec choix **temporaire** ou **permanent**
(allowlist en registre). L'élévation administrateur passe par **UAC**.

> ⚠️ **Prototype v1 destiné au test.** Limites connues :
> - Seuls les **disques USB** sont surveillés (pas les claviers/HID façon BadUSB).
> - Windows installe le pilote **avant** la popup : contrairement à USBGuard,
>   il n'y a pas de blocage pré-driver. Le vrai blocage pré-driver sous Windows
>   passe par les stratégies GPO « Device Installation Restrictions »
>   (étape 2, non incluse — voir § Limites).
> - L'autorisation permanente est par **Hardware ID (VID/PID)** : un autre
>   périphérique du même modèle serait aussi accepté sans popup.

## Prérequis

- Windows 10/11, PowerShell **5.1** intégré (suffit, aucune dépendance).
- Une **session bureau interactive** (la popup WinForms ne s'affiche pas
  dans une session de service).
- Pour tester l'autorisation permanente et le mode `-Enforce` : un compte
  admin (UAC sera demandé). **Testez de préférence dans une VM avec snapshot.**

## Test 1 — détection + popup (mode test, sûr)

Depuis PowerShell :

```powershell
powershell -ExecutionPolicy Bypass -File .\usbguard-win.ps1
```

1. Branchez une clé USB → une popup s'affiche (nom, InstanceId, HardwareId).
2. **Non** à « Autoriser ? » → rejeté ; en mode test, rien n'est désactivé,
   l'événement est juste journalisé.
3. **Oui** puis **Non** à « Permanente ? » → autorisé pour la session.
4. **Oui** puis **Oui** → permanente : UAC s'ouvre, puis la clé est inscrite
   dans `HKLM\SOFTWARE\usbguard-popup\AllowedDevices`.
5. Rebranchez la même clé : plus de popup (« DEJA AUTORISE » dans le journal).
6. `Ctrl+C` pour arrêter.

Journal : `%LOCALAPPDATA%\usbguard-popup\usbguard-win.log`

Vérifier l'allowlist :

```powershell
Get-ItemProperty HKLM:\SOFTWARE\usbguard-popup\AllowedDevices
```

## Test 2 — rejet avec désactivation (`-Enforce`, VM recommandée)

```powershell
powershell -ExecutionPolicy Bypass -File .\usbguard-win.ps1 -Enforce
```

Un rejet désactive alors le périphérique (`Disable-PnpDevice`, UAC si besoin).
Pour le réactiver : Gestionnaire de périphériques → clic droit → « Activer »,
ou `Enable-PnpDevice -InstanceId <InstanceId> -Confirm:$false` en admin.
**Faites un snapshot avant ce test.**

## Nettoyage / désinstallation du prototype

```powershell
# Supprimer l'allowlist permanente
Remove-Item HKLM:\SOFTWARE\usbguard-popup -Recurse -Force
# Supprimer le journal
Remove-Item "$env:LOCALAPPDATA\usbguard-popup" -Recurse -Force
```

## Étapes suivantes possibles

1. **Blocage pré-driver** : GPO *Computer Configuration → Administrative
   Templates → System → Device Installation → Device Installation
   Restrictions* — refuser l'installation sauf Hardware IDs de l'allowlist.
2. **Service Windows** au lieu de la boucle manuelle (tâche planifiée au
   démarrage / service), pour surveiller en arrière-plan comme le daemon Linux.
3. **Extension HID** (anti-BadUSB) : à manier avec prudence (risque de
   bloquer clavier/souris USB légitimes — allowlist des périphériques de
   démarrage obligatoire).
