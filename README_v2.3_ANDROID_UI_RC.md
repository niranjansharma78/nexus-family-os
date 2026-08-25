# Nexus Family OS v2.3 — Android UI Release Candidate

## Purpose
This build moves the customer experience from the Chrome pilot toward the real Android app.

## UI changes
- New branded Nexus splash screen
- Session-aware splash: valid saved login goes directly to Home
- Premium mobile login layout
- Mobile OTP / Google / Apple entry points visually prepared
- Existing email/password remains functional for the current pilot backend
- Cleaner Nexus Home app bar on phones
- Currency, plan and profile remain visible without desktop clutter
- Desktop-only scroll/refresh/logout controls are hidden on narrow screens
- Compact Home feature shortcuts
- Cleaner card borders and spacing
- Polished Material 3 bottom navigation
- Pull-to-refresh remains available on Home

The social/mobile auth buttons are UI foundation only until the production authentication
provider is connected. They deliberately do not create fake identities.

## Android build
This package does not include generated Flutter Android platform files because the source
pilot did not yet contain an `android/` folder.

On the Windows development PC:

1. Install/confirm Flutter and Android Studio.
2. Open `flutter_app`.
3. Run:
   `build_android_pilot.bat`
4. Enter the backend PC's LAN IP when asked.
5. The script creates the Android platform project if needed and builds:
   `build\app\outputs\flutter-apk\app-debug.apk`

For a real phone, the backend must be reachable from the phone over the same Wi-Fi/LAN.

## Important
The current environment used to prepare this source package does not contain the Flutter
SDK, so the APK itself could not be compiled here. Dart structure and backend Python syntax
were validated, and the Windows build helper is included for the machine that has Flutter.

## Next after first phone run
Test only:
- Splash/login
- Home layout and bottom navigation
- Add expense
- Bank statement file picker/import
- Bank Recon Loan classification
- Goals and Investments
- Monthly/Expense PDF handling
- Plans page
- More/Profile

Then we fix phone-specific issues before connecting live cloud authentication and store billing.
