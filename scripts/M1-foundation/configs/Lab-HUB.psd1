# =====================================================================
# PC 3 - LabHub platform (production: isolated zone VLAN 60, 10.60.0.0/24)
# Run:  .\Deploy-Lab.ps1 -Config .\configs\PC3-LabHub.psd1 -WhatIf   (then without -WhatIf)
#
# Built BY HAND, so NOT in this file:
#   - RTR-LAB  pfSense 2.9.2  WAN 10.2.6.242 (TFE-WAN)  LAN 10.60.0.1 (LAB-Servers)
#     LabHub is hidden behind RTR-LAB's NAT: no route, no bridge to the HQ or Munich.
#     Only port 443 will be forwarded to LABRDS01 (M6).
#
# Addresses aligned on the production plan (page 3: LabHub VLAN 60 = 10.60.0.0/24)
#
# The STUDENT lab VMs are NOT created here: they live inside LABHOST01 (nested Hyper-V)
# and are created per student by the LabHub script (mission M5).
#
# RAM: 36 GB here + RTR-LAB 1 GB = 37 GB
# =====================================================================
@{
    LabName    = 'PC3-LabHub'
    VMPath     = 'C:\VMs\TFE'                                  # CHECK on PC 3
    BaseImages = @{
        Server = 'C:\VMs\base\BASESRV2025.vhdx'                # CHECK on PC 3
    }

    # Both switches are created BEFORE RTR-LAB (RTR-LAB needs them); the script then skips them.
    Switches = @(
        @{ Name = 'TFE-WAN';     Type = 'External'; NetAdapter = 'Ethernet' }   # classroom LAN = "Internet". CHECK: Get-NetAdapter
        @{ Name = 'LAB-Servers'; Type = 'Private' }   # 10.60.0.0/24 - gateway RTR-LAB 10.60.0.1 - no route to ExamHub, ever
    )

    VMs = @(
        @{ Name = 'LAB-DC01'; Role = 'Domain controller labs.eubs.lab (no trust)'; Base = 'Server'; MemoryGB = 2; CPU = 2
           Nics = @( @{ Switch = 'LAB-Servers'; IP = '10.60.0.10/24'; Gateway = '10.60.0.1'; Dns = '127.0.0.1' } ) }

        @{ Name = 'LABRDS01'; Role = 'RD Gateway + RD Web Client + Connection Broker'; Base = 'Server'; MemoryGB = 6; CPU = 2
           Nics = @( @{ Switch = 'LAB-Servers'; IP = '10.60.0.11/24'; Gateway = '10.60.0.1'; Dns = '10.60.0.10' } ) }

        # Nested Hyper-V host: needs virtualization extensions + MAC spoofing for the student VMs inside
        @{ Name = 'LABHOST01'; Role = 'Nested Hyper-V host for student labs'; Base = 'Server'; MemoryGB = 28; CPU = 4
           Nested = $true; MacSpoofing = $true
           Nics = @( @{ Switch = 'LAB-Servers'; IP = '10.60.0.20/24'; Gateway = '10.60.0.1'; Dns = '10.60.0.10' } ) }
    )
}
