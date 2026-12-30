<#
.SYNOPSIS
    Cree le lab d'un etudiant sur LABHOST01 (M5).
.DESCRIPTION
    - Un switch prive par lab : trafic interne au lab (ex. DC <-> SRV)
    - Une 2e carte "Access" par VM sur le switch externe LAB-Access, avec une IP fixe
      10.60.0.100 a .199 : LABRDS01 (RD Gateway) peut joindre la VM en RDP
    - Disques differentiels sur une image de base en lecture seule
    - Bureau a distance active dans la VM (cle de registre + regle de pare-feu)
    - Appelle Host_ACL.ps1 a la fin : un lab n'existe jamais sans ses ACL
    - Relancable : une VM qui existe deja est ignoree
    Prerequis : 0-New-LabAccessSwitch.ps1 deja lance, BASESRV2025.vhdx copie dans LABHOST01.
.PARAMETER LabNumber
    Numero du lab (1 a 50). Chaque lab recoit 2 IP : 10.60.0.(100 + 2*(n-1)) et la suivante.
    Lab 1 -> .100/.101 ; lab 2 -> .102/.103 ; ... ; lab 50 -> .198/.199
.EXAMPLE
    .\New-StudentLab.ps1 -StudentId alice -Course ADDS -LabNumber 1
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidatePattern('^[A-Za-z0-9]+$')]
    [string]$StudentId,

    [Parameter(Mandatory = $true)]
    [ValidateSet('ADDS','NETSEC')]          # si on ajoute un cours : l'ajouter ICI et dans $Courses
    [string]$Course,

    [Parameter(Mandatory = $true)]
    [ValidateRange(1, 50)]
    [int]$LabNumber,

    [pscredential]$LocalCred,

    [string]$BaseVhdPath  = 'C:\VMs\BASE\BASESRV2025.vhdx',
    [string]$WorkRoot     = 'C:\VMs\STUDENT',
    [string]$AccessSwitch = 'LAB-Access',
    [long]$RamPerVm       = 2GB,
    [int]$CpuPerVm        = 2,
    [hashtable]$Courses   = @{
        ADDS   = @('DC', 'SRV')
        NETSEC = @('GW', 'SRV')
    }
)

$ErrorActionPreference = 'Stop'

# ---------- 1. Verifications avant de toucher a quoi que ce soit ----------
if (-not $Courses.ContainsKey($Course)) { throw "Cours inconnu : $Course" }
$VmRoles = $Courses[$Course]
if ($VmRoles.Count -gt 2) { throw "Le plan d'adressage prevoit 2 VM par lab maximum." }

if (-not (Test-Path -Path $BaseVhdPath)) {
    throw "VHDX de base introuvable : $BaseVhdPath (copier BASESRV2025.vhdx dans LABHOST01)"
}
$sw = Get-VMSwitch -Name $AccessSwitch -ErrorAction SilentlyContinue
if (-not $sw) {
    throw "Switch $AccessSwitch introuvable : lancer d'abord 0-New-LabAccessSwitch.ps1"
}
if ($sw.SwitchType -ne 'External') {
    throw "Switch $AccessSwitch est $($sw.SwitchType) : il doit etre External (sinon LABRDS01 ne joint pas les VM). Relancer 0-New-LabAccessSwitch.ps1"
}
$AclScript = Join-Path -Path $PSScriptRoot -ChildPath 'Host_ACL.ps1'
if (-not (Test-Path -Path $AclScript)) { throw "Host_ACL.ps1 introuvable a cote de ce script." }

$FreeRam = (Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory * 1KB
if ($FreeRam -lt ($RamPerVm * $VmRoles.Count)) {
    throw ("RAM libre insuffisante : {0:N1} Go libres, {1:N1} Go necessaires." -f ($FreeRam / 1GB), ($RamPerVm * $VmRoles.Count / 1GB))
}

# IP du lab : 2 adresses consecutives a partir de .100
$FirstHost = 100 + 2 * ($LabNumber - 1)
$LabIPs    = @(0..($VmRoles.Count - 1) | ForEach-Object { "10.60.0.$($FirstHost + $_)" })
foreach ($ip in $LabIPs) {
    if (Test-Connection -ComputerName $ip -Count 1 -Quiet) {
        throw "L'adresse $ip repond deja : numero de lab $LabNumber deja utilise ?"
    }
}

if (-not $LocalCred) {
    $LocalCred = Get-Credential -UserName 'Administrator' -Message "Mot de passe admin local de l'image de base"
}

# Image de base en lecture seule : les disques differentiels ne doivent jamais la modifier
if ((Get-ItemProperty -Path $BaseVhdPath).IsReadOnly -eq $false) {
    Set-ItemProperty -Path $BaseVhdPath -Name IsReadOnly -Value $true
}

# ---------- 2. Switch prive du lab ----------
$LabPrefix  = "LAB_${StudentId}_${Course}"
$SwitchName = "SW_${LabPrefix}"
$LabFolder  = Join-Path -Path $WorkRoot -ChildPath $LabPrefix
New-Item -ItemType Directory -Path $LabFolder -Force | Out-Null

if (-not (Get-VMSwitch -Name $SwitchName -ErrorAction SilentlyContinue)) {
    New-VMSwitch -Name $SwitchName -SwitchType Private | Out-Null
    Write-Host "[OK] Switch prive $SwitchName cree." -ForegroundColor Green
}

# ---------- 3. VM du lab ----------
for ($i = 0; $i -lt $VmRoles.Count; $i++) {
    $VmName   = "${LabPrefix}-$($VmRoles[$i])"
    $Ip       = $LabIPs[$i]
    $VmFolder = Join-Path -Path $LabFolder -ChildPath $VmName
    $DiffVhd  = Join-Path -Path $VmFolder -ChildPath "${VmName}.vhdx"

    if (Get-VM -Name $VmName -ErrorAction SilentlyContinue) {
        Write-Host "[--] $VmName existe deja : ignoree." -ForegroundColor Yellow
        continue
    }

    New-Item -ItemType Directory -Path $VmFolder -Force | Out-Null
    New-VHD -Path $DiffVhd -ParentPath $BaseVhdPath -Differencing | Out-Null

    New-VM -Name $VmName -MemoryStartupBytes $RamPerVm -Path $VmFolder `
           -VHDPath $DiffVhd -SwitchName $SwitchName -Generation 2 | Out-Null
    Set-VMProcessor -VMName $VmName -Count $CpuPerVm
    Set-VM -Name $VmName -AutomaticCheckpointsEnabled $false -Notes "Lab etudiant $StudentId / $Course / $Ip"

    # Carte "Access" : la seule porte vers la RD Gateway
    Add-VMNetworkAdapter -VMName $VmName -Name 'Access' -SwitchName $AccessSwitch
    Start-VM -Name $VmName
    Write-Host "[OK] $VmName creee et demarree." -ForegroundColor Green

    # Configuration dans la VM par PowerShell Direct.
    # L'image sysprep redemarre au premier boot : on reessaie jusqu'a 10 fois (5 minutes).
    $done = $false
    for ($try = 1; $try -le 10 -and -not $done; $try++) {
        Start-Sleep -Seconds 30
        # Adresse MAC de la carte Access : relue a CHAQUE essai, car juste apres Start-VM
        # Hyper-V peut encore renvoyer 000000000000 (MAC dynamique pas encore attribuee)
        $Mac = (Get-VMNetworkAdapter -VMName $VmName -Name 'Access').MacAddress
        if ($Mac -eq '000000000000') {
            Write-Host "  ... $VmName : MAC de la carte Access pas encore attribuee (essai $try/10)" -ForegroundColor DarkGray
            continue
        }
        try {
            Invoke-Command -VMName $VmName -Credential $LocalCred -ErrorAction Stop -ArgumentList $Mac, $Ip -ScriptBlock {
                param($Mac, $Ip)
                $nic = Get-NetAdapter | Where-Object { ($_.MacAddress -replace '-', '') -eq $Mac }
                if (-not $nic) { throw "Carte Access introuvable dans la VM." }
                if ($nic.Name -ne 'Access') { Rename-NetAdapter -Name $nic.Name -NewName 'Access' }
                if (-not (Get-NetIPAddress -InterfaceAlias 'Access' -IPAddress $Ip -ErrorAction SilentlyContinue)) {
                    New-NetIPAddress -InterfaceAlias 'Access' -IPAddress $Ip -PrefixLength 24 | Out-Null
                }
                # Bureau a distance : active + regle de pare-feu (nom de groupe independant de la langue)
                Set-ItemProperty -Path 'HKLM:\System\CurrentControlSet\Control\Terminal Server' -Name fDenyTSConnections -Value 0
                Enable-NetFirewallRule -Group '@FirewallAPI.dll,-28752'
            }
            $done = $true
            Write-Host "[OK] $VmName : carte Access = $Ip, Bureau a distance actif." -ForegroundColor Green
        } catch {
            Write-Host "  ... $VmName pas encore prete (essai $try/10)" -ForegroundColor DarkGray
        }
    }
    if (-not $done) { Write-Warning "$VmName : configuration impossible apres 5 minutes. Verifier la console de la VM." }
}

# ---------- 4. ACL : seul LABRDS01 peut joindre les VM du lab ----------
& $AclScript -StudentId $StudentId

# ---------- 5. Resume ----------
Write-Host "`nLab cree : $LabPrefix (switch prive $SwitchName)" -ForegroundColor Green
Get-VM -Name "${LabPrefix}-*" | Select-Object Name, State, @{ n = 'RAM (Go)'; e = { $_.MemoryStartup / 1GB } }, Notes |
    Format-Table -AutoSize
