<#
.SYNOPSIS
    Prepare un poste etudiant pour se connecter a LabHub via la passerelle RD (M6).
.DESCRIPTION
    1. Ajoute labhub.eubs.lab -> 10.2.6.242 dans le fichier hosts (pas de DNS cote etudiant)
    2. Recupere le certificat presente par la passerelle en HTTPS (port 443)
    3. Compare son empreinte avec celle lue sur LABRDS01 (Get-RDCertificate)
    4. Importe le certificat dans "Autorites de certification racines de confiance" (ordinateur)
       UNIQUEMENT si l'empreinte correspond (protection contre l'homme du milieu)
    A lancer en administrateur. Relancable.
.PARAMETER ExpectedThumbprint
    Empreinte du certificat de la passerelle, lue sur LABRDS01 avec Get-RDCertificate.
.EXAMPLE
    .\Set-LabHubClient.ps1 -ExpectedThumbprint A3D409E115F324697AAB980EBCF3BAF6B6D7F61D
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidatePattern('^[0-9A-Fa-f]{40}$')]
    [string]$ExpectedThumbprint,

    [string]$GatewayName = 'labhub.eubs.lab',
    [string]$GatewayIP   = '10.2.6.242',
    [string]$CerPath     = 'C:\Temp\labhub.cer'
)

$ErrorActionPreference = 'Stop'
Write-Host "Poste : $(hostname)" -ForegroundColor Cyan

# ---------- 1. Fichier hosts ----------
$hosts = "$env:windir\System32\drivers\etc\hosts"
if (-not (Select-String -Path $hosts -Pattern ([regex]::Escape($GatewayName)) -Quiet)) {
    Add-Content -Path $hosts -Value "`r`n$GatewayIP`t$GatewayName"
    Write-Host "[OK] $GatewayName -> $GatewayIP ajoute au fichier hosts." -ForegroundColor Green
} else {
    Write-Host "[--] $GatewayName deja present dans le fichier hosts." -ForegroundColor Yellow
}
Get-Content $hosts | Select-String ([regex]::Escape($GatewayName))

$t = Test-NetConnection $GatewayName -Port 443 -WarningAction SilentlyContinue
if (-not $t.TcpTestSucceeded) { throw "Port 443 de $GatewayName injoignable : verifier la redirection de port sur RTR-LAB." }
Write-Host "[OK] $GatewayName ($($t.RemoteAddress)) repond sur le port 443." -ForegroundColor Green

# ---------- 2. Certificat presente par la passerelle ----------
# { $true } : on accepte le certificat le temps de le lire ; la verification est faite a l'etape 3
$tcp = New-Object System.Net.Sockets.TcpClient($GatewayName, 443)
$ssl = New-Object System.Net.Security.SslStream($tcp.GetStream(), $false, { $true })
try {
    $ssl.AuthenticateAsClient($GatewayName)
    $cert = New-Object System.Security.Cryptography.X509Certificates.X509Certificate2($ssl.RemoteCertificate)
} finally {
    $ssl.Dispose(); $tcp.Close()
}
$cert | Select-Object Subject, Thumbprint, NotAfter | Format-List

# ---------- 3. Comparaison des empreintes ----------
if ($cert.Thumbprint -ne $ExpectedThumbprint.ToUpper()) {
    throw "Empreinte DIFFERENTE de celle de LABRDS01 : certificat NON importe (possible homme du milieu)."
}
Write-Host "[OK] Empreinte identique a celle de LABRDS01." -ForegroundColor Green

# ---------- 4. Import dans les racines de confiance (ordinateur) ----------
New-Item -ItemType Directory -Path (Split-Path $CerPath) -Force | Out-Null
Export-Certificate -Cert $cert -FilePath $CerPath | Out-Null
Import-Certificate -FilePath $CerPath -CertStoreLocation Cert:\LocalMachine\Root | Out-Null
Get-ChildItem Cert:\LocalMachine\Root | Where-Object Thumbprint -eq $cert.Thumbprint |
    Select-Object Subject, Thumbprint, NotAfter | Format-List
Write-Host "[OK] Certificat importe : le poste fait confiance a $GatewayName." -ForegroundColor Green