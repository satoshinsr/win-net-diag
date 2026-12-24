#Requires -Version 5.1

<#
.SYNOPSIS
Lists active network adapters with their IP addresses, DNS servers, link speed and default gateway.

.DESCRIPTION
One row per adapter whose status is Up. An adapter is Flagged when it has a duplicate address, only a
169.254.x.x address, a gateway but no DNS server, or when no active adapter has a gateway at all. It is
marked Review when it has no usable address, or no gateway while another adapter has one.

MAC addresses and Wi-Fi network names are not collected. The script reads local configuration and sends
no traffic. Read-only.

.PARAMETER OutputPath
Optional report file. The extension picks the format: .csv or .json. Without it, nothing is written to disk.

.PARAMETER Force
Replace OutputPath if it already exists.

.EXAMPLE
.\Get-AdapterSummary.ps1 | Format-List

.EXAMPLE
.\Get-AdapterSummary.ps1 -OutputPath .\adapters.csv
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [string] $OutputPath,
    [switch] $Force
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$columns = 'ComputerName', 'InterfaceIndex', 'InterfaceAlias', 'Description', 'LinkSpeedMbps', 'IPv4', 'IPv6',
    'DnsServers', 'Gateway', 'Status', 'Reason'

function Save-Report {
    # Writes rows as CSV or JSON. Identical in the four Get-* scripts so each one can be copied and run alone.
    param([object[]] $Rows, [string[]] $Columns, [string] $Path, [switch] $Overwrite)

    $fullPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path)
    $extension = [System.IO.Path]::GetExtension($fullPath).ToLowerInvariant()
    if ($extension -notin '.csv', '.json') {
        throw "OutputPath must end in .csv or .json: $Path"
    }
    if (-not [System.IO.Directory]::Exists([System.IO.Path]::GetDirectoryName($fullPath))) {
        throw "The folder for OutputPath does not exist: $Path"
    }
    if ([System.IO.File]::Exists($fullPath) -and -not $Overwrite) {
        throw "OutputPath already exists. Use -Force to replace it: $Path"
    }

    if ($extension -eq '.json') {
        $text = ConvertTo-Json -InputObject @($Rows) -Depth 4
    }
    elseif (@($Rows).Count -eq 0) {
        $text = '"' + ($Columns -join '","') + '"'
    }
    else {
        $text = (@($Rows) | ConvertTo-Csv -NoTypeInformation) -join [Environment]::NewLine
    }
    # Excel needs the byte order mark to read a UTF-8 CSV correctly. JSON parsers prefer none.
    $encoding = New-Object System.Text.UTF8Encoding ($extension -eq '.csv')
    [System.IO.File]::WriteAllText($fullPath, $text + [Environment]::NewLine, $encoding)
}

function Get-NextHopText {
    # A next hop of all zeros means the destination is reached directly, as on many VPN adapters.
    param([string] $NextHop)
    if ($NextHop -in '0.0.0.0', '::') { 'On-link' } else { $NextHop }
}

foreach ($name in 'Get-NetAdapter', 'Get-NetIPAddress', 'Get-NetRoute', 'Get-DnsClientServerAddress') {
    if (-not (Get-Command -Name $name -ErrorAction SilentlyContinue)) {
        throw "$name is not available. This script needs Windows 8.1, Windows Server 2012 R2 or later."
    }
}

$adapters = @(Get-NetAdapter | Where-Object { $_.Status -eq 'Up' } | Sort-Object -Property InterfaceIndex)
$addresses = @(Get-NetIPAddress)
$defaultRoutes = @(Get-NetRoute -PolicyStore ActiveStore | Where-Object { $_.DestinationPrefix -in '0.0.0.0/0', '::/0' })
$dnsSettings = @(Get-DnsClientServerAddress)

$activeIndexes = @($adapters | ForEach-Object { [int] $_.InterfaceIndex })
$gatewayExists = @($defaultRoutes | Where-Object { $activeIndexes -contains [int] $_.InterfaceIndex }).Count -gt 0

$rows = @(foreach ($adapter in $adapters) {
    $index = [int] $adapter.InterfaceIndex
    $own = @($addresses | Where-Object { [int] $_.InterfaceIndex -eq $index })
    $ipv4 = @($own | Where-Object { $_.IPAddress -notlike '*:*' })
    $ipv6 = @($own | Where-Object { $_.IPAddress -like '*:*' })
    $selfAssigned = @($ipv4 | Where-Object { $_.IPAddress -like '169.254.*' })
    $usable = @($ipv4 | Where-Object { $_.IPAddress -notlike '169.254.*' }) +
        @($ipv6 | Where-Object { -not [System.Net.IPAddress]::Parse($_.IPAddress).IsIPv6LinkLocal })
    $duplicate = @($own | Where-Object { [string] $_.AddressState -eq 'Duplicate' })

    # Windows lists fec0:0:0:ffff::1 to ::3 where no IPv6 resolver is set. They are placeholders.
    $dns = @($dnsSettings | Where-Object { [int] $_.InterfaceIndex -eq $index } |
        ForEach-Object { $_.ServerAddresses } | Where-Object { $_ -and $_ -notlike 'fec0:0:0:ffff::*' })
    $gateways = @($defaultRoutes | Where-Object { [int] $_.InterfaceIndex -eq $index } |
        ForEach-Object { Get-NextHopText -NextHop $_.NextHop } | Sort-Object -Unique)

    $status = 'OK'
    $reason = 'Has an address, a gateway and DNS'
    if ($duplicate.Count -gt 0) {
        $status = 'Flagged'
        $reason = "Another device already uses $($duplicate[0].IPAddress)"
    }
    elseif ($usable.Count -eq 0 -and $selfAssigned.Count -gt 0) {
        $status = 'Flagged'
        $reason = 'Only a self-assigned 169.254.x.x address; no DHCP server answered'
    }
    elseif ($usable.Count -eq 0) {
        $status = 'Review'
        $reason = 'No usable IP address; normal for an adapter bound to a virtual switch'
    }
    elseif ($gateways.Count -eq 0 -and -not $gatewayExists) {
        $status = 'Flagged'
        $reason = 'No active adapter has a default gateway'
    }
    elseif ($gateways.Count -eq 0) {
        $status = 'Review'
        $reason = 'No default gateway; normal for host-only and lab adapters'
    }
    elseif ($dns.Count -eq 0) {
        $status = 'Flagged'
        $reason = 'Has a gateway but no DNS server'
    }

    $speed = $null
    if ($null -ne $adapter.ReceiveLinkSpeed) {
        $speed = [Math]::Round([double] $adapter.ReceiveLinkSpeed / 1000000, 1)
    }

    [pscustomobject][ordered]@{
        ComputerName   = $env:COMPUTERNAME
        InterfaceIndex = $index
        InterfaceAlias = [string] $adapter.Name
        Description    = [string] $adapter.InterfaceDescription
        LinkSpeedMbps  = $speed
        IPv4           = @($ipv4 | ForEach-Object { "$($_.IPAddress)/$($_.PrefixLength)" }) -join '; '
        IPv6           = @($ipv6 | ForEach-Object { "$($_.IPAddress.Split('%')[0])/$($_.PrefixLength)" }) -join '; '
        DnsServers     = $dns -join '; '
        Gateway        = $gateways -join '; '
        Status         = $status
        Reason         = $reason
    }
})
if ($rows.Count -eq 0) {
    Write-Warning 'No active network adapter was found.'
}

if ($OutputPath -and $PSCmdlet.ShouldProcess($OutputPath, 'Write report')) {
    Save-Report -Rows $rows -Columns $columns -Path $OutputPath -Overwrite:$Force
}

$rows
