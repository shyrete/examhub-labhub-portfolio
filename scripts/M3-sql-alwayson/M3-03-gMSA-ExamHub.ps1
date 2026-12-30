# M3-03-gMSA-ExamHub.ps1
# Mission M3 (prépare M2) : crée le compte de service gMSA de l'application ExamHub.
# À lancer depuis ADMIN01. Le travail AD est fait SUR DC01 (Invoke-Command) :
# pas besoin des outils AD sur ADMIN01.
# Pourquoi maintenant ? Le script SQL 01 crée une connexion SQL pour ce compte :
# il doit exister dans AD AVANT M3-04 (sinon CREATE LOGIN échoue).
# Relançable sans risque : ce qui existe déjà n'est pas recréé.

$DC         = 'DC01'
$Gmsa       = 'gmsaExamHub'
$WebServers = 'EXWEB01','EXWEB02'

$Result = Invoke-Command -ComputerName $DC -ArgumentList $Gmsa, $WebServers -ScriptBlock {
    param($Gmsa, $WebServers)

    # 1. Clé racine KDS : elle sert à calculer les mots de passe de TOUS les gMSA du domaine.
    #    Par défaut, elle n'est utilisable que 10 h après sa création (temps de réplication entre DC).
    #    Au lab, on l'antidate de 10 h pour l'utiliser tout de suite, puis on force la réplication.
    if (-not (Get-KdsRootKey)) {
        Add-KdsRootKey -EffectiveTime ((Get-Date).AddHours(-10)) | Out-Null
        repadmin /syncall /AdeP | Out-Null
        Write-Host 'Clé KDS créée (lab : antidatée de 10 h) et répliquée.' -ForegroundColor Yellow
    } else {
        Write-Host 'Clé KDS déjà présente.' -ForegroundColor Green
    }

    # 2. Le gMSA : seuls EXWEB01 et EXWEB02 ont le droit de récupérer son mot de passe.
    $Allowed = $WebServers | ForEach-Object { Get-ADComputer $_ }
    if (-not (Get-ADServiceAccount -Filter "Name -eq '$Gmsa'")) {
        New-ADServiceAccount -Name $Gmsa -DNSHostName "$Gmsa.corp.eubs.lab" `
            -PrincipalsAllowedToRetrieveManagedPassword $Allowed
        Write-Host "gMSA $Gmsa créé." -ForegroundColor Yellow
    } else {
        Write-Host "gMSA $Gmsa déjà présent." -ForegroundColor Green
    }

    # 3. Vérification (preuve pour le rapport)
    Get-ADServiceAccount $Gmsa -Properties PrincipalsAllowedToRetrieveManagedPassword |
        Select-Object Name, Enabled,
            @{ n = 'Autorises'; e = { ($_.PrincipalsAllowedToRetrieveManagedPassword |
                ForEach-Object { ($_ -split ',')[0] -replace '^CN=' }) -join ', ' } }
}

$Result | Format-Table Name, Enabled, Autorises -AutoSize
