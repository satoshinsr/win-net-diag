# Network diagnostics: LAB-WS01

Collected 2026-01-15T09:30:00Z with PowerShell 7.5.4.

| Check | Rows | Flagged | Review |
| --- | --- | --- | --- |
| Active adapters | 4 | 1 | 1 |
| IPv4 routes | 7 | 2 | 1 |
| DNS lookups | 4 | 2 | 1 |
| TCP paths | 3 | 2 | 0 |

## Active adapters

| Item | Status | Reason |
| --- | --- | --- |
| Test bench | Flagged | Only a self-assigned 169.254.x.x address; no DHCP server answered |
| Host-only | Review | No default gateway; normal for host-only and lab adapters |

## IPv4 routes

| Item | Status | Reason |
| --- | --- | --- |
| 0.0.0.0/0 via 10.0.10.1 (Ethernet) | Flagged | 2 default routes share effective metric 25 |
| 0.0.0.0/0 via 10.0.20.1 (Wi-Fi) | Flagged | 2 default routes share effective metric 25 |
| 0.0.0.0/0 via 192.0.2.1 (Dock) | Review | Default route on an interface that is not connected |

## DNS lookups

| Item | Status | Reason |
| --- | --- | --- |
| example.com from 10.0.10.54 | Flagged | The server did not answer |
| example.org from 10.0.10.54 | Flagged | The server did not answer |
| example.org from 10.0.10.53 | Review | Slower than 200 ms |

## TCP paths

| Item | Status | Reason |
| --- | --- | --- |
| web01.lab.example:8080 | Flagged | The connection was refused; the port is closed or a device on the path rejected it |
| 10.0.10.20:3389 | Flagged | No reply; the host may be off, or a firewall dropped the attempt |
