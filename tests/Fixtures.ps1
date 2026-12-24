# Synthetic stand-ins for the Windows commands the scripts read from. Dot-source this file, then run a
# script from the same scope: PowerShell resolves these functions before the real cmdlets.
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidOverwritingBuiltInCmdlets', '', Justification = 'Replacing the cmdlets is the purpose of this file.')]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', '', Justification = 'Parameters mirror the real cmdlets.')]
param()

$env:COMPUTERNAME = 'LAB-WS01'
$fixedNow = [DateTime]::new(2026, 1, 15, 9, 30, 0, [DateTimeKind]::Utc)

function Get-Date { $fixedNow }

function Get-NetAdapter {
    [pscustomobject]@{ Name = 'Wi-Fi'; InterfaceDescription = 'Lab Wireless Adapter'; InterfaceIndex = 9; Status = 'Up'; ReceiveLinkSpeed = [uint64] 866700000 }
    [pscustomobject]@{ Name = 'Ethernet'; InterfaceDescription = 'Lab Gigabit Adapter'; InterfaceIndex = 5; Status = 'Up'; ReceiveLinkSpeed = [uint64] 1000000000 }
    [pscustomobject]@{ Name = 'Host-only'; InterfaceDescription = 'Lab Virtual Adapter'; InterfaceIndex = 14; Status = 'Up'; ReceiveLinkSpeed = [uint64] 10000000000 }
    [pscustomobject]@{ Name = 'Test bench'; InterfaceDescription = 'Lab USB Adapter'; InterfaceIndex = 17; Status = 'Up'; ReceiveLinkSpeed = [uint64] 100000000 }
    [pscustomobject]@{ Name = 'Dock'; InterfaceDescription = 'Lab Dock Adapter'; InterfaceIndex = 21; Status = 'Disconnected'; ReceiveLinkSpeed = $null }
}

function Get-NetIPAddress {
    [pscustomobject]@{ InterfaceIndex = 1; IPAddress = '127.0.0.1'; PrefixLength = 8; AddressState = 'Preferred' }
    [pscustomobject]@{ InterfaceIndex = 5; IPAddress = '10.0.10.21'; PrefixLength = 24; AddressState = 'Preferred' }
    [pscustomobject]@{ InterfaceIndex = 5; IPAddress = '2001:db8:10::21'; PrefixLength = 64; AddressState = 'Preferred' }
    [pscustomobject]@{ InterfaceIndex = 5; IPAddress = 'fe80::10:21%5'; PrefixLength = 64; AddressState = 'Preferred' }
    [pscustomobject]@{ InterfaceIndex = 9; IPAddress = '10.0.20.15'; PrefixLength = 24; AddressState = 'Preferred' }
    [pscustomobject]@{ InterfaceIndex = 14; IPAddress = '10.0.30.1'; PrefixLength = 24; AddressState = 'Preferred' }
    [pscustomobject]@{ InterfaceIndex = 17; IPAddress = '169.254.10.20'; PrefixLength = 16; AddressState = 'Preferred' }
}

function Get-DnsClientServerAddress {
    [pscustomobject]@{ InterfaceIndex = 5; ServerAddresses = @('10.0.10.53', '10.0.10.54') }
    [pscustomobject]@{ InterfaceIndex = 9; ServerAddresses = @('10.0.10.53') }
    [pscustomobject]@{ InterfaceIndex = 14; ServerAddresses = @('fec0:0:0:ffff::1', 'fec0:0:0:ffff::2', 'fec0:0:0:ffff::3') }
    [pscustomobject]@{ InterfaceIndex = 17; ServerAddresses = @() }
    [pscustomobject]@{ InterfaceIndex = 21; ServerAddresses = @('192.0.2.53') }
}

function Get-NetIPInterface {
    param([string] $AddressFamily)
    if ($AddressFamily -ne 'IPv4') { throw 'Expected IPv4 interfaces only' }
    [pscustomobject]@{ InterfaceIndex = 1; InterfaceMetric = 75; ConnectionState = 'Connected' }
    [pscustomobject]@{ InterfaceIndex = 5; InterfaceMetric = 25; ConnectionState = 'Connected' }
    [pscustomobject]@{ InterfaceIndex = 9; InterfaceMetric = 25; ConnectionState = 'Connected' }
    [pscustomobject]@{ InterfaceIndex = 14; InterfaceMetric = 35; ConnectionState = 'Connected' }
    [pscustomobject]@{ InterfaceIndex = 21; InterfaceMetric = 5; ConnectionState = 'Disconnected' }
}

function New-FakeRoute {
    param([string] $Prefix, [string] $NextHop, [int] $Index, [string] $Alias, [int] $Metric)
    [pscustomobject]@{ DestinationPrefix = $Prefix; NextHop = $NextHop; InterfaceIndex = $Index; InterfaceAlias = $Alias; RouteMetric = $Metric }
}

function Get-NetRoute {
    param([string] $AddressFamily, [string] $PolicyStore)
    if ($PolicyStore -ne 'ActiveStore') { throw 'Expected the ActiveStore' }
    New-FakeRoute '127.0.0.0/8' '0.0.0.0' 1 'Loopback Pseudo-Interface 1' 256
    New-FakeRoute '10.0.30.0/24' '0.0.0.0' 14 'Host-only' 256
    New-FakeRoute '10.0.20.0/24' '0.0.0.0' 9 'Wi-Fi' 256
    New-FakeRoute '10.0.10.0/24' '0.0.0.0' 5 'Ethernet' 256
    New-FakeRoute '0.0.0.0/0' '192.0.2.1' 21 'Dock' 0
    # Same route metric and same interface metric: the conflict the route script exists to find.
    New-FakeRoute '0.0.0.0/0' '10.0.20.1' 9 'Wi-Fi' 0
    New-FakeRoute '0.0.0.0/0' '10.0.10.1' 5 'Ethernet' 0
    if ($AddressFamily -ne 'IPv4') {
        New-FakeRoute '::/0' 'fe80::1' 5 'Ethernet' 256
    }
}

function Resolve-DnsName {
    [CmdletBinding()]
    param([string] $Name, [string] $Type, [string] $Server, [switch] $DnsOnly, [switch] $NoHostsFile)
    if ($Server -eq '10.0.10.54') {
        Write-Error -Message "$Name : This operation returned because the timeout period expired" -ErrorId 'ERROR_TIMEOUT'
        return
    }
    if ($Name -like '*.invalid') {
        Write-Error -Message "$Name : DNS name does not exist" -ErrorId 'DNS_ERROR_RCODE_NAME_ERROR'
        return
    }
    if ($Name -eq 'refused.lab.example') {
        Write-Error -Message "$Name : DNS operation refused" -ErrorId 'DNS_ERROR_RCODE_REFUSED'
        return
    }
    if ($Name -eq 'slow.lab.example') { Start-Sleep -Milliseconds 60 }
    if ($Type -eq 'AAAA') {
        # Like the real cmdlet, an empty answer carries the zone's SOA record and no IPAddress property.
        return [pscustomobject]@{ Name = $Name; Type = 'SOA'; Section = 'Authority' }
    }
    [pscustomobject]@{ Name = $Name; Type = 'CNAME'; Section = 'Answer'; NameHost = "host.$Name" }
    [pscustomobject]@{ Name = "host.$Name"; Type = 'A'; Section = 'Answer'; IPAddress = '192.0.2.80' }
    [pscustomobject]@{ Name = 'ns.lab.example'; Type = 'A'; Section = 'Additional'; IPAddress = '192.0.2.53' }
}

function New-StagedScripts {
    # Copies the scripts, then swaps the two that use the network for stubs with fixed rows.
    param([string] $Destination)
    Copy-Item -Path (Join-Path -Path $PSScriptRoot -ChildPath '../scripts/*.ps1') -Destination $Destination
    Copy-Item -Path (Join-Path -Path $PSScriptRoot -ChildPath 'stubs/*.ps1') -Destination $Destination -Force
}
