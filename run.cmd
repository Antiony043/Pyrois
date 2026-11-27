@echo off
setlocal
pushd "%~dp0"
set /p "PYROIS_ZIG_VERSION="<".zigversion"
set "PYROIS_ZIG=%ZIG_EXE%"
if not defined PYROIS_ZIG if exist "%LOCALAPPDATA%\zvm\versions\%PYROIS_ZIG_VERSION%\zig.exe" set "PYROIS_ZIG=%LOCALAPPDATA%\zvm\versions\%PYROIS_ZIG_VERSION%\zig.exe"
if not defined PYROIS_ZIG set "PYROIS_ZIG=zig"
"%PYROIS_ZIG%" build run --prefix dist -Doptimize=ReleaseFast %*
set "PYROIS_EXIT_CODE=%ERRORLEVEL%"
if not "%PYROIS_EXIT_CODE%"=="0" (
    echo Build or startup failed. See the output above.
    pause
)
popd
exit /b %PYROIS_EXIT_CODE%
