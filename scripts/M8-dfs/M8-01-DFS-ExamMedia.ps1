<#
.SYNOPSIS
    M8 - Stockage ExamMedia : espace de noms DFS \\corp.eubs.lab\ExamMedia
    et replication DFS-R entre DFS1, DFS2 (siege) et FS-MUC (Munich).

.DESCRIPTION
    A lancer depuis ADMIN01, PowerShell "Executer en tant qu'administrateur",
    connecte avec CORP\Administrator.
    Script relancable : chaque etape verifie ce qui existe avant d'agir.
    Il ne supprime rien.

    Etapes :
      0. Verifications (bonne machine, serveurs joignables en WinRM 5985)
      1. Roles : FS-DFS-Namespace (DFS1, DFS2), FS-DFS-Replication (DFS1, DFS2, FS-MUC),
         outils de gestion DFS sur ADMIN01
      2. Dossiers et partages sur chaque serveur (D: si un disque de donnees existe, sinon C:)
      3. Espace de noms de domaine \\corp.eubs.lab\ExamMedia, heberge par DFS1 et DFS2
      4. Dossier DFS \\corp.eubs.lab\ExamMedia\Medias -> 3 cibles (DFS1, DFS2, FS-MUC)
      5. Groupe de replication RG-ExamMedia : maillage complet, DFS1 = membre principal
      6. Controles finaux (texte simple, lisible meme a distance)

.NOTES
    TFE EU ExamHub - Mission M8 - Shyrete
    v1 - 09/12/2026 - premiere version (non testee sur le labo : lire les erreurs calmement)
#>

$ErrorActionPreference = 'Stop'

# --- Parametres du labo (cahier des charges) ---------------------------------
$Domain           = 'corp.eubs.lab'
$NamespaceName    = 'ExamMedia'                    # \\corp.eubs.lab\ExamMedia
$FolderName       = 'Medias'                       # \\corp.eubs.lab\ExamMedia\Medias
$GroupName        = 'RG-ExamMedia'                 # groupe de replication DFS-R
$NamespaceServers = @('DFS1', 'DFS2')              # serveurs d'espace de noms (siege)
$ReplicaServers   = @('DFS1', 'DFS2', 'FS-MUC')    # membres de la replication
$PrimaryMember    = 'DFS1'                         # source de la premiere synchronisation

$nsPath     = "\\$Domain\$NamespaceName"
$folderPath = "$nsPath\$FolderName"

# Petite fonction : renvoie $true si une commande "Get-..." trouve quelque chose,
# $false si elle echoue (objet inexistant). Evite qu'une absence arrete le script.
function Test-Existe {
    param([scriptblock]$Commande)
    try { return [bool](& $Commande) } catch { return $false }
}

# --- 0. Verifications ---------------------------------------------------------
# Pourquoi : on agit sur 3 serveurs et sur Active Directory. On verifie d'abord
# qu'on est sur le poste d'administration et que les serveurs repondent.
if ($env:COMPUTERNAME -ne 'ADMIN01') {
    throw "Ce script se lance sur ADMIN01 (ici : $env:COMPUTERNAME)."
}
foreach ($s in $ReplicaServers) {
    $ok = Test-NetConnection $s -Port 5985 -InformationLevel Quiet -WarningAction SilentlyContinue
    if (-not $ok) { throw "$s ne repond pas en WinRM (5985). Est-il demarre ?" }
}
Write-Host "0. ADMIN01, et DFS1 / DFS2 / FS-MUC joignables en WinRM." -ForegroundColor Green

# --- 1. Roles -----------------------------------------------------------------
# Pourquoi : l'espace de noms (DFS-N) donne UN chemin unique aux utilisateurs ;
# la replication (DFS-R) garde les memes fichiers sur les 3 serveurs.
# Les outils de gestion sur ADMIN01 apportent les modules PowerShell DFSN et DFSR.
if (-not (Get-WindowsFeature RSAT-DFS-Mgmt-Con).Installed) {
    Install-WindowsFeature RSAT-DFS-Mgmt-Con | Out-Null
}
Import-Module DFSN, DFSR

$resultats = Invoke-Command -ComputerName $ReplicaServers -ArgumentList (, $NamespaceServers) -ScriptBlock {
    param($nsServers)
    $roles = @('FS-DFS-Replication')
    if ($env:COMPUTERNAME -in $nsServers) { $roles += 'FS-DFS-Namespace' }
    $r = Install-WindowsFeature $roles
    "{0} : {1} -> Succes={2}, Redemarrage={3}" -f $env:COMPUTERNAME, ($roles -join ' + '), $r.Success, $r.RestartNeeded
}
Write-Host "1. Roles :" -ForegroundColor Green
$resultats | ForEach-Object { "   $_" }

# --- 2. Dossiers et partages --------------------------------------------------
# Pourquoi : chaque cible DFS est un simple partage SMB.
# - "Medias"    = le dossier replique (sur les 3 serveurs)
# - "ExamMedia" = la racine de l'espace de noms (sur DFS1 et DFS2 seulement)
# Partage : Tout le monde en lecture, Admins du domaine en controle total ;
# les droits fins se gerent en NTFS (bonne pratique Microsoft).
# (Dans une liste d'arguments, un tableau reste UN seul argument : pas besoin de l'astuce (, ...) ici)
$chemins = Invoke-Command -ComputerName $ReplicaServers -ArgumentList $NamespaceServers, $NamespaceName, $FolderName, $PrimaryMember -ScriptBlock {
    param($nsServers, $nsName, $folder, $primary)

    # Disque de donnees D: s'il existe (disque fixe), sinon C:
    $vol  = Get-Volume -DriveLetter D -ErrorAction SilentlyContinue | Where-Object DriveType -eq 'Fixed'
    $base = if ($vol) { 'D:' } else { 'C:' }

    # Dossier replique
    $data = "$base\$folder"
    New-Item $data -ItemType Directory -Force | Out-Null
    if (-not (Get-SmbShare -Name $folder -ErrorAction SilentlyContinue)) {
        New-SmbShare -Name $folder -Path $data -ReadAccess 'Everyone' -FullAccess 'CORP\Domain Admins' | Out-Null
    }

    # Un fichier temoin sur le membre principal : il servira a verifier la premiere replication
    if ($env:COMPUTERNAME -eq $primary -and -not (Test-Path "$data\LISEZMOI-ExamMedia.txt")) {
        "Medias des examens ExamHub - fichier temoin cree le $(Get-Date -Format 'dd/MM/yyyy HH:mm') sur $env:COMPUTERNAME" |
            Set-Content "$data\LISEZMOI-ExamMedia.txt" -Encoding UTF8
    }

    # Racine de l'espace de noms (DFS1, DFS2)
    if ($env:COMPUTERNAME -in $nsServers) {
        $root = "C:\DFSRoots\$nsName"
        New-Item $root -ItemType Directory -Force | Out-Null
        if (-not (Get-SmbShare -Name $nsName -ErrorAction SilentlyContinue)) {
            New-SmbShare -Name $nsName -Path $root -ReadAccess 'Everyone' -FullAccess 'CORP\Domain Admins' | Out-Null
        }
    }

    # On renvoie du texte simple (les objets riches reviennent mal via Invoke-Command)
    [pscustomobject]@{ Serveur = $env:COMPUTERNAME; Chemin = $data }
}
Write-Host "2. Dossiers et partages :" -ForegroundColor Green
$chemins | ForEach-Object { "   {0} : {1} partage en \\{0}\{2}" -f $_.Serveur, $_.Chemin, $FolderName }

# --- 3. Espace de noms de domaine ---------------------------------------------
# Pourquoi "de domaine" (DomainV2) : le chemin commence par le nom du domaine,
# pas par un serveur. Si DFS1 s'arrete, DFS2 repond pour le meme chemin.
if (-not (Test-Existe { Get-DfsnRoot -Path $nsPath -ErrorAction Stop })) {
    New-DfsnRoot -Path $nsPath -TargetPath "\\$($NamespaceServers[0])\$NamespaceName" -Type DomainV2 | Out-Null
}
foreach ($s in $NamespaceServers) {
    $cible = "\\$s\$NamespaceName"
    # DFS renvoie le nom complet (\\DFS1.corp.eubs.lab\...) : on compare le nom court du serveur
    # NOTE : correction ajoutee apres la fin du labo, pas encore testee sur un vrai serveur DFS
    $deja  = Test-Existe { Get-DfsnRootTarget -Path $nsPath -ErrorAction Stop |
        Where-Object { ((($_.TargetPath -split '\\')[2]) -split '\.')[0] -eq $s } }
    if (-not $deja) { New-DfsnRootTarget -Path $nsPath -TargetPath $cible | Out-Null }
}
Write-Host "3. Espace de noms $nsPath (serveurs : $($NamespaceServers -join ', '))." -ForegroundColor Green

# --- 4. Dossier DFS et ses cibles ---------------------------------------------
# Pourquoi 3 cibles : un poste de Munich est envoye d'abord vers FS-MUC (meme site AD,
# cout le plus bas), un poste du siege vers DFS1 ou DFS2.
foreach ($s in $ReplicaServers) {
    $cible = "\\$s\$FolderName"
    if (-not (Test-Existe { Get-DfsnFolder -Path $folderPath -ErrorAction Stop })) {
        New-DfsnFolder -Path $folderPath -TargetPath $cible | Out-Null
    }
    elseif (-not (Test-Existe { Get-DfsnFolderTarget -Path $folderPath -ErrorAction Stop | Where-Object TargetPath -eq $cible })) {
        New-DfsnFolderTarget -Path $folderPath -TargetPath $cible | Out-Null
    }
}
Write-Host "4. Dossier $folderPath -> $($ReplicaServers.Count) cibles." -ForegroundColor Green

# --- 5. Replication DFS-R -----------------------------------------------------
# Pourquoi : sans replication, les 3 cibles auraient des contenus differents.
# DFS-R ne copie que les modifications (compression differentielle RDC).
if (-not (Test-Existe { Get-DfsReplicationGroup -GroupName $GroupName -DomainName $Domain -ErrorAction Stop })) {
    New-DfsReplicationGroup -GroupName $GroupName -DomainName $Domain | Out-Null
}
if (-not (Test-Existe { Get-DfsReplicatedFolder -GroupName $GroupName -FolderName $FolderName -DomainName $Domain -ErrorAction Stop })) {
    New-DfsReplicatedFolder -GroupName $GroupName -FolderName $FolderName -DfsnPath $folderPath -DomainName $Domain | Out-Null
}

$membres = @()
try { $membres = (Get-DfsrMember -GroupName $GroupName -DomainName $Domain -ErrorAction Stop).ComputerName } catch { }
foreach ($s in $ReplicaServers) {
    if ($membres -notcontains $s) {
        Add-DfsrMember -GroupName $GroupName -ComputerName $s -DomainName $Domain | Out-Null
    }
}

# Maillage complet : chaque paire de serveurs echange dans les deux sens
for ($i = 0; $i -lt $ReplicaServers.Count; $i++) {
    for ($j = $i + 1; $j -lt $ReplicaServers.Count; $j++) {
        $a = $ReplicaServers[$i]; $b = $ReplicaServers[$j]
        $existe = Test-Existe { Get-DfsrConnection -GroupName $GroupName -SourceComputerName $a -DestinationComputerName $b -DomainName $Domain -ErrorAction Stop }
        if (-not $existe) {
            Add-DfsrConnection -GroupName $GroupName -SourceComputerName $a -DestinationComputerName $b -DomainName $Domain | Out-Null
        }
    }
}

# Chemin local de chaque membre. Membre principal = DFS1 : lors de la PREMIERE
# synchronisation, son contenu fait foi. On ne le redefinit pas si c'est deja fait
# (sinon une relance pourrait relancer une synchronisation initiale).
foreach ($c in $chemins) {
    $actuel = $null
    try { $actuel = (Get-DfsrMembership -GroupName $GroupName -ComputerName $c.Serveur -DomainName $Domain -ErrorAction Stop |
                     Where-Object FolderName -eq $FolderName).ContentPath } catch { }
    if (-not $actuel) {
        Set-DfsrMembership -GroupName $GroupName -FolderName $FolderName -ComputerName $c.Serveur -DomainName $Domain `
            -ContentPath $c.Chemin -PrimaryMember ($c.Serveur -eq $PrimaryMember) -Force | Out-Null
    }
}

# Les serveurs relisent la configuration dans AD tout de suite (sinon jusqu'a 60 min)
Update-DfsrConfigurationFromAD -ComputerName $ReplicaServers
Write-Host "5. Groupe de replication $GroupName : $($ReplicaServers -join ', ') (principal : $PrimaryMember)." -ForegroundColor Green

# --- 6. Controles -------------------------------------------------------------
Write-Host "`n6. Controles" -ForegroundColor Cyan
Write-Host "Cibles de la racine :"
Get-DfsnRootTarget -Path $nsPath | ForEach-Object { "   {0}  {1}" -f $_.TargetPath, $_.State }
Write-Host "Cibles du dossier Medias :"
Get-DfsnFolderTarget -Path $folderPath | ForEach-Object { "   {0}  {1}" -f $_.TargetPath, $_.State }
Write-Host "Appartenances DFS-R :"
Get-DfsrMembership -GroupName $GroupName -DomainName $Domain |
    ForEach-Object { "   {0,-8} {1,-12} principal={2}" -f $_.ComputerName, $_.ContentPath, $_.PrimaryMember }

Write-Host "`nSynchronisation initiale : evenement 4112 sur $PrimaryMember, 4104 sur les autres (journal 'DFS Replication')." -ForegroundColor Yellow
Write-Host "Elle peut prendre quelques minutes. Suivi : voir le guide M7-M8 (commande 'evenements DFS-R')."
Write-Host "Test d'acces :  Get-ChildItem $folderPath"
