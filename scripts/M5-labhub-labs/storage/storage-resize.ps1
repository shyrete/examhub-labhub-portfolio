# INSIDE THE HOST01 VM, NOT ON THE ACTUAL MACHINE !

hostname
$p = Get-Partition -DiskNumber 0 -PartitionNumber 4
$p | Select PartitionNumber, Type, @{n='Size(GB)';e={[math]::Round($_.Size/1GB,1)}} | Format-Table -AutoSize
if ($p.Type -eq 'Recovery') { Remove-Partition -DiskNumber 0 -PartitionNumber 4 } else { Write-Warning "Partition 4 n'est PAS Recovery : STOP" ; return }
Resize-Partition -DriveLetter C -Size (Get-PartitionSupportedSize -DriveLetter C).SizeMax
reagentc /enable
reagentc /info
Get-Volume -DriveLetter C | Select DriveLetter, @{n='Size(GB)';e={[math]::Round($_.Size/1GB,1)}}, @{n='Free(GB)';e={[math]::Round($_.SizeRemaining/1GB,1)}} | Format-Table -AutoSize