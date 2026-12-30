# 1. Créer TFE-WAN (switch externe sur la carte réseau active) s'il n'existe pas encore
if (-not (Get-VMSwitch -Name "TFE-WAN" -ErrorAction SilentlyContinue)) {
    $netAdapter = Get-NetAdapter | Where-Object Status -eq 'Up' | Select-Object -First 1
    if (-not $netAdapter) {
        throw "Aucune carte réseau active ('Up') trouvée pour créer le switch TFE-WAN."
    }
    New-VMSwitch -Name "TFE-WAN" -NetAdapterName $netAdapter.Name -AllowManagementOS $true | Out-Null
}

# 2. Créer LAB-Servers (switch privé) s'il n'existe pas encore
if (-not (Get-VMSwitch -Name "LAB-Servers" -ErrorAction SilentlyContinue)) {
    New-VMSwitch -Name "LAB-Servers" -SwitchType Private | Out-Null
}

# 3. Créer et configurer RTR-LAB
New-VM -Name "RTR-LAB" -Generation 1 -MemoryStartupBytes 1GB -Path "C:\VMs\TFE" -NewVHDPath "C:\VMs\TFE\RTR-LAB\RTR-LAB.vhdx" -NewVHDSizeBytes 16GB -SwitchName "TFE-WAN"
Add-VMNetworkAdapter -VMName "RTR-LAB" -SwitchName "LAB-Servers"
Set-VMProcessor -VMName "RTR-LAB" -Count 2
Set-VM -Name "RTR-LAB" -AutomaticCheckpointsEnabled $false
Set-VMDvdDrive -VMName "RTR-LAB" -Path "C:\VMs\ISO\pfSense.iso"
Start-VM -Name "RTR-LAB"
vmconnect.exe localhost "RTR-LAB"