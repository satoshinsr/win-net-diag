#Requires -Version 5.1

<#
.SYNOPSIS
Asks each DNS server for each host name and reports the answer, the time taken and any failure.

.DESCRIPTION
One row per server and name. By default the servers are those set on active adapters. Asking each one
separately shows a dead secondary resolver, which normal browsing tends to hide.

A failed lookup is Flagged. A slow answer, or a name with no record of the requested type, is marked
Review. The hosts file, LLMNR and NetBIOS are not used.

The script sends one lookup per row to the servers listed, and those servers can log the names. It
changes nothing. -WhatIf stops the report file being written, not the lookups.

.PARAMETER HostName
Names to look up. Default example.com and example.org.

.PARAMETER Server
DNS server addresses to ask. Default is every server set on an active adapter.

.PARAMETER RecordType
A (IPv4, the default) or AAAA (IPv6).

.PARAMETER SlowMilliseconds
Answers slower than this are marked Review. Default 200.

.PARAMETER OutputPath
Optional report file. The extension picks the format: .csv or .json. Without it, nothing is written to disk.

.PARAMETER Force
Replace OutputPath if it already exists.

.EXAMPLE
.\Get-DnsHealthCheck.ps1 | Format-Table Server, HostName, Result, LatencyMs, Status

.EXAMPLE
.\Get-DnsHealthCheck.ps1 -HostName files.lab.example -Server 10.0.10.53 -OutputPath .\dns.csv
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [ValidateNotNullOrEmpty()]
    [string[]] $HostName = @('example.com', 'example.org'),
    [string[]] $Server = @(),
    [ValidateSet('A', 'AAAA')]
    [string] $RecordType = 'A',
    [ValidateRange(1, 60000)]
    [int] $SlowMilliseconds = 200,
    [string] $OutputPath,
    [switch] $Force
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$columns = 'ComputerName', 'Server', 'HostName', 'RecordType', 'Result', 'Answers', 'LatencyMs', 'Status', 'Reason'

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

function Get-ConfiguredServer {
    $active = @(Get-NetAdapter | Where-Object { $_.Status -eq 'Up' } | ForEach-Object { [int] $_.InterfaceIndex })
    # Windows lists fec0:0:0:ffff::1 to ::3 where no IPv6 resolver is set. They are placeholders.
    Get-DnsClientServerAddress | Where-Object { $active -contains [int] $_.InterfaceIndex } |
        ForEach-Object { $_.ServerAddresses } | Where-Object { $_ -and $_ -notlike 'fec0:0:0:ffff::*' } |
        Select-Object -Unique
}

if (-not (Get-Command -Name Resolve-DnsName -ErrorAction SilentlyContinue)) {
    throw 'Resolve-DnsName is not available. This script needs Windows 8.1, Windows Server 2012 R2 or later.'
}

$servers = @($Server)
if ($servers.Count -eq 0) {
    $servers = @(Get-ConfiguredServer)
}
if ($servers.Count -eq 0) {
    throw 'No active adapter has a DNS server set. Name one with -Server.'
}

$rows = @(foreach ($address in $servers) {
    foreach ($name in $HostName) {
        $answers = @()
        $result = 'Resolved'
        $status = 'OK'
        $reason = 'Answered'
        $timer = [System.Diagnostics.Stopwatch]::StartNew()
        try {
            $records = @(Resolve-DnsName -Name $name -Type $RecordType -Server $address -DnsOnly -NoHostsFile)
            $latency = [Math]::Round($timer.Elapsed.TotalMilliseconds, 1)
            # A name without this record type can still return its zone's SOA record, which is not an answer.
            $answers = @($records | Where-Object { [string] $_.Type -eq $RecordType -and [string] $_.Section -eq 'Answer' } |
                ForEach-Object { [string] $_.IPAddress })
            if ($answers.Count -eq 0) {
                $result = 'NoRecord'
                $status = 'Review'
                $reason = "The server answered, but the name has no $RecordType record"
            }
            elseif ($latency -gt $SlowMilliseconds) {
                $status = 'Review'
                $reason = "Slower than $SlowMilliseconds ms"
            }
        }
        catch {
            $latency = [Math]::Round($timer.Elapsed.TotalMilliseconds, 1)
            $status = 'Flagged'
            $code = $_.FullyQualifiedErrorId.Split(',')[0]
            if ($code -eq 'DNS_ERROR_RCODE_NAME_ERROR') {
                $result = 'NameNotFound'
                $reason = 'The server says the name does not exist'
            }
            elseif ($code -eq 'ERROR_TIMEOUT') {
                $result = 'TimedOut'
                $reason = 'The server did not answer'
            }
            else {
                $result = 'Failed'
                $reason = $_.Exception.Message
            }
        }

        [pscustomobject][ordered]@{
            ComputerName = $env:COMPUTERNAME
            Server       = $address
            HostName     = $name
            RecordType   = $RecordType
            Result       = $result
            Answers      = $answers -join '; '
            LatencyMs    = $latency
            Status       = $status
            Reason       = $reason
        }
    }
})

if ($OutputPath -and $PSCmdlet.ShouldProcess($OutputPath, 'Write report')) {
    Save-Report -Rows $rows -Columns $columns -Path $OutputPath -Overwrite:$Force
}

$rows
