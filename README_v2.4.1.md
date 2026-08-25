# Nexus Family OS v2.4.1 — Dependency Cleanup

This release removes the two Flutter plugins that were causing/relying on unstable Android Kotlin plugin behavior:

- file_picker
- file_saver

## What replaces them

Nexus now uses its own very small file bridge.

### Android
`prepare_android.py` writes a native `MainActivity.kt` integration using Android's standard system document APIs:

- ACTION_OPEN_DOCUMENT for CSV/TXT/XLS/XLSX/PDF statement selection
- ACTION_CREATE_DOCUMENT for saving PDF reports

This means no `android_file_picker` plugin is compiled and the previous C:\ Pub Cache vs D:\ project Kotlin incremental-cache crash is removed from this dependency path.

The Android picker uses the system file chooser and does not require broad storage permission.

### Web
A lightweight browser implementation remains available through a conditional Dart file bridge:
- browser file input for statement selection
- browser Blob download for PDF reports

## Existing functionality retained

- Bank Statement import
- CSV
- TXT
- XLS
- XLSX
- PDF selection
- Monthly PDF download/save
- Expense Analysis PDF download/save
- current v2.4 responsive mobile UI
- premium Nexus splash and Home redesign

## Build — use a fresh folder

From `flutter_app`:

    python prepare_android.py
    flutter clean
    flutter pub get
    flutter build apk --debug --dart-define=API_BASE_URL=http://YOUR_BACKEND_IP:8000

Do NOT run `flutter pub upgrade --major-versions`.

For the current test network:

    flutter build apk --debug --dart-define=API_BASE_URL=http://192.168.0.125:8000

The package intentionally contains no stale pubspec.lock from the plugin-based build.
