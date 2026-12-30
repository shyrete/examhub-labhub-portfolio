# 1-Install-LabRdsRoles.ps1
# Exécuter sur LABRDS01 (membre du domaine labs.eubs.lab) en Administrateur

Write-Host "Installation des rôles RDS (Gateway, Web Access, Connection Broker)..." -ForegroundColor Cyan

$result = Install-WindowsFeature -Name RDS-Connection-Broker, RDS-Web-Access, RDS-Gateway -IncludeManagementTools

if ($result.Success) {
    Write-Host "[OK] Rôles RDS installés avec succès." -ForegroundColor Green
    if ($result.RestartNeeded -eq 'Yes') {
        Write-Warning "Un redémarrage de LABRDS01 est nécessaire avant de lancer 2-Configure-LabRdsWeb.ps1."
    }
} else {
    Write-Error "Échec de l'installation des rôles RDS."
}