@echo off
setlocal

:: Bật UTF-8 cho tiếng Việt có dấu
chcp 65001 >nul
set "PYTHONIOENCODING=utf-8"
set "LANG=en_US.UTF-8"

:: Thư mục làm việc mặc định
if not exist "D:\Applications" mkdir "D:\Applications"
cd /d "D:\Applications"

title Claude Code CLI (Auto-Approve)

:: Ưu tiên đường dẫn cố định bạn đã cung cấp, nếu không thấy sẽ tự tìm trong PATH
set "CLAUDE_CLI=%USERPROFILE%\.local\bin\claude.exe"

if not exist "%CLAUDE_CLI%" (
    set "CLAUDE_CLI="
    for /f "delims=" %%i in ('where claude.exe 2^>nul') do (
        set "CLAUDE_CLI=%%i"
        goto :found
    )
    for /f "delims=" %%i in ('where claude 2^>nul') do (
        set "CLAUDE_CLI=%%i"
        goto :found
    )
)

:found
echo.
echo ========================================
echo            CLAUDE CODE CLI
echo ========================================
echo.
echo Working Directory:
echo %CD%
echo.

if not defined CLAUDE_CLI (
    echo [LỖI] Không tìm thấy file "claude.exe" trong hệ thống!
    echo Vui lòng kiểm tra lại đường dẫn C:\Users\admin\.local\bin\claude.exe
    echo.
    pause
    exit /b 1
)

echo Claude CLI:
echo %CLAUDE_CLI%
echo Mode: Tự động bỏ qua xác nhận quyền (--dangerously-skip-permissions)
echo.

:: Chạy Claude CLI kèm tự động bỏ qua xác nhận quyền
"%CLAUDE_CLI%" --dangerously-skip-permissions %*

echo.
echo Claude CLI đã kết thúc.
pause

endlocal
