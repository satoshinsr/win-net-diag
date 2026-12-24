# How it works

Each `Get-*` script builds one row per item and returns the rows. If `-OutputPath` is set, `Save-Report` writes them to a file. That function is copied into all four scripts so that any one of them can be taken to a machine alone. A test fails if the copies differ.

## Adapters

`Get-AdapterSummary.ps1` takes the adapters whose status is `Up` and joins four sources on the interface index: `Get-NetAdapter`, `Get-NetIPAddress`, `Get-DnsClientServerAddress` and `Get-NetRoute`. The first matching rule sets the status:

| Condition | Status |
| --- | --- |
| Windows marks an address as `Duplicate` | Flagged |
| The only usable-looking address is 169.254.x.x | Flagged |
| No usable address | Review |
| No gateway here or on any other active adapter | Flagged |
| No gateway here, but another adapter has one | Review |
| A gateway but no DNS server | Flagged |

An IPv6 link-local address does not count as usable. A gateway shown as `On-link` has a next hop of all zeros, which is common on VPN adapters.

`LinkSpeedMbps` is the receive speed. The `LinkSpeed` text in `Get-NetAdapter` can show the transmit speed instead, and on Wi-Fi the two often differ.

Windows lists `fec0:0:0:ffff::1` to `::3` as DNS servers where no IPv6 resolver has been set. They are placeholders from a retired standard, so both this script and the DNS script leave them out.

## Routes

When several routes match a destination, Windows uses the most specific one. If they are equally specific, the lowest effective metric wins, which is the route metric plus the interface metric. `Get-NetRoute` gives the first number and `Get-NetIPInterface` the second. `Get-RouteTableSnapshot.ps1` adds them and ranks the default routes on connected interfaces.

Two default routes with the same total are `Flagged`. The metric cannot separate them, so the path in use is hard to predict from the table. Different totals are `OK` for the first and `Review` for the rest, because a laptop with a cable and Wi-Fi looks like that every day.

A VPN client often leaves the default route alone and adds `0.0.0.0/1` and `128.0.0.0/1`. Together they cover every address and are more specific than `/0`, so they win whatever the metrics say. When both are present on connected interfaces, they are marked `Review`.

## DNS

`Get-DnsHealthCheck.ps1` collects the servers set on active adapters, removes repeats, and calls `Resolve-DnsName` once per server and name. `-DnsOnly` and `-NoHostsFile` keep the hosts file, LLMNR and NetBIOS from supplying an answer.

A name can exist without a record of the type you asked for. The reply then carries the zone's SOA record instead of an address, and the row reads `NoRecord`. Only address records from the answer section count.

`LatencyMs` is wall-clock time around the cmdlet. It includes PowerShell's own overhead, and the first row usually looks slower than the rest. A server may also answer from its cache. Use the number to compare servers, not as a measurement of the network.

## TCP paths

`Get-TcpPathCheck.ps1` uses `System.Net.Sockets.TcpClient`. The built-in `Test-NetConnection` was left out because it has no timeout parameter.

| Result | What happened |
| --- | --- |
| `Open` | The connection was accepted |
| `Refused` | Something answered with a reset: usually the host with nothing listening, sometimes a firewall set to reject |
| `TimedOut` | Nothing came back: host off, wrong address, or a firewall dropping packets |
| `Unreachable` | This machine or a router reported no path |
| `NameNotResolved` | The lookup failed or ran out of time |
| `Failed` | Any other socket error, with the system's message in `Reason` |

Name lookup here goes through Windows as normal, hosts file included. A target can therefore open while the DNS script reports its name as missing.

Windows retries a refused connection before giving up, which took about 2 seconds on the test machine. With a `-TimeoutMilliseconds` below that, expect a closed port to be reported as `TimedOut`.

## Bundle

`Export-NetDiagBundle.ps1` runs the other four from its own folder and gives each a CSV path. It then writes `bundle.json` and `summary.md`. An error in one check is stored in that check's `Error` field and counted in `FailedChecks`, and the remaining checks run.

## How read-only is enforced

The test suite parses every script and compares the commands it calls with a fixed list. `Set-StrictMode` is the only `Set-` command on it, and that affects the script itself. Adding `Set-DnsClientServerAddress` or `Remove-NetRoute` fails the tests.

That check does not see .NET calls. Files are written by `WriteAllText` in `Save-Report` and `Write-TextFile`, and the folder by `CreateDirectory`. All of them run only after `ShouldProcess` agrees, which is how `-WhatIf` stops them.
