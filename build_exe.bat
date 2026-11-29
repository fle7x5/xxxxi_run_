@echo off
REM Needs Godot 4.3+ and its Export Templates installed. Put godot.exe in PATH (or edit GODOT below).
set GODOT=godot
if not exist build\windows mkdir build\windows
%GODOT% --headless --export-release "Windows Desktop" build\windows\RunSpeed.exe
echo Done: build\windows\RunSpeed.exe
pause
