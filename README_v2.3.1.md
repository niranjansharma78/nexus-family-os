# Nexus Family OS v2.3.1 — Windows Flutter Build Helper Fix

The previous `prepare_android.py` called `flutter` directly through Python subprocess.
On Windows Flutter is normally a batch script (`flutter.bat`), which caused:

`FileNotFoundError: [WinError 2]`

even though the preceding batch-file `where flutter` check succeeded.

v2.3.1 explicitly locates Flutter and invokes it through `cmd /c` on Windows.

## Run

1. Extract the package.
2. Open `flutter_app`.
3. Double-click:
   `build_android_pilot.bat`
4. Enter the backend PC LAN IP when requested.

The helper will:
- create Android/Web platform folders if missing,
- run `flutter pub get`,
- show connected devices,
- build a debug APK using the entered backend address.

Expected APK:
`flutter_app\build\app\outputs\flutter-apk\app-debug.apk`

No application/database reset is required.
