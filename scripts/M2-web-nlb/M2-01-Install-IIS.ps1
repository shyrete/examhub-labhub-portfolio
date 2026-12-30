# M2-01-Install-IIS.ps1
# Mission M2 : installe IIS, ASP.NET 4.8, l'authentification Windows et NLB sur les deux serveurs web.
# À lancer depuis ADMIN01 (même modèle que M3-01). Prérequis : M3-03 (gMSA) déjà lancé.
# Relançable sans risque : si c'est déjà installé, rien ne change.

$WebServers = 'EXWEB01','EXWEB02'
$Gmsa       = 'gmsaExamHub'
$Features   = 'Web-Server',          # IIS
              'Web-Asp-Net45',       # ASP.NET 4.8 (le code api.ashx de l'application)
              'Web-Windows-Auth',    # authentification Windows (SSO, pas de 2e mot de passe)
              'Web-Mgmt-Console',    # console IIS (pour les captures)
              'NLB',                 # équilibrage de charge réseau
              'RSAT-AD-PowerShell'   # pour Install-ADServiceAccount (gMSA)

# 1. Gestionnaire NLB sur ADMIN01 (pour créer et surveiller le cluster NLB à distance)
Install-WindowsFeature RSAT-NLB | Out-Null

foreach ($Server in $WebServers) {
    # 2. Installation des rôles sur le serveur distant
    $Result = Invoke-Command -ComputerName $Server -ArgumentList (,$Features) -ScriptBlock {
        param($Features)
        Install-WindowsFeature $Features -IncludeManagementTools
    }
    Write-Host ("{0} : Success={1}  Restart={2}  {3}" -f $Server, $Result.Success, $Result.RestartNeeded, $Result.ExitCode)

    # 3. Redémarrage seulement si Windows le demande
    if ($Result.RestartNeeded -eq 'Yes') {
        Write-Host "$Server redémarre..." -ForegroundColor Yellow
        Restart-Computer -ComputerName $Server -Force -Wait -For PowerShell -Timeout 600
        Write-Host "$Server est de retour." -ForegroundColor Green
    }
}

# 4. Le gMSA sur chaque serveur web : le serveur récupère son mot de passe auprès d'AD.
#    Test-ADServiceAccount = True -> IIS pourra utiliser le compte.
#    Si "accès refusé" à distance (double saut), lancer ces 2 lignes dans la console du serveur.
Invoke-Command -ComputerName $WebServers -ArgumentList $Gmsa -ScriptBlock {
    param($Gmsa)
    try { Install-ADServiceAccount $Gmsa -ErrorAction Stop } catch { Write-Host "$env:COMPUTERNAME : $($_.Exception.Message)" -ForegroundColor Yellow }
    [pscustomobject]@{ gMSA = $Gmsa; Utilisable = (Test-ADServiceAccount $Gmsa) }
} | Format-Table PSComputerName, gMSA, Utilisable

# 5. Vérification finale (preuve pour le rapport)
Invoke-Command -ComputerName $WebServers -ArgumentList (,$Features) -ScriptBlock {
    param($Features)
    Get-WindowsFeature $Features
} | Format-Table PSComputerName, Name, InstallState
