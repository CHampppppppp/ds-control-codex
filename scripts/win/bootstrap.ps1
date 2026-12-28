<#
.SYNOPSIS
  XP-001: Windows development machine setup for DS Control.

.DESCRIPTION
  Installs pinned versions of the Swift toolchain and the Visual Studio 2022 Build Tools components Swift needs
  (MSVC x64/x86, MSVC ARM64, a Windows 11 SDK), and the Node version the repository names, then checks and prints
  what is installed. Safe to run again: anything already present is only checked.

  Component ids and the install method follow https://www.swift.org/install/windows/ (read 2026-12-08). That page uses
  the Community edition; the maintainer approved Build Tools (roadmap D2), which takes the same component ids.

  Node and Developer Mode change the whole machine, so the script is careful with both:
    - Node: the version comes from ui/package.json `engines.node`. A missing Node is installed. A different one is
      replaced only with -UpgradeNode, because the install is machine-wide and other projects share it (the
      maintainer approved that upgrade for the first machine on 2026-12-08).
    - Developer Mode: reported, and turned on only with -EnableDeveloperMode. SwiftPM and two DSConfig tests create
      symbolic links, which Windows allows without elevation only in Developer Mode.
    - The script never elevates silently. The Visual Studio installer, the Node installer and the Developer Mode
      switch each ask for administrator rights through UAC; the person at the machine confirms those prompts.

  This file is ASCII on purpose: Windows PowerShell 5.1 reads a script without a byte-order mark in the system code
  page, so non-ASCII text here would print as mojibake on some machines.

.PARAMETER SwiftVersion
  Exact winget version of Swift.Toolchain.

.PARAMETER BuildToolsVersion
  Exact winget version of Microsoft.VisualStudio.2022.BuildTools. The winget entry pins the bootstrapper; the script
  prints the MSVC toolset version that actually landed.

.PARAMETER WindowsSdk
  Build number of the Windows 11 SDK component (Microsoft.VisualStudio.Component.Windows11SDK.<n>). swift.org's main
  install page says 22621; its winget and manual pages say 22000 and add "you may install a newer SDK instead".

.PARAMETER NodePackage
  winget id the Node version is taken from. OpenJS.NodeJS.LTS carries the 26.x releases the repository pins;
  the plain OpenJS.NodeJS entry did not have 26.13.1 on 2026-12-08.

.PARAMETER UpgradeNode
  Replace a Node that differs from ui/package.json `engines.node` (machine-wide). Without it a different Node is
  only reported.

.PARAMETER EnableDeveloperMode
  Turn Windows Developer Mode on if it is off (one registry value under HKLM, through an elevated reg.exe).

.PARAMETER CheckOnly
  Install nothing and change nothing; check and print.

.PARAMETER Smoke
  After the checks, build and test a minimal Swift package (XCTest) in a temporary folder with a freshly read
  environment, the way a newly opened terminal would see it.

.PARAMETER Strict
  Also fail (exit 1) on the advisory checks: Node version and Developer Mode.

.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File scripts\win\bootstrap.ps1 -UpgradeNode -EnableDeveloperMode -Smoke

.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File scripts\win\bootstrap.ps1 -Smoke

.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File scripts\win\bootstrap.ps1 -CheckOnly
#>
[CmdletBinding()]
param(
    [string]$SwiftVersion = '6.4.3',
    [string]$BuildToolsVersion = '17.14.45',
    [string]$WindowsSdk = '22621',
    [string]$NodePackage = 'OpenJS.NodeJS.LTS',
    [switch]$UpgradeNode,
    [switch]$EnableDeveloperMode,
    [switch]$CheckOnly,
    [switch]$Smoke,
    [switch]$Strict
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$vsComponents = @(
    "Microsoft.VisualStudio.Component.Windows11SDK.$WindowsSdk",
    'Microsoft.VisualStudio.Component.VC.Tools.x86.x64',
    'Microsoft.VisualStudio.Component.VC.Tools.ARM64'
)
$vsWhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
$vsSetup = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\setup.exe'

$results = New-Object System.Collections.Generic.List[object]
function Add-Result([string]$Item, [string]$State, [string]$Detail) {
    # State: OK, FAIL (required), WARN (advisory).
    $results.Add([pscustomobject]@{ Item = $Item; State = $State; Detail = $Detail })
}
function Write-Step([string]$Text) { Write-Host ''; Write-Host "== $Text" }

# Runs a command line through cmd.exe so that stderr is merged without PowerShell 5.1 turning it into error records.
function Invoke-Native([string]$CommandLine, [string]$WorkingDirectory) {
    $previous = Get-Location
    if ($WorkingDirectory) { Set-Location -LiteralPath $WorkingDirectory }
    try {
        $output = & $env:ComSpec /d /c "$CommandLine 2>&1"
        return [pscustomobject]@{ ExitCode = $LASTEXITCODE; Output = @($output) }
    } finally {
        Set-Location -LiteralPath $previous
    }
}

# Installers change PATH and other variables in the registry; a running shell keeps its old copy. Reading the
# registry again gives this process what a newly opened terminal would get.
function Update-ProcessEnvironment {
    $machine = [Environment]::GetEnvironmentVariables('Machine')
    $user = [Environment]::GetEnvironmentVariables('User')
    foreach ($scope in @($machine, $user)) {
        foreach ($name in $scope.Keys) {
            if ($name -ieq 'Path' -or $name -ieq 'PSModulePath') { continue }
            [Environment]::SetEnvironmentVariable($name, [string]$scope[$name], 'Process')
        }
    }
    $paths = @()
    foreach ($scope in @($machine, $user)) {
        foreach ($name in $scope.Keys) {
            if ($name -ieq 'Path') { $paths += ([string]$scope[$name]).Split(';') | Where-Object { $_ } }
        }
    }
    $env:Path = ($paths | Select-Object -Unique) -join ';'
}

function Get-SwiftVersion {
    $swift = Get-Command swift.exe -ErrorAction SilentlyContinue
    if (-not $swift) { return $null }
    $run = Invoke-Native "`"$($swift.Source)`" --version"
    $text = ($run.Output -join "`n")
    $version = $null
    if ($text -match 'Swift version ([0-9]+(\.[0-9]+)+)') { $version = $Matches[1] }
    $target = $null
    if ($text -match 'Target:\s*(\S+)') { $target = $Matches[1] }
    return [pscustomobject]@{ Path = $swift.Source; Version = $version; Target = $target; Raw = $text }
}

function Get-VSInstances {
    if (-not (Test-Path -LiteralPath $vsWhere)) { return @() }
    $json = & $vsWhere -products * -version '[17.0,18.0)' -format json -utf8
    if (-not $json) { return @() }
    return @(($json -join "`n") | ConvertFrom-Json)
}

# The first Visual Studio 2022 instance (any edition) that has the component, or $null.
function Find-VSComponent([string]$Component) {
    if (-not (Test-Path -LiteralPath $vsWhere)) { return $null }
    $path = & $vsWhere -products * -version '[17.0,18.0)' -requires $Component -property installationPath
    if ($path) { return @($path)[0] }
    return $null
}

function Get-MissingVSComponents {
    return @($vsComponents | Where-Object { -not (Find-VSComponent $_) })
}

function Get-ManualVSCommand {
    $adds = ($vsComponents | ForEach-Object { "--add $_" }) -join ' '
    return "winget install --id Microsoft.VisualStudio.2022.BuildTools --exact --version $BuildToolsVersion --source winget --custom `"$adds`""
}

# ---------------------------------------------------------------------------------------------------------------
Write-Host "DS Control bootstrap (XP-001)  repo: $repoRoot"
Write-Host "Pinned: Swift.Toolchain $SwiftVersion, VS 2022 Build Tools $BuildToolsVersion, Windows 11 SDK $WindowsSdk"
if ($CheckOnly) { Write-Host 'Check only: nothing will be installed or changed.' }

$winget = Get-Command winget.exe -ErrorAction SilentlyContinue
if (-not $winget -and -not $CheckOnly) {
    throw 'winget was not found. Install "App Installer" from the Microsoft Store, then run this script again.'
}

# --- Swift toolchain ---------------------------------------------------------------------------------------------
Write-Step 'Swift toolchain'
Update-ProcessEnvironment
$swiftInfo = Get-SwiftVersion
if (-not $swiftInfo -and -not $CheckOnly) {
    Write-Host "Installing Swift.Toolchain $SwiftVersion with winget (per-user, under %LocalAppData%\Programs\Swift) ..."
    & $winget.Source install --id Swift.Toolchain --exact --version $SwiftVersion --source winget `
        --accept-source-agreements --accept-package-agreements --disable-interactivity
    Write-Host "winget exit code: $LASTEXITCODE"
    Update-ProcessEnvironment
    $swiftInfo = Get-SwiftVersion
}
if (-not $swiftInfo) {
    Add-Result 'Swift toolchain' 'FAIL' "not found; wanted $SwiftVersion"
} elseif ($swiftInfo.Version -ne $SwiftVersion) {
    Add-Result 'Swift toolchain' 'FAIL' ("found {0}, pinned {1} ({2}). Remove the other version or run: winget install --id Swift.Toolchain --exact --version {1} --source winget" -f $swiftInfo.Version, $SwiftVersion, $swiftInfo.Path)
} else {
    Add-Result 'Swift toolchain' 'OK' ("{0}  target {1}  {2}" -f $swiftInfo.Version, $swiftInfo.Target, $swiftInfo.Path)
}
if ($env:SDKROOT) { Write-Host "SDKROOT = $env:SDKROOT" }

# --- Visual Studio 2022 Build Tools ------------------------------------------------------------------------------
Write-Step 'Visual Studio 2022 components (MSVC x64/x86, MSVC ARM64, Windows 11 SDK)'
# @(...) on every call: a PowerShell function that returns an empty array hands back $null, and strict mode
# then refuses .Count.
$missing = @(Get-MissingVSComponents)
if ($missing.Count -gt 0 -and -not $CheckOnly) {
    $instances = @(Get-VSInstances)
    $buildTools = @($instances | Where-Object { $_.productId -eq 'Microsoft.VisualStudio.Product.BuildTools' })
    Write-Host ('Missing: ' + ($missing -join ', '))
    Write-Host 'The Visual Studio installer needs administrator rights. A UAC prompt will appear; confirm it yourself.'
    if ($buildTools.Count -gt 0 -and (Test-Path -LiteralPath $vsSetup)) {
        # Build Tools is there without some components: add them to that instance.
        $arguments = @('modify', '--installPath', "`"$($buildTools[0].installationPath)`"")
        foreach ($component in $missing) { $arguments += @('--add', $component) }
        $arguments += @('--quiet', '--norestart')
        Write-Host "Adding components to $($buildTools[0].installationPath) ..."
        try {
            $process = Start-Process -FilePath $vsSetup -ArgumentList $arguments -Verb RunAs -Wait -PassThru
            Write-Host "Visual Studio installer exit code: $($process.ExitCode)"
        } catch {
            Write-Host "Could not start the Visual Studio installer elevated: $($_.Exception.Message)"
        }
    } else {
        $adds = ($vsComponents | ForEach-Object { "--add $_" }) -join ' '
        Write-Host "Installing Microsoft.VisualStudio.2022.BuildTools $BuildToolsVersion with winget (several GB, takes a while) ..."
        & $winget.Source install --id Microsoft.VisualStudio.2022.BuildTools --exact --version $BuildToolsVersion --source winget `
            --custom $adds --accept-source-agreements --accept-package-agreements --disable-interactivity
        Write-Host "winget exit code: $LASTEXITCODE"
        if ($LASTEXITCODE -ne 0) {
            Write-Host 'If winget printed "Installer failed with exit code: 1602", the UAC prompt was declined or timed out'
            Write-Host '(it waits about two minutes). Run this script again while you are at the machine, or from an'
            Write-Host 'administrator terminal, where no prompt is needed.'
        }
    }
    $missing = @(Get-MissingVSComponents)
}

$instances = @(Get-VSInstances)
foreach ($instance in $instances) {
    Write-Host ("Visual Studio instance: {0} {1}  {2}" -f $instance.displayName, $instance.catalog.productDisplayVersion, $instance.installationPath)
}
if ($missing.Count -gt 0) {
    Add-Result 'Visual Studio components' 'FAIL' ('missing: ' + ($missing -join ', ') + '. In an administrator terminal run: ' + (Get-ManualVSCommand))
} else {
    Add-Result 'Visual Studio components' 'OK' ($vsComponents -join ', ')
}

# MSVC toolsets and the architectures each one can link for.
$vcRoot = Find-VSComponent 'Microsoft.VisualStudio.Component.VC.Tools.x86.x64'
if ($vcRoot) {
    $toolsets = @(Get-ChildItem -LiteralPath (Join-Path $vcRoot 'VC\Tools\MSVC') -Directory -ErrorAction SilentlyContinue | Sort-Object Name)
    if ($toolsets.Count -eq 0) {
        Add-Result 'MSVC toolset' 'FAIL' "no toolset under $vcRoot\VC\Tools\MSVC"
    } else {
        $newest = $toolsets[-1]
        $architectures = @('x64', 'arm64') | Where-Object { Test-Path -LiteralPath (Join-Path $newest.FullName "lib\$_\vcruntime.lib") }
        $state = 'OK'
        if (@($architectures).Count -lt 2) { $state = 'FAIL' }
        Add-Result 'MSVC toolset' $state ("{0}  libraries: {1}" -f $newest.Name, (@($architectures) -join ', '))
    }
} else {
    Add-Result 'MSVC toolset' 'FAIL' 'not installed'
}

# Windows SDK versions on disk and the architectures each one has import libraries for.
$sdkRoot = $null
foreach ($key in @('HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows Kits\Installed Roots', 'HKLM:\SOFTWARE\Microsoft\Windows Kits\Installed Roots')) {
    $property = Get-ItemProperty -Path $key -Name KitsRoot10 -ErrorAction SilentlyContinue
    if ($property) { $sdkRoot = $property.KitsRoot10; break }
}
if ($sdkRoot -and (Test-Path -LiteralPath (Join-Path $sdkRoot 'Include'))) {
    $sdkVersions = @(Get-ChildItem -LiteralPath (Join-Path $sdkRoot 'Include') -Directory | Where-Object { $_.Name -like '10.*' } | Sort-Object Name)
    $described = @()
    $wantedPresent = $false
    foreach ($sdkVersion in $sdkVersions) {
        $architectures = @('x64', 'arm64') | Where-Object { Test-Path -LiteralPath (Join-Path $sdkRoot "Lib\$($sdkVersion.Name)\um\$_\kernel32.lib") }
        $described += ("{0} ({1})" -f $sdkVersion.Name, (@($architectures) -join ', '))
        if ($sdkVersion.Name -like "10.0.$WindowsSdk.*" -and @($architectures).Count -eq 2) { $wantedPresent = $true }
    }
    if ($wantedPresent) {
        Add-Result 'Windows SDK' 'OK' ($described -join '; ')
    } else {
        Add-Result 'Windows SDK' 'FAIL' ("10.0.$WindowsSdk with x64 and arm64 libraries not found; on disk: " + ($described -join '; '))
    }
} else {
    Add-Result 'Windows SDK' 'FAIL' 'not installed'
}

# --- Node, Developer Mode, Git -----------------------------------------------------------------------------------
Write-Step 'Node, Developer Mode, Git'

# Node: the repository names the version (ui/package.json engines.node). A missing Node is installed; a different
# one is replaced only with -UpgradeNode, because the install is machine-wide and other projects share it.
function Get-NodeVersion {
    $command = Get-Command node.exe -ErrorAction SilentlyContinue
    if (-not $command) { return $null }
    return ((Invoke-Native "`"$($command.Source)`" --version").Output -join '').Trim().TrimStart('v')
}
$wantedNode = $null
$packageJson = Join-Path $repoRoot 'ui\package.json'
if (Test-Path -LiteralPath $packageJson) {
    $package = Get-Content -LiteralPath $packageJson -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($package.PSObject.Properties['engines'] -and $package.engines.PSObject.Properties['node']) { $wantedNode = [string]$package.engines.node }
}
$nvmrc = Join-Path $repoRoot 'ui\.nvmrc'
if (Test-Path -LiteralPath $nvmrc) {
    $nvmrcNode = (Get-Content -LiteralPath $nvmrc -Raw).Trim()
    if ($wantedNode -and $nvmrcNode -ne $wantedNode) { Write-Host "Note: ui/.nvmrc says $nvmrcNode but ui/package.json engines.node says $wantedNode." }
}
$nodeVersion = Get-NodeVersion
$nodeCommand = "winget install --id $NodePackage --exact --version $wantedNode --source winget"
if ($wantedNode -and -not $CheckOnly -and $nodeVersion -ne $wantedNode -and (-not $nodeVersion -or $UpgradeNode)) {
    if ($nodeVersion) {
        Write-Host "Replacing Node $nodeVersion with $wantedNode ($NodePackage, machine-wide) ..."
    } else {
        Write-Host "Installing Node $wantedNode ($NodePackage, machine-wide) ..."
    }
    Write-Host 'The Node installer needs administrator rights. A UAC prompt will appear; confirm it yourself.'
    & $winget.Source install --id $NodePackage --exact --version $wantedNode --source winget `
        --accept-source-agreements --accept-package-agreements --disable-interactivity
    Write-Host "winget exit code: $LASTEXITCODE"
    Update-ProcessEnvironment
    $nodeVersion = Get-NodeVersion
}
if (-not $wantedNode) {
    Add-Result 'Node' 'WARN' 'ui/package.json has no engines.node to compare with'
} elseif (-not $nodeVersion) {
    Add-Result 'Node' 'WARN' "not found; the repository wants $wantedNode (ui/package.json engines.node). Run: $nodeCommand"
} elseif ($nodeVersion -ne $wantedNode) {
    Add-Result 'Node' 'WARN' "found $nodeVersion, the repository wants $wantedNode (ui/package.json engines.node). Run this script with -UpgradeNode to replace it machine-wide, or: $nodeCommand"
} else {
    $npmVersion = ((Invoke-Native 'npm --version').Output -join '').Trim()
    Add-Result 'Node' 'OK' "$nodeVersion  npm $npmVersion"
}

# Developer Mode: SwiftPM and two DSConfig tests create symbolic links; Windows lets an unelevated process do that
# only in Developer Mode. It is a machine-wide setting, so it is changed only when asked.
function Test-DeveloperMode {
    $value = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\AppModelUnlock' -Name AllowDevelopmentWithoutDevLicense -ErrorAction SilentlyContinue
    return [bool]($value -and $value.AllowDevelopmentWithoutDevLicense -eq 1)
}
if (-not (Test-DeveloperMode) -and $EnableDeveloperMode -and -not $CheckOnly) {
    Write-Host 'Turning Developer Mode on (one registry value under HKLM). A UAC prompt will appear; confirm it yourself.'
    try {
        $arguments = @('add', 'HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\AppModelUnlock', '/v', 'AllowDevelopmentWithoutDevLicense', '/t', 'REG_DWORD', '/d', '1', '/f')
        $process = Start-Process -FilePath (Join-Path $env:SystemRoot 'System32\reg.exe') -ArgumentList $arguments -Verb RunAs -Wait -PassThru -WindowStyle Hidden
        Write-Host "reg.exe exit code: $($process.ExitCode)"
    } catch {
        Write-Host "Developer Mode was not changed: $($_.Exception.Message)"
    }
}
if (Test-DeveloperMode) {
    Add-Result 'Developer Mode' 'OK' 'on'
} else {
    Add-Result 'Developer Mode' 'WARN' 'off. swift build warns every time and tests that create symbolic links fail. Run this script with -EnableDeveloperMode, or turn it on in Settings > System > For developers.'
}

$git = Get-Command git.exe -ErrorAction SilentlyContinue
if ($git) { Add-Result 'Git' 'OK' (((Invoke-Native "`"$($git.Source)`" --version").Output -join '').Trim()) } else { Add-Result 'Git' 'WARN' 'not found' }

# --- Smoke test --------------------------------------------------------------------------------------------------
if ($Smoke) {
    Write-Step 'Smoke test: swift build and swift test on a minimal package'
    $toolchainReady = -not ($results | Where-Object { $_.State -eq 'FAIL' })
    if (-not $toolchainReady) {
        Add-Result 'Smoke test' 'FAIL' 'skipped: the toolchain checks above did not pass'
    } else {
        $smokeRoot = Join-Path ([IO.Path]::GetTempPath()) ('dsc-bootstrap-smoke-' + [Guid]::NewGuid().ToString('N').Substring(0, 8))
        New-Item -ItemType Directory -Path (Join-Path $smokeRoot 'Sources\Smoke') -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $smokeRoot 'Tests\SmokeTests') -Force | Out-Null
        @'
// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Smoke",
    targets: [
        .target(name: "Smoke"),
        .testTarget(name: "SmokeTests", dependencies: ["Smoke"])
    ]
)
'@ | Set-Content -LiteralPath (Join-Path $smokeRoot 'Package.swift') -Encoding ascii
        @'
import Foundation

public func smokeDigest(_ text: String) -> String {
    Data(text.utf8).map { String(format: "%02x", $0) }.joined()
}
'@ | Set-Content -LiteralPath (Join-Path $smokeRoot 'Sources\Smoke\Smoke.swift') -Encoding ascii
        @'
import XCTest
@testable import Smoke

final class SmokeTests: XCTestCase {
    func testFoundationAndXCTestRun() {
        XCTAssertEqual(smokeDigest("ds"), "6473")
    }
}
'@ | Set-Content -LiteralPath (Join-Path $smokeRoot 'Tests\SmokeTests\SmokeTests.swift') -Encoding ascii
        try {
            $watch = [Diagnostics.Stopwatch]::StartNew()
            $build = Invoke-Native 'swift build' $smokeRoot
            $buildSeconds = [math]::Round($watch.Elapsed.TotalSeconds, 1)
            $build.Output | Select-Object -Last 6 | ForEach-Object { Write-Host "  $_" }
            if ($build.ExitCode -ne 0) {
                Add-Result 'Smoke test' 'FAIL' "swift build exit code $($build.ExitCode) after $buildSeconds s"
            } else {
                $watch.Restart()
                $test = Invoke-Native 'swift test' $smokeRoot
                $testSeconds = [math]::Round($watch.Elapsed.TotalSeconds, 1)
                $test.Output | Select-Object -Last 8 | ForEach-Object { Write-Host "  $_" }
                $executed = ($test.Output | Where-Object { $_ -match 'Executed \d+ test' } | Select-Object -Last 1)
                if ($test.ExitCode -ne 0) {
                    Add-Result 'Smoke test' 'FAIL' "swift test exit code $($test.ExitCode) after $testSeconds s"
                } else {
                    Add-Result 'Smoke test' 'OK' ("swift build {0} s, swift test {1} s. {2}" -f $buildSeconds, $testSeconds, ([string]$executed).Trim())
                }
            }
        } finally {
            Remove-Item -LiteralPath $smokeRoot -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

# --- WebView2 SDK: the main window's header and library, pinned, in .build ----------------------------------------
try { & (Join-Path $PSScriptRoot 'webview2.ps1'); Add-Result 'WebView2 SDK' 'OK' '.build\webview2' } catch { Add-Result 'WebView2 SDK' 'FAIL' $_.Exception.Message }

# --- Summary -----------------------------------------------------------------------------------------------------
Write-Step 'Summary'
foreach ($result in $results) {
    Write-Host ("[{0,-4}] {1,-26} {2}" -f $result.State, $result.Item, $result.Detail)
}
$failed = @($results | Where-Object { $_.State -eq 'FAIL' })
$warned = @($results | Where-Object { $_.State -eq 'WARN' })
Write-Host ''
if ($failed.Count -gt 0) {
    Write-Host "$($failed.Count) required check(s) failed."
    exit 1
}
if ($warned.Count -gt 0 -and $Strict) {
    Write-Host "$($warned.Count) advisory check(s) need attention (-Strict)."
    exit 1
}
if ($warned.Count -gt 0) { Write-Host "Toolchain ready. $($warned.Count) advisory item(s) above are not as the repository wants." } else { Write-Host 'Toolchain ready.' }
Write-Host 'Open a new terminal before using swift or node: PATH changes do not reach shells that were already open.'
exit 0
