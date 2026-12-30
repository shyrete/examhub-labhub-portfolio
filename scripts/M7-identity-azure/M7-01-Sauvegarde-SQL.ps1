<#
.SYNOPSIS
    M7 - Sauvegarde SQL de la base ExamHub (groupe de disponibilite AG-ExamHub).

.DESCRIPTION
    A lancer depuis ADMIN01 (PowerShell en administrateur, CORP\Administrator,
    module SqlServer deja installe le 08/12).
    Script relancable : il ne recree pas ce qui existe deja. Il ne supprime rien.

    Ce qu'il fait, sur EXSQL01 ET EXSQL02 :
      1. Dossier C:\SQLBackup + droit d'ecriture pour le service SQL (NT SERVICE\MSSQLSERVER)
      2. Deux travaux SQL Server Agent :
         - "ExamHub - Sauvegarde complete" : tous les jours a 22:00
         - "ExamHub - Sauvegarde du journal" : toutes les 30 minutes
         Chaque travail verifie d'abord s'il tourne sur le REPLICA PRINCIPAL :
         sur le secondaire, il ne fait rien. Apres un basculement, c'est
         automatiquement le nouveau principal qui sauvegarde.
      3. Lance une sauvegarde complete tout de suite (preuve) et affiche l'historique.

    Pourquoi le journal toutes les 30 min : la base est en mode de recuperation
    COMPLET (obligatoire pour un groupe de disponibilite). Sans sauvegarde du
    journal, le fichier .ldf grossit sans fin.
    Pourquoi seulement le principal : un groupe de disponibilite DE BASE (edition
    Standard) n'autorise pas les sauvegardes sur le secondaire.

.NOTES
    TFE EU ExamHub - Mission M7 (sauvegarde SQL) - Shyrete
    v1 - 09/12/2026 - non testee sur le labo : lire les erreurs calmement.
    Limite de labo : sauvegarde sur le disque local du serveur. En production :
    copie hors du serveur (partage, Azure Blob "BACKUP TO URL" ou Azure Backup)
    et nettoyage des anciens fichiers (regle 3-2-1).
#>

$ErrorActionPreference = 'Stop'

$Nodes    = @('EXSQL01', 'EXSQL02')
$Database = 'ExamHub'
$Folder   = 'C:\SQLBackup'

if ($env:COMPUTERNAME -ne 'ADMIN01') { throw "Ce script se lance sur ADMIN01 (ici : $env:COMPUTERNAME)." }
Import-Module SqlServer

# --- 1. Dossier de sauvegarde -------------------------------------------------
# Le moteur SQL ecrit lui-meme le fichier .bak : c'est SON compte de service
# (NT SERVICE\MSSQLSERVER) qui doit pouvoir ecrire dans le dossier.
$res = Invoke-Command -ComputerName $Nodes -ArgumentList $Folder -ScriptBlock {
    param($folder)
    New-Item $folder -ItemType Directory -Force | Out-Null
    icacls $folder /grant 'NT SERVICE\MSSQLSERVER:(OI)(CI)M' | Out-Null
    "{0} : {1} pret (Modification pour NT SERVICE\MSSQLSERVER)" -f $env:COMPUTERNAME, $folder
}
Write-Host "1. Dossier de sauvegarde :" -ForegroundColor Green
$res | ForEach-Object { "   $_" }

# --- 2. Travaux SQL Server Agent ----------------------------------------------
# T-SQL execute par chaque travail. sys.fn_hadr_is_primary_replica renvoie 1
# seulement sur le replica principal de la base.
$etapeComplete = @"
IF sys.fn_hadr_is_primary_replica(N'$Database') = 1
BEGIN
    DECLARE @f nvarchar(400) = N'$Folder\$($Database)_FULL_' + FORMAT(SYSDATETIME(), 'yyyyMMdd_HHmmss') + N'.bak';
    BACKUP DATABASE [$Database] TO DISK = @f WITH COMPRESSION, CHECKSUM, INIT;
END
"@
$etapeJournal = @"
IF sys.fn_hadr_is_primary_replica(N'$Database') = 1
BEGIN
    DECLARE @f nvarchar(400) = N'$Folder\$($Database)_LOG_' + FORMAT(SYSDATETIME(), 'yyyyMMdd_HHmmss') + N'.trn';
    BACKUP LOG [$Database] TO DISK = @f WITH COMPRESSION, CHECKSUM, INIT;
END
"@

# Cree un travail planifie s'il n'existe pas encore (les apostrophes du T-SQL sont doublees)
function New-TravailSauvegarde {
    param($Instance, $Nom, $Commande, [int]$FreqSubdayType, [int]$FreqSubdayInterval, [int]$HeureDebut)
    $cmd = $Commande.Replace("'", "''")
    $tsql = @"
IF NOT EXISTS (SELECT 1 FROM msdb.dbo.sysjobs WHERE name = N'$Nom')
BEGIN
    EXEC msdb.dbo.sp_add_job        @job_name = N'$Nom', @description = N'TFE M7 - sauvegarde ExamHub (principal uniquement)';
    EXEC msdb.dbo.sp_add_jobstep    @job_name = N'$Nom', @step_name = N'Sauvegarde', @subsystem = N'TSQL',
                                    @database_name = N'master', @command = N'$cmd';
    EXEC msdb.dbo.sp_add_jobschedule @job_name = N'$Nom', @name = N'Planification $Nom', @enabled = 1,
                                    @freq_type = 4, @freq_interval = 1,
                                    @freq_subday_type = $FreqSubdayType, @freq_subday_interval = $FreqSubdayInterval,
                                    @active_start_time = $HeureDebut;
    EXEC msdb.dbo.sp_add_jobserver  @job_name = N'$Nom', @server_name = N'(local)';
    SELECT N'cree' AS Resultat;
END
ELSE SELECT N'deja present' AS Resultat;
"@
    (Invoke-Sqlcmd -ServerInstance $Instance -Database msdb -Query $tsql -TrustServerCertificate).Resultat
}

Write-Host "2. Travaux SQL Server Agent :" -ForegroundColor Green
foreach ($n in $Nodes) {
    # Complete : chaque jour (freq_type 4), une fois (subday 1), a 22:00:00
    $r1 = New-TravailSauvegarde -Instance $n -Nom 'ExamHub - Sauvegarde complete' -Commande $etapeComplete `
            -FreqSubdayType 1 -FreqSubdayInterval 0 -HeureDebut 220000
    # Journal : chaque jour, toutes les 30 minutes (subday 4 = minutes), a partir de 00:00:00
    $r2 = New-TravailSauvegarde -Instance $n -Nom 'ExamHub - Sauvegarde du journal' -Commande $etapeJournal `
            -FreqSubdayType 4 -FreqSubdayInterval 30 -HeureDebut 0
    "   {0} : complete = {1} ; journal = {2}" -f $n, $r1, $r2
}

# --- 3. Sauvegarde immediate (preuve) -----------------------------------------
# On lance le travail sur les DEUX noeuds : seul le principal sauvegarde vraiment.
Write-Host "3. Sauvegarde complete lancee maintenant (attente 30 s)..." -ForegroundColor Green
foreach ($n in $Nodes) {
    Invoke-Sqlcmd -ServerInstance $n -Database msdb -TrustServerCertificate `
        -Query "EXEC msdb.dbo.sp_start_job @job_name = N'ExamHub - Sauvegarde complete';" | Out-Null
}
Start-Sleep 30

$historique = @"
SELECT TOP (3) @@SERVERNAME AS Serveur, b.type AS Type, b.backup_finish_date AS Fin,
       CAST(b.compressed_backup_size / 1048576.0 AS decimal(10,2)) AS Taille_Mo, m.physical_device_name AS Fichier
FROM msdb.dbo.backupset b
JOIN msdb.dbo.backupmediafamily m ON b.media_set_id = m.media_set_id
WHERE b.database_name = N'$Database'
ORDER BY b.backup_finish_date DESC;
"@
Write-Host "Historique des sauvegardes (via l'ecouteur = le principal actuel) :" -ForegroundColor Cyan
Invoke-Sqlcmd -ServerInstance 'EXSQL-LST' -Database msdb -Query $historique -TrustServerCertificate |
    Format-Table Serveur, Type, Fin, Taille_Mo, Fichier -AutoSize
Write-Host "Type D = complete, L = journal. Fichiers dans $Folder sur le principal." -ForegroundColor Yellow
