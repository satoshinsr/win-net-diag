# Build log

## 2026-12-24: first release

### Decisions

- The conventions come from endpoint-hygiene-ps: the same `Status` and `Reason` columns, `-OutputPath`, `-Force`, `-WhatIf`, and the same `Save-Report` function in each `Get-*` script.
- A second default route is `Review`, not `Flagged`. Wired and Wi-Fi together is normal. Only a tie on effective metric is flagged.
- `-WhatIf` on the DNS and TCP scripts stops the file, not the traffic. The bundle script is the exception: it runs nothing at all.
- The TCP script uses .NET sockets because `Test-NetConnection` has no timeout parameter and does not separate a refusal from silence.
- No MAC addresses or Wi-Fi names in any output.
- The example bundle uses stubs for the DNS and TCP rows, so its timings are invented. The adapter and route rows come from the real scripts reading fake commands.

### What was tested

| Where | What ran | Result |
| --- | --- | --- |
| Windows PowerShell 5.1.26100 on Windows 11 Home, not elevated, Pester 5.7.1 | Full suite, live tests included | 75 passed |
| Windows PowerShell 5.1.26100 on Windows 11 Home, Pester 6.3.0 | Full suite, live tests included | 75 passed |
| PowerShell 7.5.4 on Linux, Pester 5.7.1 | Full suite | 68 passed, 7 live tests skipped |
| Same Windows machine | Route rows compared with `Get-NetRoute` and `Find-NetRoute` | 34 of 34 rows and metrics matched, same preferred route |
| PSScriptAnalyzer 1.24.0 | `scripts/`, default rules plus 5.1 and 7.0 compatibility rules | No findings |

### Measured on the Windows machine

- A DNS server that does not exist took 11.1 seconds to be reported as `TimedOut`, for one name.
- A closed loopback port took about 2 seconds to be reported as `Refused`.
- `LinkSpeedMbps` disagreed with the `LinkSpeed` text on the Wi-Fi adapter. The script reads the receive speed and Windows was showing the transmit speed. The behaviour was kept and documented.

### Not tested

- PowerShell 7 on Windows
- Windows 10, Windows Server, domain-joined and Entra ID joined machines
- Tied default routes, a full-tunnel VPN or a duplicate address on a real machine
- A link-local DNS server
