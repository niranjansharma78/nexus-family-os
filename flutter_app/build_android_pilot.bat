@echo off
setlocal
cd /d %~dp0

where flutter >nul 2>nul
if errorlevel 1 (
  where flutter.bat >nul 2>nul
  if errorlevel 1 (
    echo Flutter is not in PATH.
    echo Open Command Prompt and confirm: flutter --version
    echo Then run this file from that same environment.
    pause
    exit /b 1
  )
)

echo Preparing Android project...
python prepare_android.py
if errorlevel 1 (
  echo.
  echo Android preparation failed.
  pause
  exit /b 1
)

echo.
flutter devices
echo.
set /p APIIP=Enter backend PC LAN IP ^(example 192.168.0.113^):
if "%APIIP%"=="" (
  echo Backend IP is required for physical-phone testing.
  pause
  exit /b 1
)

echo.
echo Building Android pilot...
call flutter build apk --debug --dart-define=API_BASE_URL=http://%APIIP%:8000
if errorlevel 1 (
  echo.
  echo APK build failed.
  pause
  exit /b 1
)

echo.
echo =====================================================
echo APK READY
echo %cd%\build\app\outputs\flutter-apk\app-debug.apk
echo =====================================================
pause
