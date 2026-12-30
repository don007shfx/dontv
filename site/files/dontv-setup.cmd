@echo off
rem Finds the Fire TVs on your network and sets up the ones you pick.
rem It gets dontv from https://github.com/don007shfx/dontv with Git, into your user folder,
rem and runs setup.ps1 from there. Nothing is run straight from the web.
setlocal
title dontv setup
set "DIR=%USERPROFILE%\dontv"
where git >nul 2>nul
if errorlevel 1 goto nogit
if exist "%DIR%\.git" goto update
echo Downloading dontv to %DIR%
git clone --quiet https://github.com/don007shfx/dontv.git "%DIR%"
if errorlevel 1 goto failed
goto run
:update
git -C "%DIR%" pull --ff-only --quiet
if errorlevel 1 echo Could not update dontv, so this runs the version you have.
:run
if not exist "%DIR%\setup.ps1" goto failed
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%DIR%\setup.ps1"
goto end
:nogit
echo Git for Windows is missing. Install it, then start this again:
echo   winget install --id Git.Git -e
goto end
:failed
echo Could not get dontv into %DIR%. Check the internet connection and that folder.
:end
echo.
pause
