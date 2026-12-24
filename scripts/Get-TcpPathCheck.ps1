#Requires -Version 5.1

<#
.SYNOPSIS
Tests whether a TCP connection opens to each host and port you list.

.DESCRIPTION
Resolves each name, opens a connection, closes it and reports the result. Refused and TimedOut are kept
apart because they point to different faults: a refusal means something answered and rejected the
connection, while a timeout means nothing came back. Anything other than Open is Flagged.

If a name has several addresses, they are tried in order until one opens. No data is sent over the
connection, so an open port does not prove the service behind it works. The attempt can appear in the
target's logs, so test only systems you are responsible for.

It changes nothing. -WhatIf stops the report file being written, not the connections.

.PARAMETER Target
Host and port pairs such as server01.lab.example:443. Put IPv6 addresses in brackets: [2001:db8::10]:443.
Default example.com:443.

.PARAMETER TimeoutMilliseconds
How long to wait for the name lookup, and then for each address. Default 3000.

.PARAMETER OutputPath
Optional report file. The extension picks the format: .csv or .json. Without it, nothing is written to disk.

.PARAMETER Force
Replace OutputPath if it already exists.

.EXAMPLE
.\Get-TcpPathCheck.ps1 -Target server01.lab.example:443, 10.0.10.20:3389

.EXAMPLE
.\Get-TcpPathCheck.ps1 -Target server01.lab.example:445 -TimeoutMilliseconds 1000 -OutputPath .\tcp.csv
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [ValidateNotNullOrEmpty()]
    [string[]] $Target = @('example.com:443'),
    [ValidateRange(100, 60000)]
    [int] $TimeoutMilliseconds = 3000,
    [string] $OutputPath,
    [switch] $Force
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$columns = 'ComputerName', 'Target', 'HostName', 'Port', 'Address', 'Result', 'LatencyMs', 'Status', 'Reason'
$reasons = @{
    Open            = 'Connection opened'
    Refused         = 'The connection was refused; the port is closed or a device on the path rejected it'
    TimedOut        = 'No reply; the host may be off, or a firewall dropped the attempt'
    Unreachable     = 'No route to the host or network'
    NameNotResolved = 'The name could not be turned into an address'
}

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

function ConvertTo-Endpoint {
    param([string] $Text)

    if ($Text -notmatch '^(?:\[(?<v6>[^\]]+)\]|(?<name>[^:\[\]\s/]+)):(?<port>\d{1,5})$') {
        throw "Target must look like host:port or [IPv6]:port: $Text"
    }
    $found = $Matches
    $hostPart = if ($found.ContainsKey('v6')) { $found['v6'] } else { $found['name'] }
    $port = [int] $found['port']
    $parsed = $null
    if ($found.ContainsKey('v6') -and -not [System.Net.IPAddress]::TryParse($hostPart, [ref] $parsed)) {
        throw "Not a valid IPv6 address: $Text"
    }
    if ($port -lt 1 -or $port -gt 65535) {
        throw "Port must be between 1 and 65535: $Text"
    }
    [pscustomobject]@{ Target = $Text; HostName = $hostPart; Port = $port }
}

function Resolve-Endpoint {
    param([string] $Name, [int] $Timeout)

    $parsed = $null
    if ([System.Net.IPAddress]::TryParse($Name, [ref] $parsed)) {
        return $parsed
    }
    $task = [System.Net.Dns]::GetHostAddressesAsync($Name)
    # WaitAny returns -1 on a timeout and, unlike Wait, does not throw when the task fails.
    if ([System.Threading.Tasks.Task]::WaitAny(@($task), $Timeout) -ge 0 -and -not $task.IsFaulted) {
        $task.Result
    }
}

function Test-TcpPort {
    param([System.Net.IPAddress] $Address, [int] $Port, [int] $Timeout)

    $client = New-Object System.Net.Sockets.TcpClient ($Address.AddressFamily)
    $timer = [System.Diagnostics.Stopwatch]::StartNew()
    try {
        $task = $client.ConnectAsync($Address, $Port)
        $finished = [System.Threading.Tasks.Task]::WaitAny(@($task), $Timeout) -ge 0
        $elapsed = [Math]::Round($timer.Elapsed.TotalMilliseconds, 1)
        $result = 'Open'
        $detail = ''
        if (-not $finished) {
            $result = 'TimedOut'
        }
        elseif ($task.IsFaulted) {
            $failure = $task.Exception.GetBaseException()
            $result = 'Failed'
            $detail = $failure.Message
            if ($failure -is [System.Net.Sockets.SocketException]) {
                switch ([string] $failure.SocketErrorCode) {
                    'ConnectionRefused' { $result = 'Refused' }
                    'TimedOut' { $result = 'TimedOut' }
                    { $_ -in 'HostUnreachable', 'NetworkUnreachable' } { $result = 'Unreachable' }
                }
            }
        }
        [pscustomobject]@{ Address = [string] $Address; Result = $result; LatencyMs = $elapsed; Detail = $detail }
    }
    finally {
        $client.Close()
    }
}

# Every target is parsed before the first connection, so a typing mistake stops the run early.
$endpoints = @($Target | ForEach-Object { ConvertTo-Endpoint -Text $_ })

$rows = @(foreach ($endpoint in $endpoints) {
    $attempt = [pscustomobject]@{ Address = ''; Result = 'NameNotResolved'; LatencyMs = $null; Detail = '' }
    foreach ($address in @(Resolve-Endpoint -Name $endpoint.HostName -Timeout $TimeoutMilliseconds)) {
        $attempt = Test-TcpPort -Address $address -Port $endpoint.Port -Timeout $TimeoutMilliseconds
        if ($attempt.Result -eq 'Open') {
            break
        }
    }

    [pscustomobject][ordered]@{
        ComputerName = $env:COMPUTERNAME
        Target       = $endpoint.Target
        HostName     = $endpoint.HostName
        Port         = $endpoint.Port
        Address      = $attempt.Address
        Result       = $attempt.Result
        LatencyMs    = $attempt.LatencyMs
        Status       = if ($attempt.Result -eq 'Open') { 'OK' } else { 'Flagged' }
        Reason       = if ($reasons.ContainsKey($attempt.Result)) { $reasons[$attempt.Result] } else { $attempt.Detail }
    }
})

if ($OutputPath -and $PSCmdlet.ShouldProcess($OutputPath, 'Write report')) {
    Save-Report -Rows $rows -Columns $columns -Path $OutputPath -Overwrite:$Force
}

$rows
