$base = "DC=corp,DC=eubs,DC=lab"
$root = "OU=EUBS,$base"

# 1. The tree
New-ADOrganizationalUnit -Name "EUBS" -Path $base
'Serveurs','Postes','Utilisateurs','Groupes','Comptes-Admin' | ForEach-Object { New-ADOrganizationalUnit -Name $_ -Path $root }
'Web','SQL','Fichiers','Administration' | ForEach-Object { New-ADOrganizationalUnit -Name $_ -Path "OU=Serveurs,$root" }
New-ADOrganizationalUnit -Name "Salles-Examen" -Path "OU=Postes,$root"
'Etudiants','Personnel' | ForEach-Object { New-ADOrganizationalUnit -Name $_ -Path "OU=Utilisateurs,$root" }

# 2. Move each server to its OU
$map = @{ EXWEB01='Web'; EXWEB02='Web'; EXSQL01='SQL'; EXSQL02='SQL'; DFS1='Fichiers'; DFS2='Fichiers'; ADMIN01='Administration' }
foreach ($c in $map.Keys) {
    Get-ADComputer $c | Move-ADObject -TargetPath "OU=$($map[$c]),OU=Serveurs,$root"
}

# 3. Check
Get-ADComputer -Filter * | Sort-Object Name | Format-Table Name, DistinguishedName -AutoSize