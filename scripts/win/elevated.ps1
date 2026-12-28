# XP-314: installs the helper for administrators' windows, or takes it away again. It is in the package, beside
# the program; the maintainer chose it on 2026-12-22 and accepted what it means.
#
#   elevated.ps1 [-App <DS Control.exe>] [-Quiet]     installs it for the person who runs this, and starts it
#   elevated.ps1 -Uninstall [-Quiet]
#
# Asks once for an administrator (Windows' own prompt). Puts ds-control-elevated.exe under Program Files, writes
# beside it which DS Control it serves (the installed one of this person), and registers a task that starts it at
# this person's logon with their full rights. The helper sends input only while an administrator's window is in front,
# opens no program and reads nothing. Nothing else on the computer is changed.
# ASCII only: Windows PowerShell reads a script without a mark as the system's code page. The texts are in install.json.
[CmdletBinding()]
param([string]$App = (Join-Path $env:LOCALAPPDATA 'Programs\DS Control\DS Control.exe'), [switch]$Uninstall, [switch]$Quiet,
      [string]$User = [Security.Principal.WindowsIdentity]::GetCurrent().Name, [switch]$Raised)
$ErrorActionPreference = 'Stop'

$name = 'DS Control Helper'
$folder = Join-Path $env:ProgramFiles $name
$program = Join-Path $folder 'ds-control-elevated.exe'
$texts = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'install.json')) | ConvertFrom-Json
$texts = if ((Get-UICulture).Name -like 'zh*') { $texts.zh } else { $texts.en }
function Say([string]$Text, [string]$Icon = 'Information') {
    if ($Quiet) { $Text; return }
    Add-Type -AssemblyName System.Windows.Forms
    [Windows.Forms.MessageBox]::Show($Text, 'DS Control', 'OK', $Icon) | Out-Null
}

try {
    $admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    if (-not $admin) {
        if ($Raised) { throw $texts.'app.installer.elevated.declined.error' }
        # Once more as an administrator, for this person and this DS Control (an administrator's account may be another).
        $arguments = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"", '-User', "`"$User`"", '-App', "`"$App`"", '-Raised')
        if ($Uninstall) { $arguments += '-Uninstall' }
        if ($Quiet) { $arguments += '-Quiet' }
        try { $raised = Start-Process powershell.exe -ArgumentList $arguments -Verb RunAs -WindowStyle Hidden -Wait -PassThru }
        catch { throw $texts.'app.installer.elevated.declined.error' }
        exit $raised.ExitCode
    }

    # Whatever runs now goes first: a task, then the program itself.
    if (Get-ScheduledTask -TaskName $name -ErrorAction SilentlyContinue) {
        Stop-ScheduledTask -TaskName $name -ErrorAction SilentlyContinue
        Unregister-ScheduledTask -TaskName $name -Confirm:$false
    }
    Get-Process -Name 'ds-control-elevated' -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $program } | Stop-Process -Force
    for ($i = 0; $i -lt 50 -and (Get-Process -Name 'ds-control-elevated' -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $program }); $i++) { Start-Sleep -Milliseconds 100 }
    if ($Uninstall) {
        if (Test-Path $folder) { Remove-Item $folder -Recurse -Force }
        Say $texts.'app.installer.elevated.removed.status'
        exit 0
    }

    # Only the DS Control that the installer put there is served.
    $appFolder = Split-Path $App
    if (-not ((Test-Path $App) -and (Test-Path (Join-Path $appFolder 'install.json')))) { throw $texts.'app.installer.elevated.noApp.error' }
    $source = Join-Path $PSScriptRoot 'elevated'
    if (-not (Test-Path (Join-Path $source 'ds-control-elevated.exe'))) { throw $texts.'app.installer.extractFirst.error' }
    New-Item -ItemType Directory -Force $folder | Out-Null
    Copy-Item (Join-Path $source '*') $folder -Force
    Get-ChildItem $folder -File | Unblock-File
    [IO.File]::WriteAllText((Join-Path $folder 'allowed.txt'), (Resolve-Path $App).Path, (New-Object Text.UTF8Encoding $false))

    $action = New-ScheduledTaskAction -Execute $program -WorkingDirectory $folder
    $trigger = New-ScheduledTaskTrigger -AtLogOn -User $User
    $principal = New-ScheduledTaskPrincipal -UserId $User -LogonType Interactive -RunLevel Highest
    $settings = New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
        -MultipleInstances IgnoreNew -StartWhenAvailable
    Register-ScheduledTask -TaskName $name -Action $action -Trigger $trigger -Principal $principal -Settings $settings | Out-Null
    Start-ScheduledTask -TaskName $name
    Say $texts.'app.installer.elevated.done.status'
} catch {
    Say "$($texts.'app.installer.failed.error')`n$($_.Exception.Message)" 'Error'
    exit 1
}
