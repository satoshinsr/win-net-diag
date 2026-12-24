# Stand-in for the real script. Returns invented rows and sends no DNS queries.
[CmdletBinding(SupportsShouldProcess = $true)]
param([string[]] $HostName, [string[]] $Server, [string] $OutputPath)

$rows = @(
    'ComputerName,Server,HostName,RecordType,Result,Answers,LatencyMs,Status,Reason'
    'LAB-WS01,10.0.10.53,example.com,A,Resolved,192.0.2.80,11.4,OK,Answered'
    'LAB-WS01,10.0.10.53,example.org,A,Resolved,192.0.2.81,312.6,Review,Slower than 200 ms'
    'LAB-WS01,10.0.10.54,example.com,A,TimedOut,,10021.5,Flagged,The server did not answer'
    'LAB-WS01,10.0.10.54,example.org,A,TimedOut,,10018.2,Flagged,The server did not answer'
) | ConvertFrom-Csv | ForEach-Object { $_.LatencyMs = [double] $_.LatencyMs; $_ }
if ($OutputPath) { $rows | Export-Csv -LiteralPath $OutputPath -NoTypeInformation -Encoding UTF8 }
$rows
