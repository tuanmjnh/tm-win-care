@echo off
chcp 65001 >nul
setlocal EnableDelayedExpansion
title Project Manager - Quản lý project D:\Applications

cd /d "%~dp0"

set "PS_EXE=powershell.exe"
where pwsh.exe >nul 2>nul
if %ERRORLEVEL% equ 0 set "PS_EXE=pwsh.exe"

if not exist "%~dp0Project-Manager.ps1" (
    echo [LỖI] Không tìm thấy Project-Manager.ps1 cùng thư mục.
    pause
    exit /b 1
)

"%PS_EXE%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0Project-Manager.ps1" %*
set "EXITCODE=%ERRORLEVEL%"

if "%~1"=="" pause
endlocal & exit /b %EXITCODE%
