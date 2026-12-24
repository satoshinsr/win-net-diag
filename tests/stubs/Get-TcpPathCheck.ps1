# Stand-in for the real script. Returns invented rows and opens no connections.
[CmdletBinding(SupportsShouldProcess = $true)]
param([string[]] $Target, [int] $TimeoutMilliseconds, [string] $OutputPath)

$rows = @(
    'ComputerName,Target,HostName,Port,Address,Result,LatencyMs,Status,Reason'
    'LAB-WS01,web01.lab.example:443,web01.lab.example,443,192.0.2.80,Open,4.2,OK,Connection opened'
    'LAB-WS01,web01.lab.example:8080,web01.lab.example,8080,192.0.2.80,Refused,2031.7,Flagged,The connection was refused; the port is closed or a device on the path rejected it'
    'LAB-WS01,10.0.10.20:3389,10.0.10.20,3389,10.0.10.20,TimedOut,3000.9,Flagged,"No reply; the host may be off, or a firewall dropped the attempt"'
) | ConvertFrom-Csv | ForEach-Object { $_.Port = [int] $_.Port; $_.LatencyMs = [double] $_.LatencyMs; $_ }
if ($OutputPath) { $rows | Export-Csv -LiteralPath $OutputPath -NoTypeInformation -Encoding UTF8 }
$rows
