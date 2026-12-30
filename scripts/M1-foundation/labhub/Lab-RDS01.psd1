@{
    VMName            = 'LABRDS01'
    Generation        = 2
    MemoryStartupMB   = 4096        # Ajuste à 3072 ou 4096 selon la RAM libre sur ton PC physique
    ProcessorCount    = 2
    BaseVhdPath       = 'C:\VMs\BASE\BASESRV2025.vhdx'
    DifferencingPath  = 'C:\VMs\TFE\LABRDS01\LABRDS01.vhdx'
    SwitchName        = 'LAB-Servers' # Remplace par le nom exact de ton switch réseau LabHub
    StaticIP          = '10.60.0.11'
    PrefixLength      = 24
    DefaultGateway    = '10.60.0.1'
    DnsServer         = '10.60.0.10' # Pointe vers LAB-DC01 pour la résolution et la jonction au domaine labs.eubs.lab
    DomainName        = 'labs.eubs.lab'
    Role              = 'RDGatewayWeb'
}