$vms = 'EXWEB01','EXWEB02','EXSQL01','EXSQL02','DFS1','DFS2','ADMIN01'

foreach ($vm in $vms) {
    try {
	Invoke-Command -VMName $vm -Credential $local -ArgumentList $domain -ScriptBlock {
	    param($d)
	    Add-Computer -DomainName 'corp.eubs.lab' -Credential $d -Restart -Force
	}
    } catch { }
    Write-Host "$vm : jonction sent, restarting" -ForegroundColor Green
}