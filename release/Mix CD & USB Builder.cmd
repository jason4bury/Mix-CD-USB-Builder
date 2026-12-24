@echo off
rem Mix CD & USB Builder - double-click to start it.
rem Each time, this makes (or refreshes) the Mix CD & USB Builder shortcut in this folder and in the Start menu,
rem then starts Mix CD & USB Builder from it. After the first run you can use the shortcut, the Start menu or
rem a pinned taskbar button instead: they start Mix CD & USB Builder without a console window.
rem The execution-policy bypass applies to Mix CD & USB Builder's own run only; no Windows settings are changed.
rem If Mix CD & USB Builder doesn't open, run   "Mix CD & USB Builder.cmd" debug   to start it in this window and see any errors.
setlocal
set "PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if /i "%~1"=="debug" (
    "%PS%" -NoProfile -ExecutionPolicy Bypass -STA -File "%~dp0Mix-CD-USB-Builder.ps1"
    pause
    exit /b
)
"%PS%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0New-MixCDUSBBuilderShortcut.ps1" -Launch
if errorlevel 1 pause
