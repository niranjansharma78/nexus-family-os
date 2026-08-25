# Nexus Family OS v2.3.2 — Flutter 3.44 Plugin Compatibility

This build updates Nexus source code for the dependency APIs installed after
`flutter pub upgrade --major-versions`.

## Fixed

### file_picker 12
file_picker v12 changed to a federated API:
- `FilePicker.platform.pickFiles()` -> `FilePicker.pickFiles()`
- pickFiles directly returns `List<PlatformFile>`
- `PlatformFile.bytes` -> `await file.readAsBytes()`

Nexus statement upload and multipart upload now use the v12 API.

### fl_chart 1.x
`tooltipRoundedRadius` was removed.
Nexus now uses:
`tooltipBorderRadius: BorderRadius.circular(7)`

## Dependency targets
- file_picker: ^12.0.0
- fl_chart: ^1.2.0

The file_saver Built-in Kotlin message is currently a warning from that plugin and does
not by itself prevent this build.

## Build from CMD

From flutter_app:

flutter clean
flutter pub get
flutter build apk --debug --dart-define=API_BASE_URL=http://YOUR_BACKEND_IP:8000

For direct phone testing:

flutter run -d RZCW920TGKL --dart-define=API_BASE_URL=http://YOUR_BACKEND_IP:8000
