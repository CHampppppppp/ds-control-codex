# Makes the installer people download out of the program's folder: one .exe with everything in it.
#   setup.ps1 -App <the folder build-app.ps1 made> -Out <the installer>
# The C# compiler is Windows' own (.NET Framework 4.8), and so is what it needs to run. Also puts Uninstall.exe, the same
# program without the package inside, into the folder.
[CmdletBinding()]
param([Parameter(Mandatory)][string]$App, [Parameter(Mandatory)][string]$Out)
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$source = Join-Path $PSScriptRoot 'setup'
$version = ([IO.File]::ReadAllText((Join-Path $root 'VERSION'))).Trim()
$framework = "$env:SystemRoot\Microsoft.NET\Framework64\v4.0.30319"
$work = Join-Path ([IO.Path]::GetTempPath()) "ds-control-setup-$PID"
New-Item -ItemType Directory -Force $work | Out-Null
try {
    & node (Join-Path $PSScriptRoot 'app-icon.mjs') "$work\app.ico"
    if ($LASTEXITCODE -ne 0) { throw 'the icon could not be made' }
    [IO.File]::WriteAllText("$work\app.manifest", @'
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<assembly xmlns="urn:schemas-microsoft-com:asm.v1" manifestVersion="1.0">
  <trustInfo xmlns="urn:schemas-microsoft-com:asm.v3">
    <security><requestedPrivileges><requestedExecutionLevel level="asInvoker" uiAccess="false"/></requestedPrivileges></security>
  </trustInfo>
  <compatibility xmlns="urn:schemas-microsoft-com:compatibility.v1">
    <application><supportedOS Id="{8e0f7a12-bfb3-4fe8-b9a5-48fd50a15a9a}"/></application>
  </compatibility>
</assembly>
'@)
    [IO.File]::WriteAllText("$work\Version.cs", @"
using System.Reflection;
[assembly: AssemblyTitle("DS Control Setup")]
[assembly: AssemblyProduct("DS Control")]
[assembly: AssemblyVersion("$version.0")]
[assembly: AssemblyFileVersion("$version.0")]
[assembly: AssemblyInformationalVersion("$version")]
"@)
    # Its words, out of the dictionaries.
    $texts = [ordered]@{}
    foreach ($language in @(@('zh', 'zh-Hans'), @('en', 'en'))) {
        $all = [IO.File]::ReadAllText((Join-Path $root "locales\$($language[1]).json")) | ConvertFrom-Json
        $texts[$language[0]] = [ordered]@{}
        foreach ($entry in $all.PSObject.Properties) { if ($entry.Name -match '^app\.installer\.') { $texts[$language[0]][$entry.Name] = $entry.Value } }
    }
    [IO.File]::WriteAllText("$work\texts.json", ($texts | ConvertTo-Json))
    function Compile([string]$To, [string[]]$More) {
        $wpf = 'PresentationCore', 'PresentationFramework', 'WindowsBase', 'UIAutomationTypes', 'UIAutomationProvider' | ForEach-Object { "/r:$framework\WPF\$_.dll" }
        & "$framework\csc.exe" /nologo /target:winexe /platform:x64 /optimize+ "/out:$To" "/win32icon:$work\app.ico" "/win32manifest:$work\app.manifest" `
            @wpf /r:System.Xaml.dll /r:System.IO.Compression.dll /r:System.Web.Extensions.dll /r:Microsoft.CSharp.dll `
            "/resource:$source\pad.png,pad.png" "/resource:$source\pad-dark.png,pad-dark.png" "/resource:$source\word.png,word.png" "/resource:$source\word-dark.png,word-dark.png" "/resource:$work\texts.json,texts.json" @More `
            "$source\Setup.cs" "$source\Window.cs" "$work\Version.cs" | Out-Host
        if ($LASTEXITCODE -ne 0) { throw "the installer does not compile: $To" }
    }
    Compile (Join-Path $App 'Uninstall.exe') @()
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [IO.Compression.ZipFile]::CreateFromDirectory($App, "$work\package.zip", 'Optimal', $false)
    Compile $Out @("/resource:$work\package.zip,package.zip")
    $Out
} finally { Remove-Item $work -Recurse -Force -ErrorAction SilentlyContinue }
