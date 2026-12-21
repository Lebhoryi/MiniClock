@echo off
setlocal
cd /d "%~dp0"
if not exist build mkdir build
if not exist dist mkdir dist
set "ZIG_GLOBAL_CACHE_DIR=%CD%\build\cache"
set "compiler=zig"
where zig >nul 2>nul || set "compiler=C:\Users\12813\AppData\Local\Programs\Python\Python314\Lib\site-packages\ziglang\zig.exe"
>build\clock.rc echo 1 24 "MiniClock.manifest"
if exist assets\MiniClock.ico >>build\clock.rc echo 1 ICON "assets/MiniClock.ico"
call "%compiler%" rc /fo build/clock.res build/clock.rc || exit /b 1
call "%compiler%" cc -target x86_64-windows-gnu -std=c11 -Wall -Wextra -Os -ffunction-sections -fdata-sections -s -Wl,--gc-sections -Wl,--subsystem,windows src/main.c build/clock.res -luser32 -lgdi32 -lshell32 -ladvapi32 -o dist/MiniClock.exe || exit /b 1
for %%F in (dist\MiniClock.exe) do echo %%F %%~zF bytes
