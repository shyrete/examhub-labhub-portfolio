<#
.SYNOPSIS
    Applique les ACL de port sur la carte "Access" des VM d'un etudiant (a lancer sur LABHOST01).
.DESCRIPTION
    Seule la RD Gateway (LABRDS01, 10.60.0.11) peut joindre la VM, et la VM ne peut joindre qu'elle.
    Tout le reste est bloque, en IPv4 ET en IPv6 : isolation entre etudiants et vers le reste du reseau.
    Les ACL visent UNIQUEMENT la carte Access : le trafic interne du lab (switch prive, ex. DC <-> SRV) reste libre.
    Hyper-V applique la regle la plus precise : l'autorisation /32 vers 10.60.0.11 l'emporte sur le blocage 0.0.0.0/0.
    Relancable : les anciennes ACL de la carte sont supprimees avant d'appliquer les nouvelles.
    Appele automatiquement a la fin de New-StudentLab.ps1.
.EXAMPLE
    .\Host_ACL.ps1 -StudentId alice
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidatePattern('^[A-Za-z0-9]+$')]       # pas de * : sinon les ACL toucheraient tous les labs
    [string]$StudentId,

    [string]$RdsGatewayIP = '10.60.0.11',
    [string]$AdapterName  = 'Access'
)

$ErrorActionPreference = 'Stop'

$vms = Get-VM -Name "LAB_${StudentId}_*" -ErrorAction SilentlyContinue
if (-not $vms) {
    Write-Warning "Aucune VM trouvee avec le prefixe LAB_${StudentId}_*."
    return
}

foreach ($vm in $vms) {
    $nic = Get-VMNetworkAdapter -VMName $vm.Name -Name $AdapterName -ErrorAction SilentlyContinue
    if (-not $nic) {
        Write-Warning "$($vm.Name) : pas de carte '$AdapterName', ACL non appliquees."
        continue
    }

    # 0. Remise a zero des ACL de cette carte uniquement
    Get-VMNetworkAdapterAcl -VMNetworkAdapter $nic | Remove-VMNetworkAdapterAcl

    # 1. Autoriser uniquement la RD Gateway
    Add-VMNetworkAdapterAcl -VMNetworkAdapter $nic -Direction Inbound  -Action Allow -RemoteIPAddress $RdsGatewayIP
    Add-VMNetworkAdapterAcl -VMNetworkAdapter $nic -Direction Outbound -Action Allow -RemoteIPAddress $RdsGatewayIP

    # 2. Bloquer tout le reste, IPv4 et IPv6
    foreach ($any in '0.0.0.0/0', '::/0') {
        Add-VMNetworkAdapterAcl -VMNetworkAdapter $nic -Direction Inbound  -Action Deny -RemoteIPAddress $any
        Add-VMNetworkAdapterAcl -VMNetworkAdapter $nic -Direction Outbound -Action Deny -RemoteIPAddress $any
    }

    Write-Host "[OK] ACL appliquees sur $($vm.Name) (carte $AdapterName) : seul $RdsGatewayIP autorise." -ForegroundColor Green
}

# Preuve : les regles en place
Get-VMNetworkAdapterAcl -VMName ($vms.Name) |
    Where-Object { $_.ParentAdapter.Name -eq $AdapterName } |
    Select-Object @{ n = 'VMName'; e = { $_.ParentAdapter.VMName } },
                  @{ n = 'Carte';  e = { $_.ParentAdapter.Name } },
                  Direction, Action, RemoteAddress |
    Sort-Object VMName, Direction, Action |
    Format-Table -AutoSize
