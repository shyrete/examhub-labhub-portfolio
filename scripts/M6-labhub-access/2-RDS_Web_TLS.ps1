# 2-RDS_Web_TLS.ps1
# Exécuter sur LABRDS01 en Administrateur (compte LABS\Administrator)

param(
    [string]$BrokerFqdn       = "LABRDS01.labs.eubs.lab",
    [string]$ExternalFqdn     = "labhub.eubs.lab",
    [string]$PublicWanIP      = "10.2.6.242",
    [string]$CertPath         = "C:\LABRDS01.pfx",
    [securestring]$CertPassword
)

# 0. Prérequis : TLS 1.2, WinRM et rôle Session Host (requis par New-RDSessionDeployment)
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
Enable-PSRemoting -Force -ErrorAction SilentlyContinue | Out-Null

$rdServer = Get-WindowsFeature -Name RDS-RD-Server
if (-not $rdServer.Installed) {
    Write-Host "[!] Installation du rôle RDS-RD-Server (redémarrage requis)..." -ForegroundColor Yellow
    Install-WindowsFeature -Name RDS-RD-Server -IncludeManagementTools -Restart
    exit
}

Import-Module RemoteDesktop

Write-Host "1. Création du déploiement RDS..." -ForegroundColor Cyan
if (-not (Get-RDServer -ConnectionBroker $BrokerFqdn -ErrorAction SilentlyContinue)) {
    New-RDSessionDeployment -ConnectionBroker $BrokerFqdn -WebAccessServer $BrokerFqdn -SessionHost $BrokerFqdn
    Add-RDServer -Server $BrokerFqdn -Role "RDS-GATEWAY" -ConnectionBroker $BrokerFqdn -GatewayExternalFqdn $ExternalFqdn
    Write-Host "[OK] Déploiement RDS créé." -ForegroundColor Green
} else {
    Write-Host "[--] Déploiement RDS déjà existant." -ForegroundColor Yellow
}

Write-Host "2. Génération et application du certificat TLS..." -ForegroundColor Cyan
if (-not $CertPassword) { $CertPassword = Read-Host -AsSecureString 'Mot de passe du fichier PFX' }
$pwd = $CertPassword
$cert = New-SelfSignedCertificate -DnsName $ExternalFqdn, $BrokerFqdn, $PublicWanIP -CertStoreLocation "cert:\LocalMachine\My"
Export-PfxCertificate -Cert $cert -FilePath $CertPath -Password $pwd | Out-Null

Set-RDCertificate -Role RDGateway    -ImportPath $CertPath -Password $pwd -ConnectionBroker $BrokerFqdn -Force
Set-RDCertificate -Role RDWebAccess  -ImportPath $CertPath -Password $pwd -ConnectionBroker $BrokerFqdn -Force
Set-RDCertificate -Role RDPublishing -ImportPath $CertPath -Password $pwd -ConnectionBroker $BrokerFqdn -Force
Write-Host "[OK] Certificat TLS appliqué aux rôles RDS." -ForegroundColor Green

Write-Host "3. Installation et publication du client HTML5 (RD Web Client)..." -ForegroundColor Cyan
try {
    Install-PackageProvider -Name NuGet -MinimumVersion 2.8.5.201 -Force -ErrorAction Stop | Out-Null
    Install-Module -Name PowerShellGet -Force -AllowClobber -ErrorAction SilentlyContinue
    Import-Module PowerShellGet -Force -ErrorAction SilentlyContinue
    Install-Module -Name RDWebClientManagement -Force -AllowClobber -ErrorAction Stop
    Import-Module RDWebClientManagement -Force -ErrorAction Stop

    Install-RDWebClientPackage
    Import-RDWebClientBrokerCert -Path $CertPath -Password $pwd
    Publish-RDWebClientPackage -Type Production -Latest
    Write-Host "[OK] RD Web Client (HTML5) prêt sur : https://$PublicWanIP/RDWeb/webclient/" -ForegroundColor Green
} catch {
    Write-Host "[!] Impossible d'installer RDWebClientManagement (hors-ligne ou PSGallery bloquée) : $($_.Exception.Message)" -ForegroundColor Yellow
    Write-Host "[OK] Portail RD Web classique disponible sur : https://$PublicWanIP/RDWeb/" -ForegroundColor Green
}