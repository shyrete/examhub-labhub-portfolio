#Requires -RunAsAdministrator
#Requires -Modules Hyper-V
<#
.SYNOPSIS
    TFE EU ExamHub & LabHub - creates the lab VMs of ONE school PC from a config file.

.DESCRIPTION
    ONE script (the "recipe") + ONE config file per PC (the "shopping list"):
        .\Deploy-Lab.ps1 -Config .\configs\PC2-ExamHub.psd1 -WhatIf   # dry run: shows what it WOULD do
        .\Deploy-Lab.ps1 -Config .\configs\PC2-ExamHub.psd1           # does it

    What it does, in order:
      1. Pre-flight checks (admin, base images, RAM, disk, name conflicts)  -> stops BEFORE changing anything
      2. Creates the virtual switches listed in the config (skips existing ones)
      3. Creates each VM: differencing disk from the base image, extra data disks, NICs, RAM, CPU
      4. Starts the VMs, then inside each VM (PowerShell Direct): sets the IP addresses and renames the computer
    Roles (AD DS, SQL, S2D, IIS...) are NOT installed here: you build them step by step in the missions.

    SAFETY (different from vmmscript V3.ps1, which deletes ALL VMs and ALL .vhdx files):
      - Every VM it creates is tagged in its Notes:  TFE-LAB=<LabName>
      - It never modifies or deletes a VM without that tag. A name conflict with an untagged VM = stop.
      - -Remove deletes ONLY tagged VMs of this config and their own folder, after confirmation.
      - Base images are only used as read-only parents: never modified, moved or deleted.

.PARAMETER Config        Path to the .psd1 config file of this PC.
.PARAMETER Remove        Delete the VMs of this config (tagged ones only). Asks for confirmation.
.PARAMETER SkipGuestSetup Create the VMs but do not configure IP/name inside them.
#>
[CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'High')]
param(
    [Parameter(Mandatory = $true)][string]$Config,
    [switch]$Remove,
    [switch]$SkipGuestSetup
)

$ErrorActionPreference = 'Stop'

# ------------------------------------------------------------------ helpers
function Write-Step([string]$Text) { Write-Host "`n=== $Text ===" -ForegroundColor Cyan }
function Write-Ok([string]$Text)   { Write-Host "  [OK] $Text" -ForegroundColor Green }
function Write-Skip([string]$Text) { Write-Host "  [--] $Text" -ForegroundColor DarkGray }
function Write-Warn([string]$Text) { Write-Host "  [!!] $Text" -ForegroundColor Yellow }

# Reused from vmmscript V3.ps1 (WaitFor-VM): wait until PowerShell Direct answers inside the VM.
function Wait-VMReady {
    param([string]$VMName, [pscredential]$Credential, [int]$TimeoutMinutes = 20, [string]$ExpectedName)
    $deadline = (Get-Date).AddMinutes($TimeoutMinutes)
    while ((Get-Date) -lt $deadline) {
        try {
            $name = Invoke-Command -VMName $VMName -Credential $Credential -ErrorAction Stop -ScriptBlock { $env:COMPUTERNAME }
            if (-not $ExpectedName -or $name -eq $ExpectedName) { return $true }
        } catch { }
        Start-Sleep -Seconds 10
    }
    throw "Timeout: $VMName did not answer within $TimeoutMinutes minutes."
}

# "10.10.30.11/24" -> @{ IP = '10.10.30.11'; Prefix = 24 }
function Split-Cidr([string]$Cidr) {
    $parts = $Cidr.Split('/')
    if ($parts.Count -ne 2) { throw "Bad address '$Cidr': use the form 10.10.30.11/24" }
    @{ IP = $parts[0]; Prefix = [int]$parts[1] }
}

# ------------------------------------------------------------------ load config
$cfg = Import-PowerShellDataFile -Path $Config
$tag = "TFE-LAB=$($cfg.LabName)"
$logDir = Join-Path $cfg.VMPath 'Logs'
New-Item -ItemType Directory -Path $logDir -Force -WhatIf:$false | Out-Null
Start-Transcript -Path (Join-Path $logDir ("Deploy-{0}-{1:yyyyMMdd-HHmmss}.log" -f $cfg.LabName, (Get-Date))) -WhatIf:$false | Out-Null

try {
    Write-Host "TFE lab: $($cfg.LabName)  |  VMs: $($cfg.VMs.Count)  |  Folder: $($cfg.VMPath)" -ForegroundColor White
    if ($WhatIfPreference) { Write-Warn "DRY RUN (-WhatIf): nothing will be changed." }

    # ============================================================== REMOVE MODE
    if ($Remove) {
        Write-Step "Remove the VMs of $($cfg.LabName) (tagged VMs only)"
        foreach ($v in $cfg.VMs) {
            $vm = Get-VM -Name $v.Name -ErrorAction SilentlyContinue
            if (-not $vm)                 { Write-Skip "$($v.Name): does not exist"; continue }
            if ($vm.Notes -notmatch [regex]::Escape($tag)) { Write-Warn "$($v.Name): NOT tagged '$tag' -> left untouched"; continue }
            $folder = Join-Path $cfg.VMPath $v.Name
            if ($PSCmdlet.ShouldProcess("$($v.Name) and folder $folder", 'DELETE (cannot be undone)')) {
                Stop-VM -VM $vm -TurnOff -Force -ErrorAction SilentlyContinue
                Remove-VM -VM $vm -Force
                if (Test-Path $folder) { Remove-Item -Path $folder -Recurse -Force }
                Write-Ok "$($v.Name) deleted"
            }
        }
        Write-Warn "Virtual switches are kept on purpose (removing an External switch cuts the PC's network)."
        return
    }

    # ============================================================== 1. PRE-FLIGHT
    Write-Step '1. Pre-flight checks'
    foreach ($b in $cfg.BaseImages.GetEnumerator()) {
        if (-not (Test-Path $b.Value)) { throw "Base image '$($b.Key)' not found: $($b.Value)" }
        Write-Ok "Base image $($b.Key): $($b.Value)"
    }

    $needGB = ($cfg.VMs | ForEach-Object { $_.MemoryGB } | Measure-Object -Sum).Sum
    $freeGB = [math]::Round((Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory / 1MB, 1)
    if ($needGB -gt $freeGB - 4) { Write-Warn "RAM: the VMs need $needGB GB, only $freeGB GB free (keep ~4 GB for the host)." }
    else { Write-Ok "RAM: $needGB GB needed, $freeGB GB free" }

    $drive = (Split-Path -Qualifier $cfg.VMPath).TrimEnd(':')
    $freeDisk = [math]::Round((Get-PSDrive $drive).Free / 1GB)
    Write-Ok "Disk ${drive}: $freeDisk GB free"

    $conflicts = foreach ($v in $cfg.VMs) {
        $vm = Get-VM -Name $v.Name -ErrorAction SilentlyContinue
        if ($vm -and $vm.Notes -notmatch [regex]::Escape($tag)) { $v.Name }
    }
    if ($conflicts) { throw "A VM with the same name already exists and does NOT belong to this lab: $($conflicts -join ', '). Nothing was changed." }
    Write-Ok 'No name conflict with VMs from other labs'

    foreach ($s in $cfg.Switches | Where-Object { $_.Type -eq 'External' }) {
        if (-not (Get-VMSwitch -Name $s.Name -ErrorAction SilentlyContinue) -and -not (Get-NetAdapter -Name $s.NetAdapter -ErrorAction SilentlyContinue)) {
            throw "Network adapter '$($s.NetAdapter)' not found for switch $($s.Name). Check with Get-NetAdapter and fix the config. Nothing was changed."
        }
    }
    Write-Ok 'Network adapter for the External switch found'

    if (-not $SkipGuestSetup -and -not $WhatIfPreference) {
        $cred = Get-Credential -UserName 'Administrator' -Message 'Local Administrator password of the BASE images (used inside the VMs)'
    }

    # ============================================================== 2. SWITCHES
    Write-Step '2. Virtual switches'
    foreach ($s in $cfg.Switches) {
        if (Get-VMSwitch -Name $s.Name -ErrorAction SilentlyContinue) { Write-Skip "$($s.Name) already exists"; continue }
        if ($PSCmdlet.ShouldProcess($s.Name, "Create $($s.Type) switch")) {
            if ($s.Type -eq 'External') {
                Write-Warn "Creating External switch on '$($s.NetAdapter)': the PC's network drops for a few seconds."
                New-VMSwitch -Name $s.Name -NetAdapterName $s.NetAdapter -AllowManagementOS $true | Out-Null
            } else {
                New-VMSwitch -Name $s.Name -SwitchType $s.Type | Out-Null
            }
            Write-Ok "$($s.Name) ($($s.Type))"
        }
    }

    # ============================================================== 3. VMs
    Write-Step '3. Virtual machines'
    $created = @()
    foreach ($v in $cfg.VMs) {
        if (Get-VM -Name $v.Name -ErrorAction SilentlyContinue) { Write-Skip "$($v.Name) already exists (tagged): skipped"; continue }
        $folder = Join-Path $cfg.VMPath $v.Name
        $osDisk = Join-Path $folder "$($v.Name).vhdx"
        $parent = $cfg.BaseImages[$v.Base]
        if (-not $parent) { throw "$($v.Name): unknown Base '$($v.Base)' (use a key of BaseImages)" }

        if ($PSCmdlet.ShouldProcess($v.Name, "Create VM ($($v.MemoryGB) GB, $($v.CPU) vCPU, base $($v.Base))")) {
            New-Item -ItemType Directory -Path $folder -Force | Out-Null
            # Differencing disk: stores only this VM's changes; the base stays untouched (read-only parent)
            New-VHD -Path $osDisk -ParentPath $parent -Differencing | Out-Null

            $firstNic = $v.Nics[0]
            New-VM -Name $v.Name -Generation 2 -MemoryStartupBytes ([int64]$v.MemoryGB * 1GB) -VHDPath $osDisk `
                   -Path $cfg.VMPath -SwitchName $firstNic.Switch | Out-Null
            Set-VM -Name $v.Name -StaticMemory -ProcessorCount $v.CPU -AutomaticCheckpointsEnabled $false `
                   -Notes "$tag | $($v.Role)"
            Rename-VMNetworkAdapter -VMName $v.Name -NewName $firstNic.Switch

            # Extra network cards (routers, S2D storage network...)
            for ($i = 1; $i -lt $v.Nics.Count; $i++) {
                Add-VMNetworkAdapter -VMName $v.Name -SwitchName $v.Nics[$i].Switch -Name $v.Nics[$i].Switch
            }
            # NLB in unicast mode and nested Hyper-V both need MAC address spoofing
            if ($v.MacSpoofing) { Get-VMNetworkAdapter -VMName $v.Name | Set-VMNetworkAdapter -MacAddressSpoofing On }
            # Nested virtualization (LABHOST01): Hyper-V inside the VM
            if ($v.Nested) { Set-VMProcessor -VMName $v.Name -ExposeVirtualizationExtensions $true }
            # Windows 11 needs a virtual TPM
            if ($v.Tpm) { Set-VMKeyProtector -VMName $v.Name -NewLocalKeyProtector; Enable-VMTPM -VMName $v.Name }
            # Data disks (S2D nodes): normal dynamic disks, NOT differencing
            for ($d = 1; $d -le [int]$v.DataDisks; $d++) {
                $dd = Join-Path $folder ("{0}-data{1}.vhdx" -f $v.Name, $d)
                New-VHD -Path $dd -SizeBytes ([int64]$v.DataDiskGB * 1GB) -Dynamic | Out-Null
                Add-VMHardDiskDrive -VMName $v.Name -Path $dd
            }
            Write-Ok "$($v.Name) created"
            $created += $v
        }
    }

    if ($WhatIfPreference) { Write-Warn 'Dry run finished: run again without -WhatIf to apply.'; return }
    if ($SkipGuestSetup)    { Write-Warn 'Guest setup skipped (-SkipGuestSetup).'; return }

    # ============================================================== 4. START + GUEST SETUP
    Write-Step '4. Start VMs and configure them (PowerShell Direct)'
    foreach ($v in $created) { Start-VM -Name $v.Name; Write-Ok "$($v.Name) started" }

    foreach ($v in $created) {
        Write-Host "  ... $($v.Name): waiting for Windows" -ForegroundColor Gray
        Wait-VMReady -VMName $v.Name -Credential $cred | Out-Null

        # Match each NIC inside Windows by its MAC address (the order inside Windows is not guaranteed)
        $nicSettings = foreach ($n in $v.Nics) {
            $mac = (Get-VMNetworkAdapter -VMName $v.Name -Name $n.Switch).MacAddress
            $addr = if ($n.IP) { Split-Cidr $n.IP } else { $null }
            @{ Mac = $mac; Alias = $n.Switch; IP = $addr.IP; Prefix = $addr.Prefix; Gateway = $n.Gateway; Dns = $n.Dns }
        }

        Invoke-Command -VMName $v.Name -Credential $cred -ArgumentList (,$nicSettings) -ScriptBlock {
            param($nics)
            foreach ($n in $nics) {
                $a = Get-NetAdapter | Where-Object { ($_.MacAddress -replace '-', '') -eq $n.Mac }
                if (-not $a) { Write-Warning "No adapter with MAC $($n.Mac)"; continue }
                Rename-NetAdapter -InputObject $a -NewName $n.Alias
                if (-not $n.IP) { continue }   # e.g. WAN left on DHCP
                Set-NetIPInterface -InterfaceAlias $n.Alias -Dhcp Disabled
                Get-NetIPAddress -InterfaceAlias $n.Alias -AddressFamily IPv4 -ErrorAction SilentlyContinue | Remove-NetIPAddress -Confirm:$false
                Get-NetRoute -InterfaceAlias $n.Alias -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object DestinationPrefix -eq '0.0.0.0/0' | Remove-NetRoute -Confirm:$false
                $p = @{ InterfaceAlias = $n.Alias; IPAddress = $n.IP; PrefixLength = $n.Prefix }
                if ($n.Gateway) { $p.DefaultGateway = $n.Gateway }
                New-NetIPAddress @p | Out-Null
                if ($n.Dns) { Set-DnsClientServerAddress -InterfaceAlias $n.Alias -ServerAddresses $n.Dns }
            }
        }
        Write-Ok "$($v.Name): IP addresses set"

        try {
            Invoke-Command -VMName $v.Name -Credential $cred -ArgumentList $v.Name -ScriptBlock {
                param($newName) if ($env:COMPUTERNAME -ne $newName) { Rename-Computer -NewName $newName -Force -Restart }
            }
        } catch { }   # the restart cuts the PowerShell Direct session: that is expected
        Wait-VMReady -VMName $v.Name -Credential $cred -ExpectedName $v.Name | Out-Null
        Write-Ok "$($v.Name): renamed and restarted"
    }

    # ============================================================== SUMMARY
    Write-Step 'Summary'
    Get-VM | Where-Object Notes -match ([regex]::Escape($tag)) |
        Select-Object Name, State, @{n = 'RAM (GB)'; e = { $_.MemoryStartup / 1GB } }, ProcessorCount, @{n = 'Role'; e = { ($_.Notes -split '\| ')[1] } } |
        Format-Table -AutoSize
}
finally {
    Stop-Transcript -ErrorAction SilentlyContinue | Out-Null
}
