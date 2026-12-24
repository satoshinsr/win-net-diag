# Field guide

For anyone who has to run these scripts, explain them, or change them. The README is the short version.

## What this repo is for

"The internet is down" can mean a dead cable, a missing DHCP lease, a VPN that took over the default route, one bad DNS server out of two, or a firewall in front of a single application. The user sees the same thing each time.

The scripts work through those in order. Does the machine have an address and a gateway? Which way does traffic leave? Does each DNS server answer? Does the port open? Every row carries a judgement (`OK`, `Review` or `Flagged`) and a reason in words, so the output can go into a ticket without a translation.

They do not repair anything. Changing a metric or a DNS server on a machine you are connected to remotely is a good way to lose the connection.

## How it is built

### The files

| Path | Role |
| --- | --- |
| `scripts/Get-AdapterSummary.ps1` | Active adapters. `Get-NextHopText` turns an all-zero next hop into `On-link` |
| `scripts/Get-RouteTableSnapshot.ps1` | IPv4 routes and the default route ranking |
| `scripts/Get-DnsHealthCheck.ps1` | Lookups per server. `Get-ConfiguredServer` finds the servers |
| `scripts/Get-TcpPathCheck.ps1` | Connection tests. `ConvertTo-Endpoint` parses a target, `Resolve-Endpoint` looks up the name, `Test-TcpPort` connects |
| `scripts/Export-NetDiagBundle.ps1` | Runs the other four and writes the bundle |
| `tests/Fixtures.ps1` | Fake versions of the Windows commands, returning invented data |
| `tests/stubs/` | Fixed-output stand-ins for the DNS and TCP scripts |
| `tests/WinNetDiag.Tests.ps1` | The Pester suite |
| `tests/New-ExampleOutput.ps1` | Rebuilds `examples/` from the fixtures and stubs |

The four `Get-*` scripts share a shape: parameters, a `$columns` list, `Save-Report`, the work that fills `$rows`, then the save and the return.

### Choices, and what was turned down

**Separate scripts instead of a module.** The usual job is to take one script to one machine. The cost is `Save-Report` repeated in four files, and a test compares the copies.

**Joining separate commands instead of `Get-NetIPConfiguration`.** That command gives a tidy view of one adapter, but not the address state, which is what reveals a duplicate address.

**Connection state before metric.** A route on an unplugged adapter can still be in the table. Comparing metrics alone would report a conflict with an interface that carries no traffic, so `Get-RouteTableSnapshot.ps1` ranks connected interfaces only.

**`TcpClient` instead of `Test-NetConnection`.** The built-in command has no timeout setting, and reports a refusal and a silent drop alike as a failed test. Telling those two apart is most of the value of the check.

**One lookup per server.** Windows moves on to the second DNS server when the first is silent, so users report "slow", not "broken". Asking each server separately shows which one is dead.

**No MAC addresses or Wi-Fi names.** Neither changes the diagnosis, and both identify equipment or a place.

## What happens when you run it

### A single check

Take `.\Get-TcpPathCheck.ps1 -Target server01.lab.example:443, 10.0.10.20:3389 -OutputPath .\tcp.csv`.

1. The script sets strict mode and `$ErrorActionPreference = 'Stop'`, so an unexpected error ends the run instead of producing a partial report.
2. `ConvertTo-Endpoint` parses every target. A typing mistake stops here, before any connection is made.
3. `Resolve-Endpoint` turns the first name into addresses. An address passes straight through.
4. `Test-TcpPort` tries each address in turn, waiting up to `-TimeoutMilliseconds` for each, and stops at the first that opens.
5. The result is matched to a sentence in `$reasons` and becomes a row. The second target follows.
6. `ShouldProcess` is asked about the file. With `-WhatIf` it says no and the file is skipped.
7. `Save-Report` checks the extension, the folder and whether the file exists, then writes it. The rows go to the pipeline.

### The bundle

`Export-NetDiagBundle.ps1` checks that the target folder exists and never creates it for you. It builds a name from `$env:COMPUTERNAME` and the time, such as `NESR_netdiag_20261224-141839` on a PC called `NESR`, and asks `ShouldProcess` before anything else. With `-WhatIf`, no check runs and no traffic is sent.

It then goes through the `$checks` table, running each script with its own CSV path. Results collect in `$results`, and the Markdown builds up in `$overview` and `$details`. At the end it writes `bundle.json` and `summary.md`, and returns one object with the folder, the totals and `FailedChecks`.

### When something goes wrong

| Situation | What you see |
| --- | --- |
| Bad `-OutputPath` on a `Get-*` script | An error and no rows. The file is written before the rows are returned |
| Report file already exists | An error, and the old file is kept. Add `-Force` to replace it |
| No active adapter | A warning and no rows |
| No IPv4 default route | A warning. The other routes are still listed |
| No DNS server configured | The DNS script stops and suggests `-Server` |
| A DNS server is dead | `TimedOut` for every name, and a wait of about 11 seconds for each |
| A target is mistyped | The TCP script stops and quotes it |
| One check fails inside the bundle | A warning, the message in that check's `Error` field, and the rest still run |
| Run on Linux or macOS | The TCP script works. The others stop with a message, because the Windows commands are missing |

The bundle does not set a failing exit code when a check fails. If you schedule it, test `FailedChecks` on the object it returns.

### Reading the result

Start with adapters and work down, since each layer depends on the one above. A flagged adapter usually explains everything below it. Clean adapters and routes with one flagged DNS server point at that server. If only a TCP target is flagged, look at `Result`: `Refused` sends you to the service, `TimedOut` to the firewall or the address.

## Running it

From the `scripts` folder on Windows:

```powershell
New-Item -ItemType Directory -Force .\reports | Out-Null
.\Export-NetDiagBundle.ps1 -OutputPath .\reports -WhatIf
.\Export-NetDiagBundle.ps1 -OutputPath .\reports -HostName files.lab.example -Target files.lab.example:445
```

`.gitignore` covers `reports/`, and also folders starting `NESR_`. A bundle from a PC with another name has a different prefix, so keep those in `reports/`.

Choose names and targets that matter on your network. The defaults only show that general internet access works. Elevation was not needed on the machine used for testing. If script execution is blocked, see the execution policy section in the [README](../README.md).

## Testing it

Use Windows PowerShell 5.1 and import Pester by version. Windows comes with Pester 3.4.0, which uses an older syntax, and it stays installed beside the new one:

```powershell
$PSVersionTable.PSVersion
Get-Module Pester -ListAvailable | Select-Object Version, ModuleBase
Import-Module Pester -RequiredVersion 6.3.0
Invoke-Pester .\tests
```

Run that from the repo root. If 3.4.0 was already loaded in the window, open a new one. The README has the install command. `tests/WinNetDiag.Tests.ps1` has four groups:

- "Source rules" parses each script. It checks for ASCII text, complete help, and calls only to commands on a fixed read-only list.
- "Checks against synthetic data" loads `tests/Fixtures.ps1`. Its functions share names with the Windows cmdlets, and PowerShell picks a function over a cmdlet, so the scripts read invented data without knowing it. The bundle tests use the stubs, so they send no traffic.
- "Get-TcpPathCheck on loopback" opens real sockets on 127.0.0.1. One test looks up a `.invalid` name, which can reach your DNS server.
- "Live run on Windows" reads the real machine, looks up `example.com`, and connects to `example.com:443` and to 192.0.2.10, an address reserved for documentation. Skip it with `-ExcludeTagFilter Live`. It needs a working internet connection.

## Extending it

**To check your own services every time**, call the bundle from a small wrapper that holds your targets. Keep that wrapper out of a public repo, since it lists internal host names.

**To change a rule in the adapter script**, edit the `if`/`elseif` chain in the main loop. Order matters: the first match sets the status.

**To add a check:**

1. Copy an existing `Get-*` script and keep `Save-Report` exactly as it is.
2. Return a `Status` and a `Reason` on every row. The bundle counts and lists rows by those two columns.
3. Add an entry to `$checks` in `Export-NetDiagBundle.ps1`, with `Id`, `Title`, `Script`, `Arguments` and `Item`. `Item` is the script block that names a row in `summary.md`.
4. Add a fake for the new data source to `tests/Fixtures.ps1`, or a stub in `tests/stubs/` if it uses the network, then write tests against it.
5. Update the numbers the suite expects: four copies of `Save-Report`, the list of bundle files, and the flagged and review totals.
6. Run `tests/New-ExampleOutput.ps1` and read the diff in `examples/`.

A new command fails the "calls only commands on the read-only list" test until you add it to `$allowed`. Treat that as the moment to ask whether it only reads.

Keep the scripts to ASCII. Windows PowerShell 5.1 can misread other characters in a file saved without a byte order mark.

## Limits

- The route script covers IPv4 only. A fault in IPv6 routing will not show.
- It does not read per-application VPN rules, policy routing or proxy settings. A browser that uses a proxy can work while the TCP check fails, and the reverse.
- DNS lookups use the normal unencrypted protocol. If Windows or a browser uses DNS over HTTPS, the result here can differ from what the user gets.
- The TCP check shows that a port accepts connections. It does not test TLS, a login or the application.
- UDP is not tested, and neither is packet loss, throughput or Wi-Fi signal.
- It is one moment in time. An intermittent fault needs repeated runs.
- Reports are not redacted.

### What has been tested, and what has not

All 75 tests passed on one physical Windows 11 Home PC, in Windows PowerShell 5.1, without elevation, with Pester 6.3.0. The route rows were also compared with Windows on that PC: the row count matched, every effective metric added up, and the first-ranked default route was the one `Find-NetRoute` chose. On Linux with PowerShell 7.5.4, the 68 portable tests passed.

These have not been tried:

- PowerShell 7 on Windows. The Linux run covers the logic, not the real Windows commands under version 7.
- Windows 10 and Windows Server.
- Domain-joined and Entra ID joined machines.
- A real pair of tied default routes, a real VPN, or a real duplicate address. The test PC had one default route, so those rules have only seen invented data.
- A link-local (`fe80::`) DNS server. Windows may need an interface number with the address, and the script does not add one.
- An elevated session, and a non-English Windows install.
