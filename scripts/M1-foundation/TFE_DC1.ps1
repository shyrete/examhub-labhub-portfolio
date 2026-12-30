# Protect the base disk: read-only (if it changes, every child disk breaks)

Set-ItemProperty -Path "D:\VMs\BASE\BASESRV2025.vhdx" -Name IsReadOnly -Value $true

# DC01's own "child" disk, which stores only DC01's changes

New-Item -ItemType Directory -Path "D:\VMs\HQ\DC01" -Force
New-VHD -Path "D:\VMs\HQ\DC01\DC01.vhdx" -ParentPath "D:\VMs\BASE\BASESRV2025.vhdx" -Differencing

# The VM: Gen 2, 2 GB, plugged into the HQ inside network

New-VM -Name "DC01" -Generation 2 -MemoryStartupBytes 2GB -VHDPath "D:\VMs\HQ\DC01\DC01.vhdx" -SwitchName "SW-HQ" -Path "D:\VMs\HQ"
Set-VMProcessor -VMName "DC01" -Count 2
Set-VM -Name "DC01" -AutomaticCheckpointsEnabled $false

Start-VM -Name "DC01"
vmconnect.exe localhost "DC01"