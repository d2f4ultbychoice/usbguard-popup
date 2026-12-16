<#
.SYNOPSIS
  usbguard-popup pour Windows (prototype de test) - equivalent du watcher Linux.

.DESCRIPTION
  Surveille les disques USB branches, affiche une popup Autoriser/Rejeter
  (temporaire ou permanent pour l'allowlist registre), comme la version
  Linux basee sur USBGuard + zenity.

  Par defaut : MODE TEST = detection + popup + journal uniquement.
  Aucun peripherique n'est desactive et rien n'est bloque.
  Avec -Enforce : un rejet desactive le peripherique (Disable-PnpDevice),
  elevation UAC demandee. A tester dans une VM avec snapshot.

  Limite v1 : seuls les DISQUES USB sont surveilles (pas les claviers/HID).
  Windows installe le pilote avant la popup : ce n'est PAS un blocage
  pre-driver comme USBGuard (voir windows/README.md, etape 2 = GPO).

.NOTES
  PowerShell 5.1 (integre a Windows 10/11) suffit, aucune dependance.
  La popup WinForms requiert une session bureau interactive.
#>
[CmdletBinding()]
param(
    [switch]$Enforce,
    [int]$PollSeconds = 2,
    [switch]$Once,
    # --- Parametres internes (relance elevee via UAC, ne pas utiliser a la main) ---
    [string]$AllowPermanent = '',
    [string]$DisableInstance = ''
)

$ErrorActionPreference = 'Continue'
$RegPath   = 'HKLM:\SOFTWARE\usbguard-popup\AllowedDevices'
$LogDir    = Join-Path $env:LOCALAPPDATA 'usbguard-popup'
$LogFile   = Join-Path $LogDir 'usbguard-win.log'

function Write-Log([string]$Message) {
    $line = '{0} {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Message
    Write-Host $line
    if (-not (Test-Path $LogDir)) { New-Item -ItemType Directory -Path $LogDir -Force | Out-Null }
    Add-Content -Path $LogFile -Value $line -Encoding UTF8
}

function Test-Admin {
    return ([Security.Principal.WindowsPrincipal] [Security.Principal.WindowsIdentity]::GetCurrent()
        ).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Sanitize([string]$s) { return ($s -replace '[^A-Za-z0-9_.-]', '_') }

function Get-PermanentAllowed {
    $list = @()
    if (Test-Path $RegPath) {
        $props = Get-ItemProperty -Path $RegPath -ErrorAction SilentlyContinue
        foreach ($p in $props.PSObject.Properties) {
            if ($p.Name -notlike 'PS*') { $list += [string]$p.Value }
        }
    }
    return $list
}

function Add-PermanentAllowed([string]$HardwareId) {
    if (-not (Test-Path $RegPath)) { New-Item -Path $RegPath -Force | Out-Null }
    New-ItemProperty -Path $RegPath -Name (Sanitize $HardwareId) -Value $HardwareId `
        -PropertyType String -Force | Out-Null
    Write-Log "PERMANENT : $HardwareId ajoute a l'allowlist registre."
}

function Invoke-Elevated([string]$ArgName, [string]$ArgValue) {
    # Relance ce script en admin (UAC) pour l'action ponctuelle demandee.
    $args = @('-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"", $ArgName, "`"$ArgValue`"")
    $proc = Start-Process powershell.exe -Verb RunAs -Wait -ArgumentList $args -PassThru
    return $proc.ExitCode
}

# ---- Actions elevees ponctuelles (appelees via UAC) ----
if ($AllowPermanent) {
    if (Test-Admin) { Add-PermanentAllowed $AllowPermanent; exit 0 }
    Write-Log "ERREUR : -AllowPermanent sans admin."; exit 1
}
if ($DisableInstance) {
    if (Test-Admin) {
        Disable-PnpDevice -InstanceId $DisableInstance -Confirm:$false -ErrorAction Stop
        Write-Log "ENFORCE : peripherique desactive : $DisableInstance"
        exit 0
    }
    Write-Log "ERREUR : -DisableInstance sans admin."; exit 1
}

# ---- Popup WinForms ----
Add-Type -AssemblyName System.Windows.Forms
[System.Windows.Forms.Application]::EnableVisualStyles()

function Ask-Authorize([string]$Text) {
    $r1 = [System.Windows.Forms.MessageBox]::Show(
        "$Text`r`n`r`nAutoriser ce peripherique USB ?",
        'usbguard-popup - Nouvelle cle USB', 'YesNo', 'Question')
    if ($r1 -ne [System.Windows.Forms.DialogResult]::Yes) { return 'Reject' }
    $r2 = [System.Windows.Forms.MessageBox]::Show(
        'Autorisation PERMANENTE ?' + "`r`n" +
        'Oui = ajouter a l''allowlist (registre, elevation UAC)' + "`r`n" +
        'Non = temporaire (cette session uniquement)',
        'usbguard-popup', 'YesNo', 'Question')
    if ($r2 -eq [System.Windows.Forms.DialogResult]::Yes) { return 'Permanent' }
    return 'Temporary'
}

# ---- Detection des disques USB ----
function Get-UsbDisks {
    $devices = @()
    try {
        $pnp = Get-PnpDevice -Class DiskDrive -ErrorAction Stop |
            Where-Object { $_.InstanceId -like 'USB\*' }
        foreach ($d in $pnp) {
            $hw = @()
            try {
                $hw = @((Get-PnpDeviceProperty -InstanceId $d.InstanceId `
                    -KeyName DEVPKEY_Device_HardwareIds -ErrorAction Stop).Data)
            } catch { }
            $devices += [PSCustomObject]@{
                InstanceId = $d.InstanceId
                Name       = $d.FriendlyName
                HardwareIds = $hw
            }
        }
    } catch {
        # Repli CIM si Get-PnpDevice indisponible
        Get-CimInstance Win32_DiskDrive -ErrorAction SilentlyContinue |
            Where-Object { $_.InterfaceType -eq 'USB' } | ForEach-Object {
                $devices += [PSCustomObject]@{
                    InstanceId  = $_.PNPDeviceID
                    Name        = $_.Model
                    HardwareIds = @()
                }
            }
    }
    return $devices
}

# ---- Boucle de surveillance (miroir du polling Linux, dedup par InstanceId) ----
Write-Log "usbguard-win demarre (Enforce=$Enforce, Poll=${PollSeconds}s). Ctrl+C pour arreter."
if (-not $Enforce) { Write-Log "MODE TEST : aucun peripherique ne sera desactive." }

$seen       = @{}
$tempAllow  = @{}
while ($true) {
    $current = @(Get-UsbDisks)
    $presentIds = @($current | ForEach-Object { $_.InstanceId })

    # Oublier les peripheriques debranches : un rebranchement redemandera.
    foreach ($id in @($seen.Keys)) {
        if ($presentIds -notcontains $id) { $seen.Remove($id) }
    }

    foreach ($dev in $current) {
        if ($seen.ContainsKey($dev.InstanceId)) { continue }
        $seen[$dev.InstanceId] = $true

        $hwList  = @($dev.HardwareIds)
        $primary = if ($hwList.Count -gt 0) { [string]$hwList[0] } else { $dev.InstanceId }
        $permanent = Get-PermanentAllowed

        if (($permanent -contains $primary) -or ($tempAllow.ContainsKey($dev.InstanceId))) {
            Write-Log "DEJA AUTORISE (sans popup) : $($dev.Name) [$($dev.InstanceId)]"
            continue
        }

        Write-Log "NOUVEAU : $($dev.Name) [$($dev.InstanceId)] HWID=$primary"
        $text = "Nom : $($dev.Name)`r`nInstanceId : $($dev.InstanceId)`r`nHardwareId : $primary"
        $choice = Ask-Authorize $text

        switch ($choice) {
            'Permanent' {
                if (Test-Admin) { Add-PermanentAllowed $primary }
                else {
                    Write-Log "Elevation UAC pour l'allowlist permanente..."
                    if ((Invoke-Elevated '-AllowPermanent' $primary) -eq 0) {
                        Write-Log "PERMANENT : ajoute (via UAC)."
                    } else { Write-Log "PERMANENT : elevation refusee/echouee, rien n'a ete ajoute." }
                }
            }
            'Temporary' {
                $tempAllow[$dev.InstanceId] = $true
                Write-Log "TEMPORAIRE : autorise pour cette session uniquement."
            }
            default { # Reject
                if ($Enforce) {
                    if (Test-Admin) {
                        Disable-PnpDevice -InstanceId $dev.InstanceId -Confirm:$false -ErrorAction SilentlyContinue
                        Write-Log "ENFORCE : REJETE et desactive : $($dev.InstanceId)"
                    } else {
                        Write-Log "Elevation UAC pour desactiver le peripherique rejete..."
                        if ((Invoke-Elevated '-DisableInstance' $dev.InstanceId) -eq 0) {
                            Write-Log "ENFORCE : REJETE et desactive (via UAC)."
                        } else { Write-Log "ENFORCE : elevation refusee/echouee, peripherique toujours actif." }
                    }
                } else {
                    Write-Log "REJETE (mode test) : aucune action sur le peripherique."
                }
            }
        }
    }

    if ($Once) { break }
    Start-Sleep -Seconds $PollSeconds
}
