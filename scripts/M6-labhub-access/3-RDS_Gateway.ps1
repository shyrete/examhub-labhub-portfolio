# 3-Configure-LabRdsGateway.ps1 - version corrigée du 07/12
param([string]$GroupName = "Lab-Students")

Import-Module ActiveDirectory, RemoteDesktopServices
$group = "$GroupName@LABS"    # format attendu par le lecteur RDS: Groupe@NETBIOS

# 0. Prérequis : le groupe AD et le service RD Gateway
if (-not (Get-ADGroup -Filter "Name -eq '$GroupName'")) {
    New-ADGroup -Name $GroupName -GroupScope Global -GroupCategory Security
    Write-Host "[OK] Groupe $GroupName créé." -ForegroundColor Green
}
Set-Service TSGateway -StartupType Automatic
Start-Service TSGateway

# 1. RD CAP : QUI peut passer par la passerelle
if (-not (Test-Path "RDS:\GatewayServer\CAP\LabHub-CAP")) {
    try {
        New-Item -Path "RDS:\GatewayServer\CAP" -Name "LabHub-CAP" -UserGroups $group -AuthMethod 1 -ErrorAction Stop | Out-Null
        Write-Host "[OK] CAP créée." -ForegroundColor Green
    } catch { Write-Host "[ERREUR] CAP : $($_.Exception.Message)" -ForegroundColor Red }
} else { Write-Host "[--] CAP déjà existante." -ForegroundColor Yellow }

# 2. RD RAP : VERS QUELLES machines (2 = toutes les machines du réseau des labs)
if (-not (Test-Path "RDS:\GatewayServer\RAP\LabHub-RAP")) {
    try {
        New-Item -Path "RDS:\GatewayServer\RAP" -Name "LabHub-RAP" -UserGroups $group -ComputerGroupType 2 -ErrorAction Stop | Out-Null
        Write-Host "[OK] RAP créée (port 3389 par défaut)." -ForegroundColor Green
    } catch { Write-Host "[ERREUR] RAP : $($_.Exception.Message)" -ForegroundColor Red }
} else { Write-Host "[--] RAP déjà existante." -ForegroundColor Yellow }

# 3. Vérification
Get-ChildItem RDS:\GatewayServer\CAP
Get-ChildItem RDS:\GatewayServer\RAP