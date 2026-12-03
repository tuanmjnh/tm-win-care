@echo off
chcp 65001 >nul
setlocal EnableDelayedExpansion
title Trinh Quan Ly Phien Ban Python (pymanager)

where pymanager >nul 2>&1
if %errorlevel% equ 0 (
    set "PY_CMD=pymanager"
) else (
    where py >nul 2>&1
    if !errorlevel! equ 0 (
        set "PY_CMD=py"
    ) else (
        echo [LOI] Khong tim thay pymanager hoac py tren he thong.
        echo Vui long cai dat Python Install Manager truoc.
        pause
        exit /b 1
    )
)

:MENU
cls
echo ============================================================
echo        TRINH QUAN LY PHIEN BAN PYTHON (%PY_CMD%)
echo ============================================================
echo   1. Xem cac phien ban DA CAI tren may
echo   2. Xem danh sach cac phien ban CO THE TAI (Online)
echo   3. Tai va cai dat phien ban moi (ho tro nhap nhieu ban)
echo   4. Cap nhat ban va moi nhat cho phien ban da cai
echo   5. Go bo mot phien ban Python
echo   6. Dat phien ban mac dinh cho he thong (User Env)
echo   7. Mo nhanh Python Interactive Shell theo phien ban
echo   0. Thoat
echo ============================================================
set "choice="
set /p "choice=Nhap lua chon cua ban [0-7]: "

if "%choice%"=="1" goto LIST_LOCAL
if "%choice%"=="2" goto LIST_ONLINE
if "%choice%"=="3" goto INSTALL_PY
if "%choice%"=="4" goto UPDATE_PY
if "%choice%"=="5" goto UNINSTALL_PY
if "%choice%"=="6" goto SET_DEFAULT
if "%choice%"=="7" goto RUN_SHELL
if "%choice%"=="0" goto EXIT_SCRIPT

echo.
echo [!] Lua chon khong hop le. Vui long thu lai.
timeout /t 2 >nul
goto MENU

:LIST_LOCAL
cls
echo --- DANH SACH PHIEN BAN PYTHON DA CAI DAT ---
echo.
%PY_CMD% list
echo.
pause
goto MENU

:LIST_ONLINE
cls
echo --- DANH SACH PHIEN BAN CO THE TAI (ONLINE) ---
echo Dang tai du lieu tu may chu...
echo.
%PY_CMD% list --online
echo.
pause
goto MENU

:INSTALL_PY
cls
echo --- CAI DAT PHIEN BAN PYTHON MOI ---
echo Goi y: Nhap 1 ban (vd: 3.12) hoac nhieu ban cach nhau boi dau cach (vd: 3.11 3.12 3.13)
echo Nhap "3" de cai ban Python 3 on dinh moi nhat. De trong de quay lai.
echo.
set "ver_install="
set /p "ver_install=Nhap phien ban muon cai: "
if "%ver_install%"=="" goto MENU

echo.
echo Dang tien hanh tai va cai dat: %ver_install% ...
%PY_CMD% install %ver_install%
echo.
pause
goto MENU

:UPDATE_PY
cls
echo --- CAP NHAT PHIEN BAN PYTHON ---
echo Cac ban hien co tren may:
%PY_CMD% list
echo.
set "ver_update="
set /p "ver_update=Nhap phien ban muon cap nhat (vd: 3.12, de trong de quay lai): "
if "%ver_update%"=="" goto MENU

echo.
echo Dang cap nhat Python %ver_update% ...
%PY_CMD% install %ver_update% --update
echo.
pause
goto MENU

:UNINSTALL_PY
cls
echo --- GO BO PHIEN BAN PYTHON ---
echo Cac ban hien co tren may:
%PY_CMD% list
echo.
set "ver_uninstall="
set /p "ver_uninstall=Nhap phien ban muon go bo (vd: 3.11, de trong de quay lai): "
if "%ver_uninstall%"=="" goto MENU

set "confirm="
set /p "confirm=Ban co chac chan muon go bo Python %ver_uninstall%? (Y/N): "
if /i not "%confirm%"=="Y" goto MENU

echo.
echo Dang go bo Python %ver_uninstall% ...
%PY_CMD% uninstall %ver_uninstall%
echo.
pause
goto MENU

:SET_DEFAULT
cls
echo --- DAT PHIEN BAN PYTHON MAC DINH ---
echo Cac ban hien co tren may:
%PY_CMD% list
echo.
echo Luu y: Thiet lap bien moi truong PYTHON_MANAGER_DEFAULT cho User hien tai.
set "ver_default="
set /p "ver_default=Nhap phien ban muon dat lam mac dinh (vd: 3.12, de trong de quay lai): "
if "%ver_default%"=="" goto MENU

setx PYTHON_MANAGER_DEFAULT "%ver_default%" >nul
if %errorlevel% equ 0 (
    echo.
    echo [THANH CONG] Da dat Python %ver_default% lam mac dinh.
    echo Khoi dong lai Terminal/CMD moi de thay doi co hieu luc hoan toan.
) else (
    echo.
    echo [LOI] Khong the luu bien moi truong.
)
echo.
pause
goto MENU

:RUN_SHELL
cls
echo --- MO NHANH PYTHON SHELL ---
%PY_CMD% list
echo.
set "ver_run="
set /p "ver_run=Nhap phien ban muon chay (vd: 3.12, bo trong de chay ban mac dinh): "

cls
if "%ver_run%"=="" (
    echo Dang khoi chay Python mac dinh... Go exit() de thoat ve Menu.
    echo.
    py
) else (
    echo Dang khoi chay Python %ver_run%... Go exit() de thoat ve Menu.
    echo.
    py -%ver_run%
)
echo.
pause
goto MENU

:EXIT_SCRIPT
endlocal
exit /b 0