<#
.SYNOPSIS
    Diagnostique et repare la carte "Access" des VM d'un lab etudiant (a lancer sur LABHOST01).
.DESCRIPTION
    Pour chaque VM du lab :
      1. lit la MAC de la carte Access cote Hyper-V
      2. entre dans la VM (PowerShell Direct) et affiche ses cartes et ses IP (diagnostic)
      3. retrouve la carte Access par sa MAC, la renomme "Access", lui donne son IP fixe,
         active le Bureau a distance et sa regle de pare-feu
    Les IP suivent la meme regle que New-StudentLab.ps1 : 10.60.0.(100 + 2*(LabNumber-1)) puis +1.
    Ne supprime rien. Relancable.
.EXAMPLE
    .\Repair-StudentLabAccess.ps1 -StudentId Anna -Course ADDS -LabNumber 3
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][ValidatePattern('^[A-Za-z0-9]+$')][string]$StudentId,
    [Parameter(Mandatory = $true)][ValidateSet('ADDS','NETSEC')][string]$Course,
    [Parameter(Mandatory = $true)][ValidateRange(1, 50)][int]$LabNumber,
    [pscredential]$LocalCred,
    [hashtable]$Courses = @{
        ADDS   = @('DC', 'SRV')
        NETSEC = @('GW', 'SRV')
    }
)

$ErrorActionPreference = 'Stop'
if (-not $LocalCred) {
    $LocalCred = Get-Credential -UserName 'Administrator' -Message "Mot de passe admin local de l'image de base"
}

$LabPrefix = "LAB_${StudentId}_${Course}"
$VmRoles   = $Courses[$Course]
$FirstHost = 100 + 2 * ($LabNumber - 1)

for ($i = 0; $i -lt $VmRoles.Count; $i++) {
    $VmName = "${LabPrefix}-$($VmRoles[$i])"
    $Ip     = "10.60.0.$($FirstHost + $i)"
    $Mac    = (Get-VMNetworkAdapter -VMName $VmName -Name 'Access').MacAddress
    Write-Host "`n=== $VmName : carte Access MAC $Mac -> IP voulue $Ip ===" -ForegroundColor Cyan

    Invoke-Command -VMName $VmName -Credential $LocalCred -ArgumentList $Mac, $Ip -ScriptBlock {
        param($Mac, $Ip)
        Write-Host "Avant :" -ForegroundColor Yellow
        Get-NetAdapter | Select-Object Name, Status, MacAddress | Format-Table -AutoSize | Out-String | Write-Host
        Get-NetIPAddress -AddressFamily IPv4 | Where-Object InterfaceAlias -notlike '*Loopback*' |
            Select-Object InterfaceAlias, IPAddress, PrefixOrigin | Format-Table -AutoSize | Out-String | Write-Host

        $nic = Get-NetAdapter | Where-Object { ($_.MacAddress -replace '-', '') -eq $Mac }
        if (-not $nic) { throw "Aucune carte avec la MAC $Mac dans la VM." }
        if ($nic.Name -ne 'Access') { Rename-NetAdapter -Name $nic.Name -NewName 'Access' }

        if (-not (Get-NetIPAddress -InterfaceAlias 'Access' -AddressFamily IPv4 -IPAddress $Ip -ErrorAction SilentlyContinue)) {
            # retire l'adresse auto 169.254.x.x eventuelle, puis pose l'IP fixe
            Get-NetIPAddress -InterfaceAlias 'Access' -AddressFamily IPv4 -ErrorAction SilentlyContinue |
                Remove-NetIPAddress -Confirm:$false -ErrorAction SilentlyContinue
            New-NetIPAddress -InterfaceAlias 'Access' -IPAddress $Ip -PrefixLength 24 | Out-Null
        }
        Set-ItemProperty -Path 'HKLM:\System\CurrentControlSet\Control\Terminal Server' -Name fDenyTSConnections -Value 0
        Enable-NetFirewallRule -Group '@FirewallAPI.dll,-28752'

        Write-Host "Apres :" -ForegroundColor Green
        Get-NetIPAddress -InterfaceAlias 'Access' -AddressFamily IPv4 |
            Select-Object InterfaceAlias, IPAddress, PrefixLength | Format-Table -AutoSize | Out-String | Write-Host
    }
}
