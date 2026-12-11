@echo off
title PT API
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0server\pt-api.ps1" %*
pause
