@echo off
setlocal
findstr /C:"function Get-HuaweiApiErrorCode" Huawei-E3372-Subnet-Changer.ps1 >nul || (
  echo ERROR: v1.0.3 fix not detected.
  exit /b 1
)
echo OK: corrected v1.0.3 script detected.
type VERSION
