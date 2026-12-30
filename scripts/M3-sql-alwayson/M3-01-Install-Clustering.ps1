# M3-01-Install-Clustering.ps1
# Mission M3 : installe le clustering de basculement sur les deux nœuds SQL.
# À lancer depuis ADMIN01 (pas depuis un nœud : il ne peut pas se redémarrer lui-même).
# Relançable sans risque : si c'est déjà installé, rien ne change.

$Nodes = 'EXSQL01','EXSQL02'

# 1. Outils de gestion du cluster sur ADMIN01 (pour Test-Cluster / New-Cluster)
Install-WindowsFeature RSAT-Clustering -IncludeAllSubFeature | Out-Null

foreach ($Node in $Nodes) {
    # 2. Installation de la fonctionnalité sur le nœud distant
    $Result = Invoke-Command -ComputerName $Node -ScriptBlock {
        Install-WindowsFeature Failover-Clustering -IncludeManagementTools
    }
    Write-Host ("{0} : Success={1}  Restart={2}  {3}" -f $Node, $Result.Success, $Result.RestartNeeded, $Result.ExitCode)

    # 3. Redémarrage seulement si Windows le demande, puis attente du retour de PowerShell
    if ($Result.RestartNeeded -eq 'Yes') {
        Write-Host "$Node redémarre..." -ForegroundColor Yellow
        Restart-Computer -ComputerName $Node -Force -Wait -For PowerShell -Timeout 600
        Write-Host "$Node est de retour." -ForegroundColor Green
    }
}

# 4. Vérification finale (preuve pour le rapport)
Invoke-Command -ComputerName $Nodes -ScriptBlock { Get-WindowsFeature Failover-Clustering } |
    ft PSComputerName, Name, InstallState