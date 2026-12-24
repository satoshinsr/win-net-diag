#Requires -Version 5.1

<#
.SYNOPSIS
Lists the IPv4 route table and flags default routes that compete with each other.

.DESCRIPTION
Windows chooses between routes to the same destination by effective metric: the route metric plus the
interface metric, lowest first. Default routes come first in the output, in that order, with their place
in DefaultRank.

Two connected default routes with the same effective metric are Flagged, because the metric no longer
decides which one is used. A higher-metric default route is marked Review, and so is one on a
disconnected interface. The pair 0.0.0.0/1 and 128.0.0.0/1, which VPN clients add to override the
default route, is also marked Review.

The script reads the active route table and sends no traffic. IPv6 routes are not covered. Read-only.

.PARAMETER OutputPath
Optional report file. The extension picks the format: .csv or .json. Without it, nothing is written to disk.

.PARAMETER Force
Replace OutputPath if it already exists.

.EXAMPLE
.\Get-RouteTableSnapshot.ps1 | Where-Object DefaultRank | Format-Table NextHop, InterfaceAlias, EffectiveMetric, Status

.EXAMPLE
.\Get-RouteTableSnapshot.ps1 -OutputPath .\routes.json
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [string] $OutputPath,
    [switch] $Force
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$columns = 'ComputerName', 'DestinationPrefix', 'NextHop', 'InterfaceIndex', 'InterfaceAlias', 'InterfaceState',
    'RouteMetric', 'InterfaceMetric', 'EffectiveMetric', 'DefaultRank', 'Status', 'Reason'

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

foreach ($name in 'Get-NetRoute', 'Get-NetIPInterface') {
    if (-not (Get-Command -Name $name -ErrorAction SilentlyContinue)) {
        throw "$name is not available. This script needs Windows 8.1, Windows Server 2012 R2 or later."
    }
}

$interfaces = @{}
foreach ($interface in @(Get-NetIPInterface -AddressFamily IPv4)) {
    $interfaces[[int] $interface.InterfaceIndex] = $interface
}

$routes = @(foreach ($route in @(Get-NetRoute -AddressFamily IPv4 -PolicyStore ActiveStore)) {
    $index = [int] $route.InterfaceIndex
    $routeMetric = [int] $route.RouteMetric
    $interfaceMetric = $null
    $effectiveMetric = $null
    $state = 'Unknown'
    if ($interfaces.ContainsKey($index)) {
        $interfaceMetric = [int] $interfaces[$index].InterfaceMetric
        $effectiveMetric = $routeMetric + $interfaceMetric
        $state = [string] $interfaces[$index].ConnectionState
    }
    [pscustomobject][ordered]@{
        ComputerName      = $env:COMPUTERNAME
        DestinationPrefix = [string] $route.DestinationPrefix
        NextHop           = [string] $route.NextHop
        InterfaceIndex    = $index
        InterfaceAlias    = [string] $route.InterfaceAlias
        InterfaceState    = $state
        RouteMetric       = $routeMetric
        InterfaceMetric   = $interfaceMetric
        EffectiveMetric   = $effectiveMetric
        DefaultRank       = $null
        Status            = 'OK'
        Reason            = 'Not a default route'
    }
})

$defaults = @($routes | Where-Object { $_.DestinationPrefix -eq '0.0.0.0/0' } |
    Sort-Object -Property @{ Expression = { $_.InterfaceState -ne 'Connected' } }, EffectiveMetric, InterfaceIndex, NextHop)
$connected = @($defaults | Where-Object { $_.InterfaceState -eq 'Connected' })

$rank = 0
foreach ($route in $defaults) {
    if ($route.InterfaceState -ne 'Connected') {
        $route.Status = 'Review'
        $route.Reason = 'Default route on an interface that is not connected'
        continue
    }
    $rank++
    $route.DefaultRank = $rank
    $tied = @($connected | Where-Object { $_.EffectiveMetric -eq $route.EffectiveMetric })
    if ($tied.Count -gt 1) {
        $route.Status = 'Flagged'
        $route.Reason = "$($tied.Count) default routes share effective metric $($route.EffectiveMetric)"
    }
    elseif ($rank -eq 1) {
        $route.Reason = 'Preferred default route'
    }
    else {
        $route.Status = 'Review'
        $route.Reason = 'Second-choice default route; normal with wired and Wi-Fi both connected'
    }
}
if ($connected.Count -eq 0) {
    Write-Warning 'No connected interface has an IPv4 default route.'
}

# Two /1 routes cover every address and are more specific than /0, so they win whatever the metrics say.
$halves = @($routes | Where-Object { $_.InterfaceState -eq 'Connected' -and $_.DestinationPrefix -in '0.0.0.0/1', '128.0.0.0/1' })
if (@($halves | ForEach-Object { $_.DestinationPrefix } | Sort-Object -Unique).Count -eq 2) {
    foreach ($route in $halves) {
        $route.Status = 'Review'
        $route.Reason = 'Half of a pair that overrides the default route; usual for a full-tunnel VPN'
    }
}

$others = @($routes | Where-Object { $_.DestinationPrefix -ne '0.0.0.0/0' } |
    Sort-Object -Property @{ Expression = { [version] $_.DestinationPrefix.Split('/')[0] } },
        @{ Expression = { [int] $_.DestinationPrefix.Split('/')[1] } }, EffectiveMetric, InterfaceIndex)
$rows = @($defaults) + @($others)

if ($OutputPath -and $PSCmdlet.ShouldProcess($OutputPath, 'Write report')) {
    Save-Report -Rows $rows -Columns $columns -Path $OutputPath -Overwrite:$Force
}

$rows
