hostname
if ((Get-VM -Name LABHOST01).State -ne 'Off') { Stop-VM -Name LABHOST01 }
(Get-VM -Name LABHOST01).State
Rename-Item -Path "C:\VMs\TFE\LABHOST01\LABHOST01.vhdx"      -NewName "LABHOST01-OLD-diff.vhdx"
Rename-Item -Path "C:\VMs\TFE\LABHOST01\LABHOST01-full.vhdx" -NewName "LABHOST01.vhdx"
Get-VMHardDiskDrive -VMName LABHOST01 | Set-VMHardDiskDrive -Path "C:\VMs\TFE\LABHOST01\LABHOST01.vhdx"
Get-VMHardDiskDrive -VMName LABHOST01 | Get-VHD | Select Path, VhdType, @{n='Size(GB)';e={$_.Size/1GB}}, ParentPath | Format-Table -AutoSize
Get-ChildItem C:\VMs\TFE\LABHOST01\*.vhdx | Select Name, @{n='OnDisk(GB)';e={[math]::Round($_.Length/1GB,1)}} | Format-Table -AutoSize