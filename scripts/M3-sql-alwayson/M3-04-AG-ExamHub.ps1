# M3-04-AG-ExamHub.ps1
# Mission M3, étape 6 : base ExamHub + groupe de disponibilité de base + écouteur EXSQL-LST.
# À lancer depuis ADMIN01 (module SqlServer). Prérequis : M3-03 (gMSA) déjà lancé.
# Chaque partie vérifie si elle est déjà faite : relançable sans risque.
# Les scripts SQL de l'application sont dans ..\ExamHub\sql (même dépôt).

$Primary    = 'EXSQL01'
$Secondary  = 'EXSQL02'
$Domain     = 'corp.eubs.lab'
$AG         = 'AG-ExamHub'
$Listener   = 'EXSQL-LST'
$ListenerIP = '10.10.20.30'
$AppAccount = 'CORP\gmsaExamHub$'        # plan B si le gMSA bloque : 'CORP\svc-examhub'
$SqlFolder  = Join-Path (Split-Path $PSScriptRoot -Parent) 'ExamHub\sql'

$ErrorActionPreference = 'Stop'

# Petite fonction pour ne pas répéter les mêmes paramètres partout.
# -TrustServerCertificate : le module v22 impose le chiffrement, nos serveurs ont un certificat auto-signé (lab).
function Sql([string]$Server, [string]$Query) {
    Invoke-Sqlcmd -ServerInstance $Server -TrustServerCertificate -Query $Query -QueryTimeout 600
}

if (-not (Test-Path "$SqlFolder\01-create-database.sql")) { throw "Scripts SQL introuvables : $SqlFolder" }

# ---------------------------------------------------------------------------------------------
# a. Droit du cluster sur l'OU SQL. L'écouteur EXSQL-LST est un objet ordinateur créé PAR le
#    cluster (compte EXSQL-CL$) : sans ce droit, ADD LISTENER échoue (piège classique).
# ---------------------------------------------------------------------------------------------
Invoke-Command -ComputerName DC01 -ScriptBlock {
    $OU = (Get-ADComputer EXSQL01).DistinguishedName -replace '^CN=[^,]+,'
    dsacls $OU /G 'CORP\EXSQL-CL$:CC;computer' | Out-Null    # CC = créer des objets ordinateur
    dsacls $OU /G 'CORP\EXSQL-CL$:RP' | Out-Null             # RP = lire les propriétés
    Write-Host "a. EXSQL-CL$ peut créer des ordinateurs dans $OU" -ForegroundColor Green
}

# ---------------------------------------------------------------------------------------------
# b. Points de terminaison (port 5022) : la "ligne privée" entre les deux réplicas.
#    SQL tourne sous un compte virtuel : sur le réseau, il se présente comme l'ORDINATEUR
#    (CORP\EXSQL01$). Chaque nœud autorise donc le compte ordinateur de son partenaire.
# ---------------------------------------------------------------------------------------------
foreach ($Pair in @(@($Primary, $Secondary), @($Secondary, $Primary))) {
    $Me, $Partner = $Pair
    Sql $Me @"
IF NOT EXISTS (SELECT 1 FROM sys.database_mirroring_endpoints)
    CREATE ENDPOINT Hadr_endpoint STATE = STARTED
        AS TCP (LISTENER_PORT = 5022)
        FOR DATABASE_MIRRORING (ROLE = ALL, AUTHENTICATION = WINDOWS NEGOTIATE, ENCRYPTION = REQUIRED ALGORITHM AES);
IF SUSER_ID(N'CORP\$Partner`$') IS NULL
    CREATE LOGIN [CORP\$Partner`$] FROM WINDOWS;
GRANT CONNECT ON ENDPOINT::Hadr_endpoint TO [CORP\$Partner`$];
"@
    Write-Host "b. $Me : point de terminaison 5022 prêt, accès pour $Partner" -ForegroundColor Green
}

# ---------------------------------------------------------------------------------------------
# c. Base ExamHub sur le primaire : tables + questions, modèle FULL, puis sauvegarde complète
#    (une base doit avoir une sauvegarde complète avant d'entrer dans un groupe de disponibilité).
# ---------------------------------------------------------------------------------------------
$InAG = (Sql $Primary "SELECT COUNT(*) AS n FROM sys.availability_databases_cluster WHERE database_name = N'ExamHub'").n
if ($InAG -eq 0) {
    Invoke-Sqlcmd -ServerInstance $Primary -TrustServerCertificate -QueryTimeout 600 `
        -InputFile "$SqlFolder\01-create-database.sql" -Variable "AppAccount=$AppAccount"
    Invoke-Sqlcmd -ServerInstance $Primary -TrustServerCertificate -QueryTimeout 600 `
        -InputFile "$SqlFolder\02-seed-questions.sql"
    Sql $Primary "BACKUP DATABASE ExamHub TO DISK = N'ExamHub-full.bak' WITH INIT, COMPRESSION;"
    Write-Host 'c. Base ExamHub créée, questions chargées, sauvegarde complète faite.' -ForegroundColor Green
} else {
    Write-Host 'c. ExamHub est déjà dans le groupe de disponibilité.' -ForegroundColor Green
}

# ---------------------------------------------------------------------------------------------
# d. Groupe de disponibilité de BASE (édition Standard) : 1 base, 2 réplicas,
#    validation synchrone + basculement automatique, copie initiale automatique (seeding).
# ---------------------------------------------------------------------------------------------
$AGExists = (Sql $Primary "SELECT COUNT(*) AS n FROM sys.availability_groups WHERE name = N'$AG'").n
if ($AGExists -eq 0) {
    Sql $Primary @"
CREATE AVAILABILITY GROUP [$AG]
WITH (BASIC)
FOR DATABASE [ExamHub]
REPLICA ON
    N'$Primary' WITH (ENDPOINT_URL = N'TCP://$Primary.${Domain}:5022',
        AVAILABILITY_MODE = SYNCHRONOUS_COMMIT, FAILOVER_MODE = AUTOMATIC, SEEDING_MODE = AUTOMATIC),
    N'$Secondary' WITH (ENDPOINT_URL = N'TCP://$Secondary.${Domain}:5022',
        AVAILABILITY_MODE = SYNCHRONOUS_COMMIT, FAILOVER_MODE = AUTOMATIC, SEEDING_MODE = AUTOMATIC);
"@
    Write-Host "d. Groupe $AG créé sur $Primary." -ForegroundColor Green
}

# Le secondaire rejoint le groupe, puis reçoit le droit de créer la copie de la base (seeding).
try {
    Sql $Secondary "ALTER AVAILABILITY GROUP [$AG] JOIN;"
    Write-Host "d. $Secondary a rejoint $AG." -ForegroundColor Green
} catch {
    Write-Host "d. $Secondary : JOIN ignoré ($($_.Exception.Message))" -ForegroundColor Yellow
}
Sql $Secondary "ALTER AVAILABILITY GROUP [$AG] GRANT CREATE ANY DATABASE;"

# Attente de la copie automatique (5 min max)
$Deadline = (Get-Date).AddMinutes(5)
do {
    Start-Sleep -Seconds 5
    $State = (Sql $Secondary "SELECT synchronization_state_desc AS s FROM sys.dm_hadr_database_replica_states WHERE is_local = 1 AND database_id = DB_ID(N'ExamHub')").s
    Write-Host "   ExamHub sur $Secondary : $State"
} until ($State -eq 'SYNCHRONIZED' -or (Get-Date) -gt $Deadline)

# Les connexions (logins) ne sont PAS répliquées : on crée celle de l'application sur le secondaire.
Invoke-Sqlcmd -ServerInstance $Secondary -TrustServerCertificate `
    -InputFile "$SqlFolder\03-app-login.sql" -Variable "AppAccount=$AppAccount"

# ---------------------------------------------------------------------------------------------
# e. Écouteur EXSQL-LST : l'adresse unique que l'application utilise. Il suit le primaire.
# ---------------------------------------------------------------------------------------------
$LExists = (Sql $Primary "SELECT COUNT(*) AS n FROM sys.availability_group_listeners WHERE dns_name = N'$Listener'").n
if ($LExists -eq 0) {
    Sql $Primary "ALTER AVAILABILITY GROUP [$AG] ADD LISTENER N'$Listener' (WITH IP ((N'$ListenerIP', N'255.255.255.0')), PORT = 1433);"
    Write-Host "e. Écouteur $Listener = $ListenerIP créé." -ForegroundColor Green
}

# ---------------------------------------------------------------------------------------------
# Vérification finale (preuves M3-06)
# ---------------------------------------------------------------------------------------------
Sql $Primary @"
SELECT ag.name AS Groupe, ar.replica_server_name AS Replica, rs.role_desc AS Role,
       ar.availability_mode_desc AS Mode, rs.synchronization_health_desc AS Sante
FROM sys.availability_groups ag
JOIN sys.availability_replicas ar ON ar.group_id = ag.group_id
JOIN sys.dm_hadr_availability_replica_states rs ON rs.replica_id = ar.replica_id;
"@ | Format-Table -AutoSize

Sql "$Listener.$Domain" "SELECT @@SERVERNAME AS Primaire_via_ecouteur, (SELECT COUNT(*) FROM ExamHub.dbo.Questions) AS Questions;" |
    Format-Table -AutoSize
