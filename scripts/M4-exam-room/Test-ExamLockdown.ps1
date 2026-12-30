<#
.SYNOPSIS
    M4 - Applique la GPO ExamRoomLockdown et rassemble les preuves sur un poste d'examen.
.DESCRIPTION
    1. Verifie qu'on est bien sur un poste EXAMPC*
    2. Ferme Edge (il ne relit ses strategies qu'au demarrage) et lance gpupdate
    3. Preuves : GPO appliquee (ordinateur + utilisateur), listes Edge, premier lancement masque, USB refuse
    4. Rapport HTML nomme d'apres le poste (C:\TFE-Preuves\M4-gpresult-<POSTE>.html)
#>
$poste = $env:COMPUTERNAME
if ($poste -notlike 'EXAMPC*') { Write-Warning "MAUVAISE MACHINE : $poste. Rien n'a ete fait." ; return }
Write-Host "Poste : $poste" -ForegroundColor Cyan

# 1. Edge ferme + strategies a jour
Stop-Process -Name msedge -Force -ErrorAction SilentlyContinue
gpupdate /force | Out-Null
Write-Host "[OK] Strategies mises a jour." -ForegroundColor Green

# 2. GPO appliquee cote ordinateur ET utilisateur (= bouclage de rappel actif)
gpresult /r /scope computer | Select-String 'ExamRoomLockdown|Salles-Examen'
gpresult /r /scope user     | Select-String 'ExamRoomLockdown'

# 3. Valeurs posees sur le poste
$edge = 'HKLM:\Software\Policies\Microsoft\Edge'
Get-ItemProperty "$edge\URLBlocklist", "$edge\URLAllowlist" | Select-Object PSChildName, '1' | Format-Table -AutoSize
[pscustomobject]@{
    HideFirstRunExperience = (Get-ItemProperty $edge).HideFirstRunExperience
    USB_Deny_All           = (Get-ItemProperty 'HKLM:\Software\Policies\Microsoft\Windows\RemovableStorageDevices').Deny_All
} | Format-List

# 4. Rapport HTML pour le rapport et la soutenance
New-Item -ItemType Directory C:\TFE-Preuves -Force | Out-Null
$rapport = "C:\TFE-Preuves\M4-gpresult-$poste.html"
gpresult /h $rapport /f | Out-Null
Write-Host "[OK] Rapport : $rapport" -ForegroundColor Green