hostname
(Get-VM -Name LABHOST01).State
Convert-VHD -Path "C:\VMs\TFE\LABHOST01\LABHOST01.vhdx" -DestinationPath "C:\VMs\TFE\LABHOST01\LABHOST01-full.vhdx" -VHDType Dynamic
Get-VHD -Path "C:\VMs\TFE\LABHOST01\LABHOST01-full.vhdx" | Select Path, VhdType, @{n='Size(GB)';e={$_.Size/1GB}}, ParentPath