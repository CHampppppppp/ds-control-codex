# Puts Microsoft's WebView2 SDK into .build\webview2: the header and the static library the Windows build needs
# (roadmap.md D4). Nothing of it is in the repository. Does nothing when it is there.
param([string]$Destination = (Join-Path $PSScriptRoot '..\..\.build\webview2'))
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$version = '1.0.4314.35'
$sha256 = '90778deb1b77e36292828b4b5833c9255c27533f40e0ddd55891ae718944edc4'
$target = Join-Path $Destination $version
if (Test-Path (Join-Path $target 'x64\WebView2LoaderStatic.lib')) { exit 0 }
New-Item -ItemType Directory -Force $target | Out-Null
$package = Join-Path $target "microsoft.web.webview2.$version.nupkg"
if (-not (Test-Path $package)) {
    Invoke-WebRequest -Uri "https://api.nuget.org/v3-flatcontainer/microsoft.web.webview2/$version/microsoft.web.webview2.$version.nupkg" -OutFile $package -TimeoutSec 300
}
if ((Get-FileHash -Algorithm SHA256 $package).Hash -ne $sha256) { Remove-Item $package; throw 'the WebView2 package is not the expected one' }
# A .nupkg is a zip: only the native half and the licence are taken out.
Add-Type -AssemblyName System.IO.Compression.FileSystem
$zip = [IO.Compression.ZipFile]::OpenRead($package)
try {
    foreach ($entry in $zip.Entries) {
        if ($entry.FullName -notmatch '^(build/native/(include|x64|arm64)/.*[^/]|LICENSE\.txt|NOTICE\.txt)$') { continue }
        $out = Join-Path $target (($entry.FullName -replace '^build/native/', '') -replace '/', '\')
        New-Item -ItemType Directory -Force (Split-Path -Parent $out) | Out-Null
        [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $out, $true)
    }
} finally { $zip.Dispose() }
"WebView2 SDK $version"
