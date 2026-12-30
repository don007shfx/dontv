@echo off
rem Finds the Fire TVs on your network and sets up the ones you pick.
rem It downloads dontv from https://github.com/don007shfx/dontv and runs its setup.ps1.
title dontv setup
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "[Net.ServicePointManager]::SecurityProtocol = 'Tls12'; irm https://raw.githubusercontent.com/don007shfx/dontv/main/setup.ps1 | iex"
echo.
pause
