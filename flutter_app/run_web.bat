@echo off
cd /d %~dp0
if not exist web\index.html (
  flutter create . --platforms=web
)
flutter pub get
flutter run -d chrome
pause
