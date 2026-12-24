#Requires -Version 5.1

<#
.SYNOPSIS
Runs the four checks and writes a timestamped folder of CSV, JSON and Markdown.

.DESCRIPTION
Creates <OutputPath>\<COMPUTER>_netdiag_<yyyyMMdd-HHmmss>\ holding one CSV per check, bundle.json with
every result, and summary.md listing what needs attention. If a check fails, the error is recorded in the
bundle and the other checks still run.

The only change it makes is creating that folder and its files. The DNS and TCP checks send traffic to the
servers and targets you name, or to the defaults. The other four scripts must be in the same folder as this
one. The output describes the internal network, so store it accordingly.

.PARAMETER OutputPath
Existing folder to create the bundle in. Default is the current folder.

.PARAMETER HostName
Passed to Get-DnsHealthCheck.ps1. Default example.com and example.org.

.PARAMETER Server
Passed to Get-DnsHealthCheck.ps1. Default is every DNS server set on an active adapter.

.PARAMETER Target
Passed to Get-TcpPathCheck.ps1. Default example.com:443.

.PARAMETER TimeoutMilliseconds
Passed to Get-TcpPathCheck.ps1. Default 3000.

.EXAMPLE
.\Export-NetDiagBundle.ps1 -OutputPath .\reports -Target server01.lab.example:443, 10.0.10.20:3389

.EXAMPLE
.\Export-NetDiagBundle.ps1 -OutputPath .\reports -WhatIf

Shows the folder it would create. The checks do not run, so no traffic is sent.
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [string] $OutputPath = '.',
    [ValidateNotNullOrEmpty()]
    [string[]] $HostName = @('example.com', 'example.org'),
    [string[]] $Server = @(),
    [ValidateNotNullOrEmpty()]
    [string[]] $Target = @('example.com:443'),
    [ValidateRange(100, 60000)]
    [int] $TimeoutMilliseconds = 3000
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Write-TextFile {
    param([string] $Path, [string] $Text)
    [System.IO.File]::WriteAllText($Path, $Text, (New-Object System.Text.UTF8Encoding $false))
}

function Format-Cell {
    param([string] $Text)
    ($Text -replace '\r?\n', ' ').Replace('|', '\|')
}

$root = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputPath)
if (-not [System.IO.Directory]::Exists($root)) {
    throw "OutputPath must be an existing folder: $OutputPath"
}

$started = Get-Date
$stamp = $started.ToString('yyyyMMdd-HHmmss', [Globalization.CultureInfo]::InvariantCulture)
$folder = Join-Path -Path $root -ChildPath "$($env:COMPUTERNAME)_netdiag_$stamp"
if ([System.IO.Directory]::Exists($folder)) {
    throw "Bundle folder already exists: $folder"
}
if (-not $PSCmdlet.ShouldProcess($folder, 'Run the four checks and write a bundle')) {
    return
}

$checks = @(
    @{ Id = 'adapters'; Title = 'Active adapters'; Script = 'Get-AdapterSummary.ps1'
        Arguments = @{}; Item = { $_.InterfaceAlias } }
    @{ Id = 'routes'; Title = 'IPv4 routes'; Script = 'Get-RouteTableSnapshot.ps1'
        Arguments = @{}; Item = { "$($_.DestinationPrefix) via $($_.NextHop) ($($_.InterfaceAlias))" } }
    @{ Id = 'dns'; Title = 'DNS lookups'; Script = 'Get-DnsHealthCheck.ps1'
        Arguments = @{ HostName = $HostName; Server = $Server }; Item = { "$($_.HostName) from $($_.Server)" } }
    @{ Id = 'tcp-paths'; Title = 'TCP paths'; Script = 'Get-TcpPathCheck.ps1'
        Arguments = @{ Target = $Target; TimeoutMilliseconds = $TimeoutMilliseconds }; Item = { $_.Target } }
)

[void] [System.IO.Directory]::CreateDirectory($folder)

$results = [ordered]@{}
$overview = New-Object System.Collections.Generic.List[string]
$details = New-Object System.Collections.Generic.List[string]
$failed = 0

foreach ($check in $checks) {
    $rows = @()
    $errorText = $null
    $arguments = $check.Arguments
    try {
        $csvPath = Join-Path -Path $folder -ChildPath "$($check.Id).csv"
        $rows = @(& (Join-Path -Path $PSScriptRoot -ChildPath $check.Script) @arguments -OutputPath $csvPath -Confirm:$false)
    }
    catch {
        $failed++
        $errorText = $_.Exception.Message
        Write-Warning "$($check.Script) failed: $errorText"
    }

    $flagged = @($rows | Where-Object { $_.Status -eq 'Flagged' })
    $review = @($rows | Where-Object { $_.Status -eq 'Review' })
    $results[$check.Id] = [ordered]@{
        Script  = $check.Script
        Error   = $errorText
        Total   = $rows.Count
        Flagged = $flagged.Count
        Review  = $review.Count
        Rows    = $rows
    }

    $details.Add('')
    $details.Add("## $($check.Title)")
    $details.Add('')
    if ($errorText) {
        $overview.Add("| $($check.Title) | failed | | |")
        $details.Add("The check failed: $(Format-Cell $errorText)")
        continue
    }
    $overview.Add("| $($check.Title) | $($rows.Count) | $($flagged.Count) | $($review.Count) |")
    $attention = @($flagged) + @($review)
    if ($attention.Count -eq 0) {
        $details.Add('Nothing flagged.')
        continue
    }
    $details.Add('| Item | Status | Reason |')
    $details.Add('| --- | --- | --- |')
    foreach ($row in $attention) {
        $item = $row | ForEach-Object -Process $check.Item
        $details.Add("| $(Format-Cell $item) | $($row.Status) | $(Format-Cell $row.Reason) |")
    }
}

$timeText = $started.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ', [Globalization.CultureInfo]::InvariantCulture)
$bundle = [ordered]@{
    ComputerName      = $env:COMPUTERNAME
    CollectedUtc      = $timeText
    PowerShellVersion = $PSVersionTable.PSVersion.ToString()
    Checks            = $results
}
Write-TextFile -Path (Join-Path -Path $folder -ChildPath 'bundle.json') -Text ((ConvertTo-Json -InputObject $bundle -Depth 6) + [Environment]::NewLine)

$summary = @(
    "# Network diagnostics: $env:COMPUTERNAME"
    ''
    "Collected $timeText with PowerShell $($PSVersionTable.PSVersion)."
    ''
    '| Check | Rows | Flagged | Review |'
    '| --- | --- | --- | --- |'
) + $overview.ToArray() + $details.ToArray()
Write-TextFile -Path (Join-Path -Path $folder -ChildPath 'summary.md') -Text (($summary -join [Environment]::NewLine) + [Environment]::NewLine)

[pscustomobject][ordered]@{
    Folder       = $folder
    Flagged      = ($results.Values | ForEach-Object { $_.Flagged } | Measure-Object -Sum).Sum
    Review       = ($results.Values | ForEach-Object { $_.Review } | Measure-Object -Sum).Sum
    FailedChecks = $failed
}
