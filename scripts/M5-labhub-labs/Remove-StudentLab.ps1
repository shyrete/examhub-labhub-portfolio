<#
.SYNOPSIS
    Supprime le lab d'un etudiant sur LABHOST01 (VM, switch prive, dossier).
.DESCRIPTION
    Ne touche jamais l'image de base (elle est en dehors du dossier du lab).
    Supporte -WhatIf : montre ce qui serait supprime sans rien supprimer.
.EXAMPLE
    .\Remove-StudentLab.ps1 -StudentId alice -Course ADDS -WhatIf
    .\Remove-StudentLab.ps1 -StudentId alice -Course ADDS
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [Parameter(Mandatory = $true)]
    [ValidatePattern('^[A-Za-z0-9]+$')]       # pas de * : sinon on supprimerait tous les labs
    [string]$StudentId,

    [Parameter(Mandatory = $true)]
    [ValidateSet('ADDS','NETSEC')]
    [string]$Course,

    [string]$WorkRoot = 'C:\VMs\STUDENT'
)

$ErrorActionPreference = 'Stop'

$LabPrefix  = "LAB_${StudentId}_${Course}"
$SwitchName = "SW_${LabPrefix}"
$LabFolder  = Join-Path -Path $WorkRoot -ChildPath $LabPrefix

$Vms = Get-VM -Name "${LabPrefix}-*" -ErrorAction SilentlyContinue
if (-not $Vms) { Write-Host "[--] Aucune VM $LabPrefix-* trouvee." -ForegroundColor Yellow }

foreach ($vm in $Vms) {
    if ($PSCmdlet.ShouldProcess($vm.Name, 'Arreter et supprimer la VM')) {
        if ($vm.State -ne 'Off') { Stop-VM -Name $vm.Name -Force -TurnOff }
        Remove-VM -Name $vm.Name -Force
        Write-Host "[OK] VM $($vm.Name) supprimee." -ForegroundColor Green
    }
}

if (Get-VMSwitch -Name $SwitchName -ErrorAction SilentlyContinue) {
    if ($PSCmdlet.ShouldProcess($SwitchName, 'Supprimer le switch prive')) {
        Remove-VMSwitch -Name $SwitchName -Force
        Write-Host "[OK] Switch $SwitchName supprime." -ForegroundColor Green
    }
}

if (Test-Path -Path $LabFolder) {
    if ($PSCmdlet.ShouldProcess($LabFolder, 'Supprimer le dossier du lab (disques differentiels)')) {
        Remove-Item -Path $LabFolder -Recurse -Force
        Write-Host "[OK] Dossier $LabFolder supprime." -ForegroundColor Green
    }
}

Write-Host "Lab traite : $LabPrefix" -ForegroundColor Yellow
