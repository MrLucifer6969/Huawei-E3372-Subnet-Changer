@echo off
setlocal
cd /d "%~dp0"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File ".\Huawei-E3372-Subnet-Changer.ps1"
endlocal
