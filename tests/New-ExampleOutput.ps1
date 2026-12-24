#Requires -Version 5.1

<#
.SYNOPSIS
Regenerates examples/LAB-WS01_netdiag from invented data. Reads nothing from this machine or its network.

.EXAMPLE
.\tests\New-ExampleOutput.ps1
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param()

$ErrorActionPreference = 'Stop'
$savedName = $env:COMPUTERNAME
$target = Join-Path -Path $PSScriptRoot -ChildPath '../examples/LAB-WS01_netdiag'
$work = Join-Path -Path ([IO.Path]::GetTempPath()) -ChildPath "netdiag-$([guid]::NewGuid())"
if (-not $PSCmdlet.ShouldProcess($target, 'Regenerate example bundle')) {
    return
}
try {
    . (Join-Path -Path $PSScriptRoot -ChildPath 'Fixtures.ps1')
    $null = New-Item -ItemType Directory -Path $work
    New-StagedScripts -Destination $work
    $result = & (Join-Path -Path $work -ChildPath 'Export-NetDiagBundle.ps1') -OutputPath $work
    $null = New-Item -ItemType Directory -Path $target -Force
    # The real folder name ends in a timestamp. The example keeps a fixed name so links to it stay valid.
    Copy-Item -Path (Join-Path -Path $result.Folder -ChildPath '*') -Destination $target -Force
    $result | Select-Object -Property Flagged, Review, FailedChecks
}
finally {
    $env:COMPUTERNAME = $savedName
    if (Test-Path -LiteralPath $work) {
        Remove-Item -LiteralPath $work -Recurse
    }
}
