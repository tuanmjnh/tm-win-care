@echo off
chcp 65001 >nul
setlocal EnableDelayedExpansion
title App Manager - Quản lý project D:\Applications (Build/Dev)

cd /d "%~dp0"

set "PS_EXE=powershell.exe"
where pwsh.exe >nul 2>nul
if %ERRORLEVEL% equ 0 set "PS_EXE=pwsh.exe"

if not exist "%~dp0app-manager.ps1" (
    echo [LỖI] Không tìm thấy app-manager.ps1 cùng thư mục.
    pause
    exit /b 1
)

"%PS_EXE%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0app-manager.ps1" %*
set "EXITCODE=%ERRORLEVEL%"

if "%~1"=="" pause
endlocal & exit /b %EXITCODE%
