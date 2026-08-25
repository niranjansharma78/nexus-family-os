# Nexus Family OS v2.4 — Mobile Responsive + Premium Home

This build is a dedicated phone-layout correction after the first Android APK review.

## Premium splash
- richer Nexus orbit mark using built-in vector icons
- blue gradient identity
- Family OS positioning
- tagline: "Your family. One financial view."
- session-aware transition remains intact

## Home
- mobile greeting hero rebuilt as a full-width vertical card
- full user name gets proper width
- financial insight sits below the greeting rather than beside it
- month-change badge moves to its own row
- PDF removed from the crowded mobile top bar
- compact top currency / plan / avatar retained
- desktop behavior remains available on wide screens

## Goals
- summary changed to true 2x2 mobile grid
- target/saved/monthly-need values no longer stack down one narrow column
- monthly goal allocation rows become vertical on small screens
- balance moves below the heading where needed

## Monthly Report
- four executive numbers now render as a 2x2 grid on phones

## Budget
- recommendation amount no longer competes horizontally with Approved
- Approved moves below on mobile
- Approve / Adjust actions stack vertically on narrow phones

## Bank Recon
- account selector is full-width on phones
- Upload Statement becomes full-width below it
- desktop up/down controls hidden on phones

## Family Members / Profile
- member cards no longer use a compressed ListTile trailing area
- names/details receive flexible width
- member actions move to a wrapped action row
- family tree becomes horizontally pannable on phone

## Cards / Loans
- credit card and loan cards rebuilt for vertical mobile composition
- key figures use compact pills instead of long colliding rows
- edit/delete actions move to the bottom
- outstanding values remain readable

## Expense History
- filters reorganized for phone width
- Member + Category share one row
- Payment mode gets full width
- dates share one row
- long bank narration is limited to two lines
- edit/delete actions no longer compete with the amount
- desktop page-up/page-down controls hidden on phones

## Build
Use the same Android process as v2.3.2.

From `flutter_app`:

flutter clean
flutter pub get
flutter build apk --debug --dart-define=API_BASE_URL=http://YOUR_BACKEND_IP:8000

Or run directly on the connected Samsung:

flutter run -d RZCW920TGKL --dart-define=API_BASE_URL=http://YOUR_BACKEND_IP:8000
