# Nexus Family OS v2.5 — Mobile UX Release Candidate

This build is a mobile-product refinement, not a feature expansion.

## Home
- Replaced large phone KPI cards with a compact 2 x 2 money snapshot:
  Today / This month / Budget used / Safe to allocate
- Compressed "This month" analytics into a 2 x 2 summary plus a shorter chart
- Family spending on Home is now a compact three-member status list
- Mobile Intelligence shows only the top 2 alerts with View all
- Replaced four heavy Home child widgets with lightweight 2 x 2 navigation tiles on phones
  to reduce rendering/network work during scrolling
- Desktop/tablet dashboard remains richer

## Family Members
- Added a prominent Invite button for Family Admin
- Added role choice: Member / Viewer / Family Admin
- Pending invitations are visible in an expandable section with invite code
- Existing family profiles with no login show a labelled Invite action rather than icon-only UI
- Corrected default invite role from the invalid `adult` value to `member`

## Profile & Family
- The graphical family tree is collapsed by default on mobile
- Tap to view/pan the tree, instead of forcing the desktop tree into the main profile screen

## Splash
- `prepare_android.py` now installs a branded native Android launch screen
- Android 12+ native splash uses Nexus blue and Nexus mark
- Dart Nexus splash remains visible for about 1.55 seconds for a branded transition
- Cold-launch testing is required; hot restart/hot reload may bypass native splash perception

## Dependency architecture
Retains v2.4.1 dependency cleanup:
- no file_picker
- no file_saver
- Nexus native Android file bridge for statement selection and PDF saving

## Important: build from this fresh folder
Use the D: PUB_CACHE setup already established.

From flutter_app:

    python prepare_android.py
    flutter clean
    flutter pub get
    flutter run -d RZCW920TGKL --dart-define=API_BASE_URL=http://192.168.0.125:8000

For splash testing, fully stop/close the app on the phone and relaunch it. Hot reload is not a splash test.
