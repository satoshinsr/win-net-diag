#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }

BeforeDiscovery {
    $scriptFiles = Get-ChildItem -Path (Join-Path $PSScriptRoot '../scripts') -Filter '*.ps1' |
        ForEach-Object { @{ Name = $_.Name; Path = $_.FullName } }
    $onWindows = [Environment]::OSVersion.Platform -eq 'Win32NT'
}

BeforeAll {
    $scripts = (Resolve-Path (Join-Path $PSScriptRoot '../scripts')).Path
    $savedName = $env:COMPUTERNAME
}

Describe 'Source rules: <Name>' -ForEach $scriptFiles {
    BeforeAll {
        $tokens = $null
        $parseErrors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($Path, [ref] $tokens, [ref] $parseErrors)
    }

    It 'parses, and is plain ASCII so Windows PowerShell 5.1 reads it correctly' {
        $parseErrors | Should -BeNullOrEmpty
        [IO.File]::ReadAllText($Path) | Should -Not -Match '[^\x00-\x7F]'
    }

    It 'calls only commands on the read-only list' {
        $allowed = 'Get-Command', 'Get-NetAdapter', 'Get-NetIPAddress', 'Get-NetIPInterface', 'Get-NetRoute',
            'Get-DnsClientServerAddress', 'Resolve-DnsName', 'Get-Date', 'ConvertTo-Json', 'ConvertTo-Csv', 'New-Object',
            'Where-Object', 'ForEach-Object', 'Sort-Object', 'Select-Object', 'Measure-Object', 'Join-Path',
            'Set-StrictMode', 'Write-Warning'
        $functions = $ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true).Name
        $calls = $ast.FindAll({ $args[0] -is [System.Management.Automation.Language.CommandAst] }, $true)
        $names = $calls | ForEach-Object { $_.GetCommandName() } | Where-Object { $_ } | Sort-Object -Unique
        $names | Where-Object { $_ -notin $allowed -and $_ -notin $functions } | Should -BeNullOrEmpty

        # A call with no literal name is allowed only where the bundle script runs its sibling scripts.
        $dynamic = @($calls | Where-Object { -not $_.GetCommandName() })
        $dynamic.Count | Should -Be ([int] ($Name -eq 'Export-NetDiagBundle.ps1'))
    }

    It 'supports -WhatIf and documents every parameter' {
        $command = Get-Command $Path
        $command.Parameters.Keys | Should -Contain 'WhatIf'
        $command.Parameters.Keys | Should -Contain 'OutputPath'
        $help = $ast.GetHelpContent()
        $help.Synopsis | Should -Not -BeNullOrEmpty
        $help.Examples.Count | Should -BeGreaterThan 0
        foreach ($parameter in $ast.ParamBlock.Parameters.Name.VariablePath.UserPath) {
            $help.Parameters.Keys | Should -Contain $parameter.ToUpperInvariant()
        }
    }

    It 'shows its help through Get-Help' {
        (Get-Help $Path).Synopsis | Should -Not -Match ([regex]::Escape($Name))
    }
}

Describe 'Checks against synthetic data' {
    BeforeAll {
        . (Join-Path $PSScriptRoot 'Fixtures.ps1')
    }

    AfterAll {
        # The live tests below need the real name back.
        $env:COMPUTERNAME = $savedName
    }

    Context 'Get-AdapterSummary' {
        BeforeAll {
            $rows = @(& "$scripts/Get-AdapterSummary.ps1")
        }

        It 'lists active adapters only' {
            $rows.InterfaceAlias | Should -Be 'Ethernet', 'Wi-Fi', 'Host-only', 'Test bench'
        }

        It 'joins addresses, DNS servers and gateways to the right adapter' {
            $rows[0].IPv4 | Should -Be '10.0.10.21/24'
            $rows[0].IPv6 | Should -Be '2001:db8:10::21/64; fe80::10:21/64'
            $rows[0].DnsServers | Should -Be '10.0.10.53; 10.0.10.54'
            $rows[0].Gateway | Should -Be '10.0.10.1; fe80::1'
            $rows[0].LinkSpeedMbps | Should -Be 1000
            $rows[1].LinkSpeedMbps | Should -Be 866.7
        }

        It 'flags a self-assigned address and asks for review when only the gateway is missing' {
            $rows.Status | Should -Be 'OK', 'OK', 'Review', 'Flagged'
            $rows[3].Reason | Should -Match 'DHCP'
        }

        It 'ignores placeholder IPv6 resolvers' {
            $rows[2].DnsServers | Should -Be ''
        }

        It 'collects no MAC address' {
            $rows[0].PSObject.Properties.Name | Should -Not -Contain 'MacAddress'
        }

        It 'flags a duplicate address' {
            function Get-NetIPAddress { [pscustomobject]@{ InterfaceIndex = 5; IPAddress = '10.0.10.21'; PrefixLength = 24; AddressState = 'Duplicate' } }
            $row = & "$scripts/Get-AdapterSummary.ps1" | Where-Object InterfaceAlias -EQ 'Ethernet'
            $row.Status | Should -Be 'Flagged'
            $row.Reason | Should -Match '10\.0\.10\.21'
        }

        It 'flags a gateway without DNS' {
            function Get-DnsClientServerAddress { }
            (& "$scripts/Get-AdapterSummary.ps1")[0].Reason | Should -Be 'Has a gateway but no DNS server'
        }

        It 'flags a missing gateway when no active adapter has one' {
            function Get-NetRoute { New-FakeRoute '0.0.0.0/0' '192.0.2.1' 21 'Dock' 0 }
            (& "$scripts/Get-AdapterSummary.ps1").Status | Should -Be 'Flagged', 'Flagged', 'Flagged', 'Flagged'
        }

        It 'asks for review when an adapter has no address' {
            function Get-NetIPAddress { }
            (& "$scripts/Get-AdapterSummary.ps1")[0].Status | Should -Be 'Review'
        }

        It 'shows an on-link gateway and copes with an unknown link speed' {
            function Get-NetAdapter { [pscustomobject]@{ Name = 'VPN'; InterfaceDescription = 'Lab Tunnel'; InterfaceIndex = 5; Status = 'Up'; ReceiveLinkSpeed = $null } }
            function Get-NetRoute { New-FakeRoute '0.0.0.0/0' '0.0.0.0' 5 'VPN' 0 }
            $row = & "$scripts/Get-AdapterSummary.ps1"
            $row.Gateway | Should -Be 'On-link'
            $row.LinkSpeedMbps | Should -BeNullOrEmpty
        }

        It 'warns when no adapter is active' {
            function Get-NetAdapter { }
            & "$scripts/Get-AdapterSummary.ps1" -WarningVariable warned -WarningAction SilentlyContinue | Should -BeNullOrEmpty
            "$warned" | Should -Match 'No active network adapter'
        }
    }

    Context 'Get-RouteTableSnapshot' {
        BeforeAll {
            $rows = @(& "$scripts/Get-RouteTableSnapshot.ps1")
        }

        It 'puts default routes first, then sorts by address' {
            $rows.DestinationPrefix | Should -Be '0.0.0.0/0', '0.0.0.0/0', '0.0.0.0/0', '10.0.10.0/24', '10.0.20.0/24', '10.0.30.0/24', '127.0.0.0/8'
        }

        It 'adds the route and interface metrics' {
            ($rows | Where-Object DestinationPrefix -EQ '10.0.30.0/24').EffectiveMetric | Should -Be 291
        }

        It 'flags connected default routes with equal metrics' {
            $tied = @($rows | Where-Object Status -EQ 'Flagged')
            $tied.NextHop | Should -Be '10.0.10.1', '10.0.20.1'
            $tied.DefaultRank | Should -Be 1, 2
        }

        It 'leaves a disconnected interface out of the ranking' {
            $row = $rows | Where-Object InterfaceAlias -EQ 'Dock'
            $row.Status | Should -Be 'Review'
            $row.DefaultRank | Should -BeNullOrEmpty
        }

        It 'ranks default routes with different metrics' {
            function Get-NetRoute {
                New-FakeRoute '0.0.0.0/0' '10.0.20.1' 9 'Wi-Fi' 20
                New-FakeRoute '0.0.0.0/0' '10.0.10.1' 5 'Ethernet' 0
            }
            $pair = @(& "$scripts/Get-RouteTableSnapshot.ps1")
            $pair.NextHop | Should -Be '10.0.10.1', '10.0.20.1'
            $pair.Status | Should -Be 'OK', 'Review'
        }

        It 'marks the pair of /1 routes a full-tunnel VPN adds' {
            function Get-NetRoute {
                New-FakeRoute '0.0.0.0/0' '10.0.10.1' 5 'Ethernet' 0
                New-FakeRoute '0.0.0.0/1' '10.0.30.2' 14 'VPN' 0
                New-FakeRoute '128.0.0.0/1' '10.0.30.2' 14 'VPN' 0
            }
            (& "$scripts/Get-RouteTableSnapshot.ps1").Status | Should -Be 'OK', 'Review', 'Review'
        }

        It 'does not treat one /1 route as an override' {
            function Get-NetRoute { New-FakeRoute '0.0.0.0/1' '10.0.30.2' 14 'VPN' 0 }
            (& "$scripts/Get-RouteTableSnapshot.ps1" -WarningAction SilentlyContinue).Status | Should -Be 'OK'
        }

        It 'warns when there is no usable default route' {
            function Get-NetRoute { New-FakeRoute '10.0.10.0/24' '0.0.0.0' 5 'Ethernet' 256 }
            $null = & "$scripts/Get-RouteTableSnapshot.ps1" -WarningVariable warned -WarningAction SilentlyContinue
            "$warned" | Should -Match 'default route'
        }
    }

    Context 'Get-DnsHealthCheck' {
        It 'asks every active resolver once per name' {
            $rows = @(& "$scripts/Get-DnsHealthCheck.ps1" -HostName 'a.lab.example', 'b.lab.example')
            $rows.Server | Should -Be '10.0.10.53', '10.0.10.53', '10.0.10.54', '10.0.10.54'
            $rows.Result | Should -Be 'Resolved', 'Resolved', 'TimedOut', 'TimedOut'
            $rows.Status | Should -Be 'OK', 'OK', 'Flagged', 'Flagged'
        }

        It 'reports only address records from the answer section' {
            $row = & "$scripts/Get-DnsHealthCheck.ps1" -HostName 'a.lab.example' -Server '192.0.2.53'
            $row.Answers | Should -Be '192.0.2.80'
            $row.LatencyMs | Should -BeGreaterOrEqual 0
        }

        It 'reports <Name> as <Result>' -ForEach @(
            @{ Name = 'missing.invalid'; Result = 'NameNotFound'; Reason = 'does not exist' }
            @{ Name = 'refused.lab.example'; Result = 'Failed'; Reason = 'refused' }
        ) {
            $row = & "$scripts/Get-DnsHealthCheck.ps1" -HostName $Name -Server '192.0.2.53'
            $row.Result | Should -Be $Result
            $row.Status | Should -Be 'Flagged'
            $row.Reason | Should -Match $Reason
        }

        It 'marks a name with no record of that type for review' {
            $row = & "$scripts/Get-DnsHealthCheck.ps1" -HostName 'a.lab.example' -Server '192.0.2.53' -RecordType AAAA
            $row.Result | Should -Be 'NoRecord'
            $row.Status | Should -Be 'Review'
        }

        It 'marks a slow answer for review' {
            $row = & "$scripts/Get-DnsHealthCheck.ps1" -HostName 'slow.lab.example' -Server '192.0.2.53' -SlowMilliseconds 20
            $row.Result | Should -Be 'Resolved'
            $row.Status | Should -Be 'Review'
        }

        It 'stops when no resolver is configured' {
            function Get-DnsClientServerAddress { }
            { & "$scripts/Get-DnsHealthCheck.ps1" } | Should -Throw '*-Server*'
        }
    }

    Context 'Shared output handling' {
        It 'writes <Script> rows to CSV and JSON' -ForEach @(
            @{ Script = 'Get-AdapterSummary.ps1' }
            @{ Script = 'Get-RouteTableSnapshot.ps1' }
            @{ Script = 'Get-DnsHealthCheck.ps1' }
        ) {
            $csv = Join-Path $TestDrive "$Script.csv"
            $json = Join-Path $TestDrive "$Script.json"
            $rows = @(& "$scripts/$Script" -OutputPath $csv)
            $null = & "$scripts/$Script" -OutputPath $json
            @(Import-Csv -LiteralPath $csv).Count | Should -Be $rows.Count
            $parsed = Get-Content -Raw -LiteralPath $json | ConvertFrom-Json
            @($parsed).Count | Should -Be $rows.Count
            @($parsed)[0].PSObject.Properties.Name | Should -Be $rows[0].PSObject.Properties.Name
        }

        It 'writes nothing with -WhatIf' {
            $file = Join-Path $TestDrive 'whatif.csv'
            @(& "$scripts/Get-AdapterSummary.ps1" -OutputPath $file -WhatIf).Count | Should -Be 4
            Test-Path -LiteralPath $file | Should -BeFalse
        }

        It 'refuses to replace a file unless -Force is given' {
            $file = Join-Path $TestDrive 'exists.csv'
            Set-Content -LiteralPath $file -Value 'keep'
            { & "$scripts/Get-AdapterSummary.ps1" -OutputPath $file } | Should -Throw '*already exists*'
            Get-Content -LiteralPath $file | Should -Be 'keep'
            $null = & "$scripts/Get-AdapterSummary.ps1" -OutputPath $file -Force
            @(Import-Csv -LiteralPath $file).Count | Should -Be 4
        }

        It 'rejects other file types' {
            { & "$scripts/Get-AdapterSummary.ps1" -OutputPath (Join-Path $TestDrive 'a.txt') } | Should -Throw '*csv or .json*'
        }

        It 'writes a header row or an empty JSON array when there are no results' {
            function Get-NetAdapter { }
            $csv = Join-Path $TestDrive 'empty.csv'
            $json = Join-Path $TestDrive 'empty.json'
            $null = & "$scripts/Get-AdapterSummary.ps1" -OutputPath $csv -WarningAction SilentlyContinue
            $null = & "$scripts/Get-AdapterSummary.ps1" -OutputPath $json -WarningAction SilentlyContinue
            Get-Content -LiteralPath $csv | Should -Match '^"ComputerName","InterfaceIndex"'
            (Get-Content -Raw -LiteralPath $json) -replace '\s' | Should -Be '[]'
        }

        It 'keeps Save-Report identical in the four Get scripts' {
            $copies = Get-ChildItem -Path $scripts -Filter 'Get-*.ps1' | ForEach-Object {
                $tree = [System.Management.Automation.Language.Parser]::ParseFile($_.FullName, [ref] $null, [ref] $null)
                $tree.Find({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $args[0].Name -eq 'Save-Report' }, $true).Extent.Text
            }
            @($copies).Count | Should -Be 4
            @($copies | Sort-Object -Unique).Count | Should -Be 1
        }
    }

    Context 'Export-NetDiagBundle' {
        BeforeAll {
            $staged = (New-Item -ItemType Directory -Path (Join-Path $TestDrive 'staged')).FullName
            New-StagedScripts -Destination $staged
        }

        It 'writes the bundle and counts the findings' {
            $result = & "$staged/Export-NetDiagBundle.ps1" -OutputPath $TestDrive
            Split-Path -Leaf $result.Folder | Should -Match '^LAB-WS01_netdiag_\d{8}-\d{6}$'
            (Get-ChildItem -LiteralPath $result.Folder).Name | Sort-Object |
                Should -Be 'adapters.csv', 'bundle.json', 'dns.csv', 'routes.csv', 'summary.md', 'tcp-paths.csv'
            $result.Flagged | Should -Be 7
            $result.Review | Should -Be 3
            $result.FailedChecks | Should -Be 0
            $json = Get-Content -Raw -LiteralPath (Join-Path $result.Folder 'bundle.json') | ConvertFrom-Json
            @($json.Checks.adapters.Rows).Count | Should -Be 4
            @($json.Checks.'tcp-paths'.Rows)[0].Port | Should -Be 443
        }

        It 'records a failed check and still runs the others' {
            function Get-NetAdapter { throw 'synthetic failure' }
            $folder = (New-Item -ItemType Directory -Path (Join-Path $TestDrive 'partial')).FullName
            $result = & "$staged/Export-NetDiagBundle.ps1" -OutputPath $folder -WarningAction SilentlyContinue
            $result.FailedChecks | Should -Be 1
            $result.Flagged | Should -Be 6
            $json = Get-Content -Raw -LiteralPath (Join-Path $result.Folder 'bundle.json') | ConvertFrom-Json
            $json.Checks.adapters.Error | Should -Match 'synthetic failure'
        }

        It 'creates nothing with -WhatIf' {
            $folder = (New-Item -ItemType Directory -Path (Join-Path $TestDrive 'dry')).FullName
            & "$staged/Export-NetDiagBundle.ps1" -OutputPath $folder -WhatIf | Should -BeNullOrEmpty
            Get-ChildItem -LiteralPath $folder | Should -BeNullOrEmpty
        }

        It 'uses stubs with the same columns as the real scripts' {
            $real = & "$scripts/Get-DnsHealthCheck.ps1" -HostName 'a.lab.example' -Server '192.0.2.53'
            @(& "$staged/Get-DnsHealthCheck.ps1")[0].PSObject.Properties.Name | Should -Be $real.PSObject.Properties.Name
            $real = & "$scripts/Get-TcpPathCheck.ps1" -Target 'missing.invalid:80'
            @(& "$staged/Get-TcpPathCheck.ps1")[0].PSObject.Properties.Name | Should -Be $real.PSObject.Properties.Name
        }
    }
}

# Real sockets, but only on the loopback address.
Describe 'Get-TcpPathCheck on loopback' {
    BeforeAll {
        $listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 0)
        $listener.Start()
        $openPort = $listener.LocalEndpoint.Port
        $spare = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 0)
        $spare.Start()
        $closedPort = $spare.LocalEndpoint.Port
        $spare.Stop()
    }

    AfterAll {
        $listener.Stop()
    }

    It 'reports an open port and saves the row' {
        $file = Join-Path $TestDrive 'tcp.csv'
        $row = & "$scripts/Get-TcpPathCheck.ps1" -Target "127.0.0.1:$openPort" -OutputPath $file
        $row.Result | Should -Be 'Open'
        $row.Status | Should -Be 'OK'
        (Import-Csv -LiteralPath $file).Port | Should -Be "$openPort"
    }

    It 'resolves a name and falls back to the address that answers' {
        $row = & "$scripts/Get-TcpPathCheck.ps1" -Target "localhost:$openPort" -TimeoutMilliseconds 5000
        $row.Result | Should -Be 'Open'
        $row.Address | Should -Be '127.0.0.1'
    }

    It 'reports a closed port as refused' {
        $row = & "$scripts/Get-TcpPathCheck.ps1" -Target "127.0.0.1:$closedPort" -TimeoutMilliseconds 10000
        $row.Result | Should -Be 'Refused'
        $row.Status | Should -Be 'Flagged'
    }

    It 'reports a name that does not resolve' {
        $row = & "$scripts/Get-TcpPathCheck.ps1" -Target 'missing.invalid:443'
        $row.Result | Should -Be 'NameNotResolved'
        $row.LatencyMs | Should -BeNullOrEmpty
    }

    It 'rejects <Text> before connecting' -ForEach @(
        @{ Text = 'server01' }
        @{ Text = 'server01:0' }
        @{ Text = 'server01:70000' }
        @{ Text = '2001:db8::10:443' }
        @{ Text = '[not-an-address]:443' }
        @{ Text = 'https://server01:443' }
    ) {
        { & "$scripts/Get-TcpPathCheck.ps1" -Target "127.0.0.1:$openPort", $Text } | Should -Throw "*$([WildcardPattern]::Escape($Text))*"
    }
}

# These read the real machine and send a few DNS queries. They check shape only and print no addresses.
Describe 'Live run on Windows' -Tag 'Live' -Skip:(-not $onWindows) {
    It 'reads at least one active adapter with a gateway' {
        @(& "$scripts/Get-AdapterSummary.ps1" | Where-Object Gateway).Count | Should -BeGreaterThan 0
    }

    It 'reads the route table and ranks a default route' {
        $rows = @(& "$scripts/Get-RouteTableSnapshot.ps1")
        @($rows | Where-Object DefaultRank -EQ 1).Count | Should -Be 1
        @($rows | Where-Object InterfaceState -EQ 'Unknown').Count | Should -Be 0
    }

    It 'gets an answer from a configured resolver' {
        @(& "$scripts/Get-DnsHealthCheck.ps1" -HostName 'example.com' | Where-Object Result -EQ 'Resolved').Count | Should -BeGreaterThan 0
    }

    It 'recognises a name that does not exist' {
        @(& "$scripts/Get-DnsHealthCheck.ps1" -HostName 'missing.invalid').Result | Should -Contain 'NameNotFound'
    }

    It 'recognises a resolver that does not answer' {
        (& "$scripts/Get-DnsHealthCheck.ps1" -HostName 'example.com' -Server '192.0.2.53').Result | Should -Be 'TimedOut'
    }

    It 'times out on an address that does not answer' {
        $row = & "$scripts/Get-TcpPathCheck.ps1" -Target '192.0.2.10:443' -TimeoutMilliseconds 1000
        $row.Status | Should -Be 'Flagged'
        $row.Result | Should -BeIn 'TimedOut', 'Unreachable'
    }

    It 'exports a bundle with no failed checks' {
        (& "$scripts/Export-NetDiagBundle.ps1" -OutputPath $TestDrive -WarningAction SilentlyContinue).FailedChecks | Should -Be 0
    }
}
