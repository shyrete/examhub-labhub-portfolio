hostname
$cred = Get-Credential -UserName 'Administrator' -Message "Admin local de l'image de base"
Invoke-Command -VMName LAB_Anna_ADDS-DC -Credential $cred -ScriptBlock {
    hostname
    Get-NetIPAddress -InterfaceAlias Access -AddressFamily IPv4 | Select InterfaceAlias, IPAddress | Format-Table -AutoSize | Out-String
    Test-NetConnection 10.60.0.106 -Port 3389 | Select SourceAddress, RemoteAddress, RemotePort, PingSucceeded, TcpTestSucceeded | Format-List | Out-String
}