# =====================================================================
# PC 1 - Munich campus (production: campus 10.30.0.0/16)
# Run:  .\Deploy-Lab.ps1 -Config .\configs\PC1-Munich.psd1 -WhatIf   (then without -WhatIf)
#
# Built BY HAND, so NOT in this file:
#   - RTR-MUC  pfSense 2.9.2  WAN 10.2.6.241 (TFE-WAN)  LAN 10.30.10.1 (MUC-Servers)  OPT1 10.30.30.1 (MUC-Exam)
#
# Decision 04/12/2026: 2 inside networks, aligned on the production addressing plan
#   VLAN 110 servers      -> 10.30.10.0/24
#   VLAN 130 exam room    -> 10.30.30.0/24
#
# RAM: 16 GB here + RTR-MUC 1 GB = 17 GB
# =====================================================================
@{
    LabName    = 'PC1-Munich'
    VMPath     = 'C:\VMs\TFE'                                  # CHECK on PC 1
    BaseImages = @{
        Server = 'C:\VMs\base\BASESRV2025.vhdx'                # CHECK on PC 1
        Client = 'C:\VMs\base\BASEW11_26H1_GEN2.vhdx'          # CHECK on PC 1
    }

    # The 3 switches are created BEFORE RTR-MUC (RTR-MUC needs them); the script then skips them.
    Switches = @(
        @{ Name = 'TFE-WAN';     Type = 'External'; NetAdapter = 'Ethernet' }   # classroom LAN = "Internet". CHECK: Get-NetAdapter
        @{ Name = 'MUC-Servers'; Type = 'Private' }   # 10.30.10.0/24 - gateway RTR-MUC 10.30.10.1
        @{ Name = 'MUC-Exam';    Type = 'Private' }   # 10.30.30.0/24 - gateway RTR-MUC 10.30.30.1
    )

    VMs = @(
        # DC-MUC asks DC01 first (it needs the HQ to join and replicate), itself second once promoted
        @{ Name = 'DC-MUC'; Role = 'Domain controller, AD site Munich'; Base = 'Server'; MemoryGB = 2; CPU = 2
           Nics = @( @{ Switch = 'MUC-Servers'; IP = '10.30.10.10/24'; Gateway = '10.30.10.1'; Dns = @('10.10.20.10', '127.0.0.1') } ) }

        @{ Name = 'FS-MUC'; Role = 'File server, DFS-R target'; Base = 'Server'; MemoryGB = 2; CPU = 2
           Nics = @( @{ Switch = 'MUC-Servers'; IP = '10.30.10.11/24'; Gateway = '10.30.10.1'; Dns = @('10.30.10.10', '10.10.20.10') } ) }

        @{ Name = 'EXAMPC01'; Role = 'Exam room PC (kiosk)'; Base = 'Client'; MemoryGB = 4; CPU = 2; Tpm = $false
           Nics = @( @{ Switch = 'MUC-Exam'; IP = '10.30.30.21/24'; Gateway = '10.30.30.1'; Dns = @('10.30.10.10', '10.10.20.10') } ) }
        @{ Name = 'EXAMPC02'; Role = 'Exam room PC (kiosk)'; Base = 'Client'; MemoryGB = 4; CPU = 2; Tpm = $false
           Nics = @( @{ Switch = 'MUC-Exam'; IP = '10.30.30.22/24'; Gateway = '10.30.30.1'; Dns = @('10.30.10.10', '10.10.20.10') } ) }

        # A student at home: on the classroom LAN ("Internet"), NOT in the domain
        @{ Name = 'STUDENT01'; Role = 'Student PC at home'; Base = 'Client'; MemoryGB = 4; CPU = 2; Tpm = $false
           Nics = @( @{ Switch = 'TFE-WAN' } ) }   # DHCP from the classroom LAN
    )
}
