<#
.SYNOPSIS
    Cree (ou convertit) le switch EXTERNE LAB-Access dans LABHOST01.
.DESCRIPTION
    Les VM etudiantes ont 2 cartes :
      - une carte sur le switch prive du lab (trafic interne DC <-> SRV)
      - une carte "Access" sur LAB-Access, pour que LABRDS01 (RD Gateway, 10.60.0.11) puisse les joindre.
    LAB-Access DOIT etre Externe : un switch Interne ne relie que LABHOST01 et ses VM,
    LABRDS01 (qui est en dehors de LABHOST01) ne pourrait jamais joindre les VM etudiantes.

    - Si LAB-Access existe deja en Interne/Prive : il est CONVERTI en Externe (les VM restent connectees).
    - La configuration IP de la carte reseau de LABHOST01 (10.60.0.20, passerelle, DNS) est sauvegardee
      avant, puis reappliquee sur "vEthernet (LAB-Access)" si Hyper-V ne l'a pas deplacee lui-meme.
    Prerequis : role Hyper-V installe dans LABHOST01, MAC spoofing actif sur LABHOST01 (OK le 07/12).
    ATTENTION : coupure reseau de LABHOST01 de quelques secondes.
                A lancer depuis la console Hyper-V (Connexion a un ordinateur virtuel), PAS en RDP.
.EXAMPLE
    .\0-New-LabAccessSwitch.ps1
    .\0-New-LabAccessSwitch.ps1 -NetAdapterName "LAB-Servers"
#>
[CmdletBinding()]
param(
    [string]$SwitchName = 'LAB-Access',
    [string]$NetAdapterName          # vide = detection automatique de la carte active de LABHOST01
)

$ErrorActionPreference = 'Stop'

# ---------- 1. Deja bon ? ----------
$existing = Get-VMSwitch -Name $SwitchName -ErrorAction SilentlyContinue
if ($existing -and $existing.SwitchType -eq 'External') {
    Write-Host "[--] $SwitchName est deja Externe : rien a faire." -ForegroundColor Yellow
    Get-VMSwitch -Name $SwitchName | Format-Table Name, SwitchType, NetAdapterInterfaceDescription -AutoSize
    return
}

# ---------- 2. La carte reseau de LABHOST01 ----------
if (-not $NetAdapterName) {
    $nic = Get-NetAdapter | Where-Object { $_.Status -eq 'Up' -and $_.Name -notlike 'vEthernet*' } | Select-Object -First 1
    if (-not $nic) { throw "Aucune carte reseau active trouvee (hors vEthernet)." }
    $NetAdapterName = $nic.Name
}
Write-Host "Carte reseau utilisee : $NetAdapterName" -ForegroundColor Cyan

# ---------- 3. Sauvegarde de sa configuration IP ----------
$ip  = Get-NetIPAddress -InterfaceAlias $NetAdapterName -AddressFamily IPv4 -ErrorAction SilentlyContinue |
       Where-Object { $_.IPAddress -notlike '169.254.*' } | Select-Object -First 1
if (-not $ip) { throw "Pas d'adresse IPv4 sur '$NetAdapterName' : impossible de la sauvegarder. Verifier la carte." }
$gw  = (Get-NetIPConfiguration -InterfaceAlias $NetAdapterName).IPv4DefaultGateway.NextHop
$dns = (Get-DnsClientServerAddress -InterfaceAlias $NetAdapterName -AddressFamily IPv4).ServerAddresses
Write-Host ("Sauvegarde : IP {0}/{1}  passerelle {2}  DNS {3}" -f $ip.IPAddress, $ip.PrefixLength, $gw, ($dns -join ', ')) -ForegroundColor Cyan

# ---------- 4. Creation ou conversion en Externe ----------
Write-Host "[!!] Coupure reseau de LABHOST01 pendant quelques secondes..." -ForegroundColor Yellow
if ($existing) {
    $oldType = "$($existing.SwitchType)"      # copie du texte AVANT la conversion
    Set-VMSwitch -Name $SwitchName -NetAdapterName $NetAdapterName -AllowManagementOS $true
    Write-Host "[OK] $SwitchName converti de $oldType en Externe." -ForegroundColor Green
} else {
    New-VMSwitch -Name $SwitchName -NetAdapterName $NetAdapterName -AllowManagementOS $true | Out-Null
    Write-Host "[OK] $SwitchName cree en Externe." -ForegroundColor Green
}
Start-Sleep -Seconds 5

# ---------- 5. L'IP de LABHOST01 doit etre sur vEthernet (LAB-Access) ----------
# Hyper-V peut nommer la carte "vEthernet (LAB-Access) 2" si une ancienne existait : on cherche "vEthernet (LAB-Access)*"
$vAdapter = Get-NetAdapter -Name "vEthernet ($SwitchName)*" | Where-Object Status -eq 'Up' | Select-Object -First 1
if (-not $vAdapter) { throw "Carte vEthernet ($SwitchName) introuvable apres la creation du switch." }
$vAlias = $vAdapter.Name
if (Get-NetIPAddress -AddressFamily IPv4 -IPAddress $ip.IPAddress -ErrorAction SilentlyContinue |
        Where-Object InterfaceAlias -like "vEthernet ($SwitchName)*") {
    Write-Host "[OK] Hyper-V a deplace l'IP $($ip.IPAddress) sur '$vAlias'." -ForegroundColor Green
} else {
    # On retire l'adresse auto (169.254.x.x) puis on remet la configuration sauvegardee
    Get-NetIPAddress -InterfaceAlias $vAlias -AddressFamily IPv4 -ErrorAction SilentlyContinue |
        Remove-NetIPAddress -Confirm:$false -ErrorAction SilentlyContinue
    $params = @{ InterfaceAlias = $vAlias; IPAddress = $ip.IPAddress; PrefixLength = $ip.PrefixLength }
    if ($gw) { $params.DefaultGateway = $gw }
    New-NetIPAddress @params -ErrorAction Stop | Out-Null
    if ($dns) { Set-DnsClientServerAddress -InterfaceAlias $vAlias -ServerAddresses $dns }
    Write-Host "[OK] IP $($ip.IPAddress)/$($ip.PrefixLength) reappliquee sur '$vAlias'." -ForegroundColor Green
}

# ---------- 6. Verification ----------
Get-VMSwitch -Name $SwitchName | Format-Table Name, SwitchType, NetAdapterInterfaceDescription -AutoSize
Get-NetIPAddress -AddressFamily IPv4 | Where-Object InterfaceAlias -notlike '*Loopback*' |
    Select-Object InterfaceAlias, IPAddress, PrefixLength | Format-Table -AutoSize
if ($gw) {
    if (Test-Connection -ComputerName $gw -Count 2 -Quiet) {
        Write-Host "[OK] La passerelle $gw repond." -ForegroundColor Green
    } else {
        Write-Warning "La passerelle $gw ne repond pas. Verifier le MAC spoofing de LABHOST01 sur l'hote PC 2."
    }
}
