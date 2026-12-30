hostname
(Get-VM -Name LABHOST01).State
Get-VMHardDiskDrive -VMName LABHOST01 | Set-VMHardDiskDrive -Path "C:\VMs\TFE\LABHOST01\LABHOST01-full.vhdx"
Resize-VHD -Path "C:\VMs\TFE\LABHOST01\LABHOST01-full.vhdx" -SizeBytes 300GB
Get-VMHardDiskDrive -VMName LABHOST01 | Get-VHD | Select Path, VhdType, @{n='Size(GB)';e={$_.Size/1GB}}, ParentPath | Format-Table -AutoSize