@{
    VMName            = 'LABHOST01'
    Generation        = 2
    MemoryStartupMB   = 12288       # 12 Go pour tes tests à domicile (ou 28672 pour les 28 Go du labo)
    ProcessorCount    = 4
    BaseVhdPath       = 'C:\VMs\BASE\BASESRV2025.vhdx'
    DifferencingPath  = 'C:\VMs\TFE\LABHOST01\LABHOST01.vhdx'
    SwitchName        = 'LAB-Servers'
    StaticIP          = '10.60.0.20'
    PrefixLength      = 24
    DefaultGateway    = '10.60.0.1'
    DnsServer         = '10.60.0.10' # Pointe vers LAB-DC01
    DomainName        = 'labs.eubs.lab'
    Role              = 'NestedHyperVHost'
    Nested            = $true
    MacSpoofing       = $true
}