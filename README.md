# win-net-diag

Five PowerShell scripts for the first ten minutes of a "the network is down" call on a Windows machine. They show which adapters are up, which default route wins, whether each DNS server answers, and whether a given port can be reached. They report and stop there. None of them changes a route, a DNS setting or an adapter.

| Script | What it reports | What it flags |
| --- | --- | --- |
| `Get-AdapterSummary.ps1` | Active adapters: addresses, DNS servers, link speed, gateway | Self-assigned or duplicate addresses, missing DNS, no gateway anywhere |
| `Get-RouteTableSnapshot.ps1` | IPv4 routes, with default routes ranked by metric | Default routes that tie on effective metric |
| `Get-DnsHealthCheck.ps1` | Each DNS server against each name, with timing | Lookups that fail or time out |
| `Get-TcpPathCheck.ps1` | Whether a TCP connection opens to each `host:port` | Refused, timed out, unreachable or unresolved targets |
| `Export-NetDiagBundle.ps1` | All four, in one timestamped folder | The same, listed in a Markdown summary |

It is the network companion to [endpoint-hygiene-ps](https://github.com/satoshinsr/endpoint-hygiene-ps), which covers admins, firewall, listening ports and old profiles, and it follows the same conventions.

## Running them

You need Windows PowerShell 5.1 or PowerShell 7. There are no modules to install.

```powershell
git clone https://github.com/satoshinsr/win-net-diag.git
cd win-net-diag\scripts

.\Get-AdapterSummary.ps1 | Format-List
.\Get-RouteTableSnapshot.ps1 | Where-Object DestinationPrefix -eq '0.0.0.0/0'
.\Get-DnsHealthCheck.ps1 -HostName files.lab.example | Format-Table Server, Result, LatencyMs
.\Get-TcpPathCheck.ps1 -Target server01.lab.example:443, 10.0.10.20:3389
.\Export-NetDiagBundle.ps1 -OutputPath . -Target server01.lab.example:443
```

`Get-Help .\Get-DnsHealthCheck.ps1 -Full` lists the parameters.

## Shared conventions

Every row has a `Status`. `OK` means the check found nothing to raise, `Flagged` means someone should look at it, and `Review` means it may be normal for this machine. The `Reason` column says why.

The `Get-*` scripts return objects and write nothing unless you pass `-OutputPath`, whose extension chooses `.csv` or `.json`. An existing file is left alone unless you add `-Force`. `Export-NetDiagBundle.ps1` takes a folder instead. That folder must already exist, or the script stops with `OutputPath must be an existing folder`.

Inside it, the bundle gets its own folder, named `<COMPUTER>_netdiag_<yyyyMMdd-HHmmss>`. The first part is the name of the PC. On one called `NESR` you get `NESR_netdiag_20261224-141839`.

`-WhatIf` works on all five and stops the report file being written. The `Get-*` scripts still run their check, so the DNS and TCP scripts still send traffic. The bundle script with `-WhatIf` only names the folder it would create:

```powershell
New-Item -ItemType Directory -Force .\reports | Out-Null
.\Export-NetDiagBundle.ps1 -OutputPath .\reports -WhatIf
.\Export-NetDiagBundle.ps1 -OutputPath .\reports
```

## Traffic they send

The adapter and route scripts send nothing. The other two have to, because that is the test:

- `Get-DnsHealthCheck.ps1` sends one lookup per server and name. The defaults are `example.com` and `example.org`.
- `Get-TcpPathCheck.ps1` opens and closes a connection to each target. The default is `example.com:443`. No data is sent, but the attempt can show up in the target's logs. Test systems you are responsible for.

## Execution policy

If Windows refuses to run the scripts, check the policy with `Get-ExecutionPolicy -List`. To allow them in the current window only:

```powershell
Set-ExecutionPolicy -Scope Process -ExecutionPolicy RemoteSigned
```

Files from a downloaded zip also carry a web mark that `RemoteSigned` blocks. Read the scripts, then run `Unblock-File .\*.ps1`. A policy set by Group Policy overrides both steps. The scripts are not signed.

## Before you share a report

Reports contain the computer name, adapter names, internal addresses, DNS servers and routes. MAC addresses and Wi-Fi network names are not collected. Older IPv6 addresses can be built from the MAC address, though, so read the `IPv6` column before posting it anywhere. `.gitignore` keeps reports out of this repo.

## Examples and tests

[`examples/LAB-WS01_netdiag/`](examples/LAB-WS01_netdiag/summary.md) is a bundle made from invented data. `tests/New-ExampleOutput.ps1` regenerates it.

The tests need Pester 5 or newer. Windows ships with 3.4.0, which can't run them. Install 6.3.0 once:

```powershell
Install-Module Pester -RequiredVersion 6.3.0 -Scope CurrentUser -SkipPublisherCheck
```

Then, from the repository root in a new Windows PowerShell 5.1 window:

```powershell
Import-Module Pester -RequiredVersion 6.3.0
Invoke-Pester .\tests
```

Naming the version stops PowerShell from picking up 3.4.0 by mistake.

There are 75 tests. 68 use invented data or the loopback address and run on any OS. The other 7 read the machine they run on, send a few lookups and connections, and are skipped outside Windows. To leave them out, add `-ExcludeTagFilter Live`.

All 75 have passed on Windows 11 under Windows PowerShell 5.1. On PowerShell 7.5 the 68 portable tests have passed on Linux; PowerShell 7 on Windows has not been tested. Windows Server and domain-joined machines have not been tested either.

The [field guide](docs/FIELD_GUIDE.md) walks through the whole repo: design, runtime behaviour, failures and how to extend it. [How it works](docs/HOW_IT_WORKS.md) covers the data sources and the rules behind each status. [The build log](docs/BUILD_LOG.md) records decisions and test runs.

## Licence

MIT. See [LICENSE](LICENSE).
