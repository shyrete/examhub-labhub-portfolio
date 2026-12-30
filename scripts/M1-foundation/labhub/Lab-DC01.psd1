@{
    VMName            = 'LAB-DC01'
    Generation        = 2
    MemoryStartupMB   = 2048
    ProcessorCount    = 2
    BaseVhdPath       = 'C:\VMs\BASE\BASESRV2025.vhdx'
    DifferencingPath  = 'C:\VMs\TFE\LAB-DC01\LAB-DC01.vhdx'
    SwitchName        = 'LAB-Servers' # À ajuster au nom exact du switch LabHub
    StaticIP          = '10.60.0.10'
    PrefixLength      = 24
    DefaultGateway    = '10.60.0.1'
    DnsServer         = '127.0.0.1'
    DomainName        = 'labs.eubs.lab'
    Role              = 'DomainController'
}