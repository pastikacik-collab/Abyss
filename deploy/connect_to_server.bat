@echo off
setlocal
set /p "SERVER_ADDRESS=Enter the game server IP address or hostname: "
if not defined SERVER_ADDRESS (
	 echo No server address entered.
	 exit /b 1
)
"%~dp0gameska.exe" -- --join=%SERVER_ADDRESS% --port=2456
