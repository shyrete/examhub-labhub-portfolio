Get-ComputerInfo -Property OsName, CsName
Get-WindowsOptionalFeature -Online -FeatureName Microsoft-Hyper-V-All | Select-Object State
Get-NetAdapter | Format-Table Name, InterfaceDescription, Status, LinkSpeed
Get-VMSwitch
[math]::Round((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory / 1GB)
Test-Path 'C:\VMs\base\BASESRV2025.vhdx', 'C:\VMs\base\BASEW11_26H1_GEN2.vhdx'