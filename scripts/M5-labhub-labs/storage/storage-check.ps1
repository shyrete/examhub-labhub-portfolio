hostname
Get-VMSnapshot -VMName LABHOST01
Get-Volume -DriveLetter C | Select DriveLetter, @{n='Free(GB)';e={[math]::Round($_.SizeRemaining/1GB,1)}}, @{n='Size(GB)';e={[math]::Round($_.Size/1GB,1)}}
Get-Item C:\VMs\TFE\LABHOST01\LABHOST01.vhdx, C:\VMs\BASE\BASESRV2025.vhdx | Select Name, @{n='OnDisk(GB)';e={[math]::Round($_.Length/1GB,1)}}