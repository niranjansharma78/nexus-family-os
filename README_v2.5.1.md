# Nexus Family OS v2.5.1 — Live Refresh + Family Fix

Focused patch from Samsung review.

## Expense live refresh
- Added a lightweight Nexus refresh bus.
- Saving/editing an expense emits an expense-changed event.
- Home dashboard listens and reloads immediately.
- Expense History listens and reloads immediately.
- No manual refresh should be required after returning from Add Expense.

## Family invitations
- Family Members now shows only actual pending/created/sent invitations.
- Accepted invitations are no longer shown under "pending invitations".
- Legacy invitation role `adult` is normalized to `member` in the UI.
- Family invitation updates trigger a family refresh.

## Mobile Profile / Family
- Removed the desktop graphical family tree from the phone profile page.
- Mobile now shows a compact Family summary with name + relationship.
- `Manage family` opens the full Family Members screen.
- Desktop still retains the graphical family tree.

## Splash build fix
- `prepare_android.py` now permanently generates valid Android splash XML using a shape/solid color.
- This incorporates the manual AAPT fix from v2.5.

## Run
Use the D: PUB_CACHE environment already configured.

    cd /d D:\Nexus_Family_OS_v2.5.1_LiveRefresh_FamilyFix\flutter_app
    python prepare_android.py
    flutter clean
    flutter pub get
    flutter run -d RZCW920TGKL --dart-define=API_BASE_URL=http://192.168.0.125:8000
