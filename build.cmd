@echo off
rem Builds dist\PrecinctModPicker.exe (no SDK needed - uses the compiler that ships with Windows).
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File "%~dp0build.ps1"
if errorlevel 1 pause
