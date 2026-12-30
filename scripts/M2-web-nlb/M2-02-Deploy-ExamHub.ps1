# M2-02-Deploy-ExamHub.ps1
# Mission M2 : déploie l'application ExamHub sur EXWEB01 et EXWEB02.
# À lancer depuis ADMIN01. Prérequis : M2-01 (IIS) et M3-04 (base + écouteur EXSQL-LST).
# Décision du 08/12 : une copie du site sur CHAQUE serveur web (pas de partage commun),
# pour que chaque serveur reste autonome si l'autre tombe.
# Relançable : /MIR remet la copie à l'identique, la configuration IIS est vérifiée avant d'être créée.

$WebServers = 'EXWEB01','EXWEB02'
$AppAccount = 'CORP\gmsaExamHub$'        # plan B : 'CORP\svc-examhub' (mot de passe à saisir dans IIS)
$SiteName   = 'ExamHub'
$SitePath   = 'C:\inetpub\ExamHub'
$Source     = Join-Path (Split-Path $PSScriptRoot -Parent) 'ExamHub\web'

if (-not (Test-Path "$Source\web.config")) { throw "Dossier source introuvable : $Source" }

foreach ($Server in $WebServers) {
    # 1. Copie des fichiers par le partage administratif C$ (robocopy /MIR = miroir exact)
    robocopy $Source "\\$Server\C$\inetpub\ExamHub" /MIR /R:2 /W:2 /NFL /NDL /NJH /NJS | Out-Null
    if ($LASTEXITCODE -ge 8) { throw "robocopy a échoué vers $Server (code $LASTEXITCODE)" }
    Write-Host "$Server : fichiers copiés." -ForegroundColor Green

    # 2. Configuration IIS sur le serveur
    Invoke-Command -ComputerName $Server -ArgumentList $SiteName, $SitePath, $AppAccount -ScriptBlock {
        param($SiteName, $SitePath, $AppAccount)
        Import-Module WebAdministration

        # 2a. Droits NTFS : le compte de l'application peut LIRE le site, rien de plus (moindre privilège)
        icacls $SitePath /grant "${AppAccount}:(OI)(CI)RX" | Out-Null

        # 2b. Pool d'applications .NET 4 sous le gMSA : mot de passe vide, c'est AD qui le gère
        if (-not (Test-Path "IIS:\AppPools\$SiteName")) { New-WebAppPool -Name $SiteName | Out-Null }
        Set-ItemProperty "IIS:\AppPools\$SiteName" -Name managedRuntimeVersion -Value 'v4.0'
        Set-ItemProperty "IIS:\AppPools\$SiteName" -Name processModel `
            -Value @{ identityType = 'SpecificUser'; userName = $AppAccount; password = '' }

        # 2c. Le site par défaut occupe le port 80 : on l'arrête (sans le supprimer)
        if (Test-Path 'IIS:\Sites\Default Web Site') {
            Stop-Website -Name 'Default Web Site'
            Set-ItemProperty 'IIS:\Sites\Default Web Site' -Name serverAutoStart -Value $false
        }

        # 2d. Le site ExamHub sur le port 80 (HTTPS ajouté à l'étape certificat)
        if (-not (Test-Path "IIS:\Sites\$SiteName")) {
            New-Website -Name $SiteName -PhysicalPath $SitePath -ApplicationPool $SiteName -Port 80 | Out-Null
        }

        # 2e. Pas d'accès anonyme, authentification Windows activée
        $Auth = 'system.webServer/security/authentication'
        Set-WebConfigurationProperty -PSPath 'MACHINE/WEBROOT/APPHOST' -Location $SiteName `
            -Filter "$Auth/anonymousAuthentication" -Name enabled -Value $false
        Set-WebConfigurationProperty -PSPath 'MACHINE/WEBROOT/APPHOST' -Location $SiteName `
            -Filter "$Auth/windowsAuthentication" -Name enabled -Value $true

        # 2f. (Re)démarrage pour prendre la configuration
        if ((Get-WebAppPoolState -Name $SiteName).Value -eq 'Started') { Restart-WebAppPool -Name $SiteName }
        else { Start-WebAppPool -Name $SiteName }
        Start-Website -Name $SiteName
        Write-Host "$env:COMPUTERNAME : site $SiteName configuré." -ForegroundColor Green
    }
}

# 3. Vérification : chaque serveur répond, avec l'authentification Windows de l'admin connecté
$WebServers | ForEach-Object {
    $S = $_     # dans catch, $_ devient l'erreur : on garde le nom du serveur
    try {
        $R = Invoke-WebRequest "http://$S/" -UseDefaultCredentials -UseBasicParsing
        [pscustomobject]@{ Serveur = $S; Statut = $R.StatusCode }
    } catch {
        [pscustomobject]@{ Serveur = $S; Statut = $_.Exception.Message }
    }
} | Format-Table -AutoSize
