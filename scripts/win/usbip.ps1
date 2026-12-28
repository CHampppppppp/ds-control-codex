# Gets the installer of usbip-win2, the driver DS Control brings along (XP-310), into .build\usbip and prints its path.
# One version, checked against its SHA-256 every time; WindowsVoiceDriver.swift checks the same before it runs it.
param([string]$Destination = (Join-Path $PSScriptRoot '..\..\.build\usbip'))
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$file = 'USBip-0.9.8.1-x64.exe'
$sha256 = '38cad6d4432b52d5bb9409d9ad03b72fdffc4ada4cd3a48fbeca1a2752a8518a'
New-Item -ItemType Directory -Force $Destination | Out-Null
$path = Join-Path $Destination $file
if (-not (Test-Path $path)) {
    Invoke-WebRequest -Uri "https://github.com/vadimgrn/usbip-win2/releases/download/v.0.9.8.1/$file" -OutFile $path -TimeoutSec 600
}
if ((Get-FileHash -Algorithm SHA256 $path).Hash -ne $sha256) { Remove-Item $path; throw 'the usbip-win2 installer is not the expected one' }
$path
