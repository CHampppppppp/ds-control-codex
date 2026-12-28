# Builds and runs setup\SetupCheck.cs with Windows' own C# compiler: the installer's every way, without installing anything.
#   powershell -ExecutionPolicy Bypass -File scripts\win\setup-check.ps1
$ErrorActionPreference = 'Stop'
$made = Join-Path $env:TEMP "ds-setup-check-$PID.exe"
$source = Join-Path $PSScriptRoot 'setup'
try {
    & "$env:SystemRoot\Microsoft.NET\Framework64\v4.0.30319\csc.exe" /nologo /platform:x64 /out:$made /r:System.IO.Compression.dll /r:System.Web.Extensions.dll `
        (Join-Path $source 'Setup.cs') (Join-Path $source 'SetupCheck.cs')
    if ($LASTEXITCODE -ne 0) { throw 'SetupCheck.cs does not compile' }
    & $made
    $ended = $LASTEXITCODE
} finally { Remove-Item $made -ErrorAction SilentlyContinue }
exit $ended
