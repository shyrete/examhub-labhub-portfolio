<#
.SYNOPSIS
    M4 - Cree (ou met a jour) la GPO ExamRoomLockdown et la lie a l'OU Salles-Examen.
.DESCRIPTION
    A lancer sur un controleur de domaine de corp.eubs.lab (DC01), en CORP\Administrator.
    Parametres poses dans la GPO :
      - Bouclage de rappel (loopback) en mode Fusion : les parametres utilisateur
        s'appliquent a toute session ouverte sur un poste de la salle d'examen
      - Gestionnaire des taches desactive
      - Stockage amovible (cles USB, disques externes) refuse
      - Edge envoie automatiquement les identifiants Windows a ExamHub (AuthServerAllowlist) : pas de fenetre de connexion
      - Edge : demarre sur ExamHub, page d'accueil et nouvel onglet = ExamHub,
        TOUS les sites bloques sauf ExamHub, pas d'InPrivate, pas d'outils de
        developpement, pas d'effacement de l'historique, pas de capture d'ecran
    Relancable : relancer avec la vraie URL apres M2 met la GPO a jour (pas de doublon).
    Supporte -WhatIf : affiche ce qui serait fait sans rien modifier.
    Historique :
      08/12 v1 : version corrigee (listes Edge, Deny_All au lieu de USBSTOR, -WhatIf, arret sur erreur)
      09/12 v2 : HideFirstRunExperience (pages d'accueil d'Edge bloquees au 1er lancement)
      09/12 v3 : ExamHub en zone Intranet local (connexion Windows automatique) ; message [OK] masque en -WhatIf
      09/12 v4 : zone Intranet remplacee par la strategie Edge AuthServerAllowlist (la zone posee par
                 Set-GPRegistryValue n'etait pas appliquee : poste toujours en zone Internet) ; ancienne valeur retiree
.EXAMPLE
    .\New-ExamRoomLockdownGpo.ps1 -LinkGpo -WhatIf
    .\New-ExamRoomLockdownGpo.ps1 -LinkGpo
    .\New-ExamRoomLockdownGpo.ps1 -ExamHubUrl "https://examhub.corp.eubs.lab" -LinkGpo
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [string]$GpoName    = 'ExamRoomLockdown',
    [string]$TargetOuDn = 'OU=Salles-Examen,OU=Postes,OU=EUBS,DC=corp,DC=eubs,DC=lab',
    [ValidatePattern('^https://')]
    [string]$ExamHubUrl = 'https://examhub.corp.eubs.lab',   # URL temporaire : remplacer apres M2
    [switch]$LinkGpo,
    [string]$ReportPath = 'C:\TFE-Preuves\M4-GPO-ExamRoomLockdown.html'
)

$ErrorActionPreference = 'Stop'          # une erreur arrete le script : jamais de faux [OK]
Import-Module ActiveDirectory, GroupPolicy
$Cmd = $PSCmdlet                         # pour -WhatIf dans la fonction ci-dessous

$ExamHubHost = ([uri]$ExamHubUrl).Host   # ex. examhub.corp.eubs.lab
$null = Get-ADOrganizationalUnit -Identity $TargetOuDn   # s'arrete si l'OU n'existe pas
Write-Host "Controleur : $(hostname) | GPO : $GpoName | URL ExamHub : $ExamHubUrl" -ForegroundColor Cyan

# ---------- 0. Postes EXAMPC* dans l'OU Salles-Examen ----------
Get-ADComputer -Filter "Name -like 'EXAMPC*'" | ForEach-Object {
    if ($_.DistinguishedName -notlike "*,$TargetOuDn") {
        if ($Cmd.ShouldProcess($_.Name, "Deplacer vers $TargetOuDn")) {
            Move-ADObject -Identity $_.DistinguishedName -TargetPath $TargetOuDn
            Write-Host "[OK] Poste $($_.Name) deplace vers l'OU Salles-Examen." -ForegroundColor Green
        }
    } else {
        Write-Host "[--] Poste $($_.Name) deja dans l'OU Salles-Examen." -ForegroundColor Yellow
    }
}

# ---------- 1. GPO : creer si elle n'existe pas ----------
$gpo = Get-GPO -Name $GpoName -ErrorAction SilentlyContinue
if (-not $gpo) {
    if ($Cmd.ShouldProcess($GpoName, 'Creer la GPO')) {
        $gpo = New-GPO -Name $GpoName -Comment 'M4 - Verrouillage salle d examen : Edge limite a ExamHub, USB refuse, Gestionnaire des taches desactive'
        Write-Host "[OK] GPO $GpoName creee." -ForegroundColor Green
    }
} else {
    Write-Host "[--] GPO $GpoName deja existante : mise a jour des parametres." -ForegroundColor Yellow
}

# Petite fonction : pose une valeur de registre dans la GPO (respecte -WhatIf)
function Set-LockdownValue {
    param([string]$Key, [string]$ValueName, [string]$Type, $Value)
    if ($Cmd.ShouldProcess("$Key\$ValueName = $Value", 'Definir dans la GPO')) {
        Set-GPRegistryValue -Name $GpoName -Key $Key -ValueName $ValueName -Type $Type -Value $Value | Out-Null
    }
}

# ---------- 2. Bouclage de rappel (loopback) : 1 = Fusion ----------
Set-LockdownValue 'HKLM\Software\Policies\Microsoft\Windows\System' 'UserPolicyMode' DWord 1

# ---------- 3. Gestionnaire des taches desactive (partie utilisateur) ----------
Set-LockdownValue 'HKCU\Software\Microsoft\Windows\CurrentVersion\Policies\System' 'DisableTaskMgr' DWord 1

# ---------- 4. Stockage amovible refuse (strategie officielle "Toutes les classes : refuser") ----------
Set-LockdownValue 'HKLM\Software\Policies\Microsoft\Windows\RemovableStorageDevices' 'Deny_All' DWord 1
# Ancienne methode retiree si elle existe : USBSTOR Start=4 reste inscrit sur le poste
# meme apres suppression de la GPO (tatouage du registre)
if (Get-GPRegistryValue -Name $GpoName -Key 'HKLM\SYSTEM\CurrentControlSet\Services\USBSTOR' -ValueName 'Start' -ErrorAction SilentlyContinue) {
    if ($Cmd.ShouldProcess('USBSTOR\Start', 'Retirer de la GPO')) {
        Remove-GPRegistryValue -Name $GpoName -Key 'HKLM\SYSTEM\CurrentControlSet\Services\USBSTOR' -ValueName 'Start' | Out-Null
    }
}

# ---------- 5. Edge limite a ExamHub ----------
$edge = 'HKLM\Software\Policies\Microsoft\Edge'
Set-LockdownValue $edge 'RestoreOnStartup'            DWord  4             # ouvrir une liste d'URL au demarrage
Set-LockdownValue $edge 'HomepageLocation'            String $ExamHubUrl
Set-LockdownValue $edge 'NewTabPageLocation'          String $ExamHubUrl
Set-LockdownValue $edge 'DeveloperToolsAvailability'  DWord  2             # outils de developpement interdits
Set-LockdownValue $edge 'AllowDeletingBrowserHistory' DWord  0
Set-LockdownValue $edge 'InPrivateModeAvailability'   DWord  1             # InPrivate desactive
Set-LockdownValue $edge 'ScreenCaptureAllowed'        DWord  0             # capture d'ecran bloquee
Set-LockdownValue $edge 'HideFirstRunExperience'      DWord  1             # pas de pages d'accueil d'Edge au 1er lancement
# Les listes Edge sont des SOUS-CLES avec des valeurs numerotees 1, 2, 3... (pas une valeur MultiString)
Set-LockdownValue "$edge\RestoreOnStartupURLs" '1' String $ExamHubUrl
Set-LockdownValue "$edge\URLBlocklist"         '1' String '*'                # tout est bloque...
Set-LockdownValue "$edge\URLAllowlist"         '1' String $ExamHubHost       # ...sauf ExamHub
# Connexion automatique : Edge envoie les identifiants Windows (Kerberos/NTLM) a ExamHub, sans fenetre de connexion
Set-LockdownValue $edge 'AuthServerAllowlist' String $ExamHubHost
# v3 -> v4 : la zone Intranet posee par Set-GPRegistryValue (ZoneMapKey) n'etait pas appliquee : on la retire
$zoneKey = 'HKLM\Software\Policies\Microsoft\Windows\CurrentVersion\Internet Settings\ZoneMapKey'
if (Get-GPRegistryValue -Name $GpoName -Key $zoneKey -ValueName $ExamHubHost -ErrorAction SilentlyContinue) {
    if ($Cmd.ShouldProcess("$zoneKey\$ExamHubHost", 'Retirer de la GPO')) {
        Remove-GPRegistryValue -Name $GpoName -Key $zoneKey -ValueName $ExamHubHost | Out-Null
    }
}
if (-not $WhatIfPreference) {
    Write-Host "[OK] Parametres loopback, Gestionnaire des taches, USB, Edge et connexion automatique poses dans $GpoName." -ForegroundColor Green
}

# ---------- 6. Liaison a l'OU Salles-Examen UNIQUEMENT ----------
if ($LinkGpo) {
    $links = (Get-GPInheritance -Target $TargetOuDn).GpoLinks
    if (-not ($links | Where-Object { $_.DisplayName -eq $GpoName })) {
        if ($Cmd.ShouldProcess($TargetOuDn, "Lier la GPO $GpoName")) {
            New-GPLink -Name $GpoName -Target $TargetOuDn -LinkEnabled Yes | Out-Null
            Write-Host "[OK] GPO $GpoName liee a l'OU Salles-Examen." -ForegroundColor Green
        }
    } else {
        Write-Host "[--] GPO $GpoName deja liee a l'OU Salles-Examen." -ForegroundColor Yellow
    }
}

# ---------- 7. Preuves ----------
if (-not $WhatIfPreference) {
    New-Item -ItemType Directory -Path (Split-Path $ReportPath) -Force | Out-Null
    Get-GPOReport -Name $GpoName -ReportType Html -Path $ReportPath
    Write-Host "[OK] Rapport de la GPO : $ReportPath" -ForegroundColor Green
    (Get-GPInheritance -Target $TargetOuDn).GpoLinks | Select-Object DisplayName, Enabled, Enforced, Target | Format-Table -AutoSize
    Write-Host "A faire : sur DC-MUC 'repadmin /syncall /Ade' (sur DC01 : '/AdeP') pour repliquer la GPO sans attendre 15 minutes." -ForegroundColor Yellow
}
