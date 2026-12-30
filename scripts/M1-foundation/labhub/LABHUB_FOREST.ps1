Set-TimeZone -Id "Romance Standard Time"
Install-WindowsFeature AD-Domain-Services -IncludeManagementTools
Install-ADDSForest -DomainName "labs.eubs.lab" -DomainNetbiosName "LABS" -InstallDns `
    -SafeModeAdministratorPassword (Read-Host -AsSecureString 'Mot de passe DSRM (restauration AD)')