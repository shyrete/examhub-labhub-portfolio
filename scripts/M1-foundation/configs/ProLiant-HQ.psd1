# =====================================================================
# ProLiant - HQ / Siege ExamHub (production: Geneva HQ, zones VLAN 10-40)
# Replaces PC2-ExamHub.psd1 since the HQ moved to the HPE ProLiant (decision 03/12/2026).
# Run:  .\Deploy-Lab.ps1 -Config .\configs\ProLiant-HQ.psd1 -WhatIf   (then without -WhatIf)
#
# Already built BY HAND, so NOT in this file (the script would stop on them, they are not tagged):
#   - RTR-HQ  pfSense 2.9.2   WAN 10.2.6.240 (switch External, SET)  LAN 10.10.20.1
#   - DC01    10.10.20.10     forest corp.eubs.lab
#
# Lab decision 04/12/2026: ONE inside network for the whole HQ = 10.10.20.0/24 (switch SW-HQ).
# The VLANs 10-40 stay described "en production" in the report.
#
# RAM: 24 GB here + RTR-HQ 1 GB + DC01 2 GB = 27 GB (cahier, section 5)
# =====================================================================
@{
    LabName    = 'ProLiant-HQ'
    VMPath     = 'D:\VMs\TFE'                                  # CHECK: same folder as on the ProLiant
    BaseImages = @{
        Server = 'D:\VMs\base\BASESRV2025.vhdx'                # CHECK: the base DC01 already uses
    }

    # SW-HQ already exists (created for RTR-HQ) -> the script just skips it.
    # NO External switch here: the ProLiant already has its SET switch "External".
    Switches = @(
        @{ Name = 'SW-HQ'; Type = 'Private' }                  # 10.10.20.0/24, gateway RTR-HQ 10.10.20.1
    )

    VMs = @(
        # --- ExamHub web (M2): 2 IIS nodes in an NLB cluster -> MAC spoofing for NLB unicast
        @{ Name = 'EXWEB01'; Role = 'IIS + NLB node'; Base = 'Server'; MemoryGB = 2; CPU = 2; MacSpoofing = $true
           Nics = @( @{ Switch = 'SW-HQ'; IP = '10.10.20.21/24'; Gateway = '10.10.20.1'; Dns = '10.10.20.10' } ) }
        @{ Name = 'EXWEB02'; Role = 'IIS + NLB node'; Base = 'Server'; MemoryGB = 2; CPU = 2; MacSpoofing = $true
           Nics = @( @{ Switch = 'SW-HQ'; IP = '10.10.20.22/24'; Gateway = '10.10.20.1'; Dns = '10.10.20.10' } ) }

        # --- ExamHub data (M3): SQL Server 2022 Standard, Always On basic AG
        @{ Name = 'EXSQL01'; Role = 'SQL Server Standard - AG replica'; Base = 'Server'; MemoryGB = 6; CPU = 2
           Nics = @( @{ Switch = 'SW-HQ'; IP = '10.10.20.31/24'; Gateway = '10.10.20.1'; Dns = '10.10.20.10' } ) }
        @{ Name = 'EXSQL02'; Role = 'SQL Server Standard - AG replica'; Base = 'Server'; MemoryGB = 6; CPU = 2
           Nics = @( @{ Switch = 'SW-HQ'; IP = '10.10.20.32/24'; Gateway = '10.10.20.1'; Dns = '10.10.20.10' } ) }

        # --- Storage (M8): DFS1 + DFS2 replace the old S2D nodes EXFS01/02 (decision 01/12/2026)
        @{ Name = 'DFS1'; Role = 'File server DFS namespace + DFS-R'; Base = 'Server'; MemoryGB = 2; CPU = 2
           Nics = @( @{ Switch = 'SW-HQ'; IP = '10.10.20.41/24'; Gateway = '10.10.20.1'; Dns = '10.10.20.10' } ) }
        @{ Name = 'DFS2'; Role = 'File server DFS namespace + DFS-R'; Base = 'Server'; MemoryGB = 2; CPU = 2
           Nics = @( @{ Switch = 'SW-HQ'; IP = '10.10.20.42/24'; Gateway = '10.10.20.1'; Dns = '10.10.20.10' } ) }

        # --- Admin (M7): Windows Admin Center + Entra Connect + app proxy connector
        @{ Name = 'ADMIN01'; Role = 'WAC + Entra Connect + app proxy connector'; Base = 'Server'; MemoryGB = 4; CPU = 2
           Nics = @( @{ Switch = 'SW-HQ'; IP = '10.10.20.50/24'; Gateway = '10.10.20.1'; Dns = '10.10.20.10' } ) }
    )
}
