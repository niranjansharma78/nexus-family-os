# Nexus Family OS v2.7 — Product Release Candidate

v2.7 is the feature/design freeze before production infrastructure work.

## 1. Brand + mobile identity
- New Nexus Family OS in-app brand mark
- Blue / indigo / purple identity with cyan family/home accent
- Native Android splash upgraded to the new N mark
- Android adaptive launcher icon prepared by `prepare_android.py`
- Login / app header branding updated

## 2. First-install Setup Wizard
Runs after the first successful login on a fresh installation:
1. Welcome to Family OS
2. Currency
3. Family
4. Financial accounts
5. SMS automation
6. Ready

The wizard is skippable and can be reopened from:
More -> Setup & preferences

## 3. Time-aware mobile Home
The Home hero changes automatically by local time:
- Morning
- Afternoon
- Evening
- Night

It changes greeting, gradient, sun/moon/twilight treatment and the visual scene.
The hero keeps safe-to-allocate / protected-commitment information prominent without using a large web-style dashboard block.

## 4. Reusable Nexus Transaction Intelligence
Created:
`backend/app/transaction_intelligence.py`

This module is not Family-OS-specific and is intended for reuse in Core Nexus and other Nexus products.

It owns reusable logic for:
- transaction text normalization
- basic debit/credit classification
- personal/business/own-transfer account rules
- merchant learning rules
- opposite debit/credit transfer-pair search

Family OS consumes it through APIs rather than owning the intelligence logic.

## 5. Account identity
SMS review now displays:
- bank/sender
- account last 4 where extractable
- date/time
- amount
- classification/confidence

Account last-4 can be labelled:
- Personal
- Business
- Own transfer account

Business account rules automatically produce Ignore candidates.
Own transfer accounts produce Transfer candidates.

## 6. Re-analyse existing SMS
No new bank SMS is required to test intelligence upgrades.

SMS Transaction Capture now provides:
`Re-analyse`

Existing candidates are re-run through current account and merchant learning rules.

## 7. Learning
Explicit classification confirmations teach merchant rules.

A normal Personal account does NOT learn a blanket expense/income rule because the same account can contain both debits and credits.

After a merchant mapping is repeatedly confirmed (3+ confirmations), high-confidence learned Expense/Income patterns can auto-map.

Business and own-transfer rules remain account-level because they describe account purpose rather than transaction type.

## 8. SMS protections retained
v2.7 includes all v2.6.2 fixes:
- owner-account debit/credit direction parsing
- beneficiary "credited" wording no longer automatically means user income
- opposite +amount / -amount transfer-pair detection
- existing Expense/Income matching
- full Review classifications
- no third-party SMS/file-picker plugin dependency

## 9. Product freeze
Do not add new major consumer modules after v2.7 unless testing finds a genuine gap.

Next:
- v2.8 = cloud/auth/billing/admin/production infrastructure
- v2.9 = Play Store compliance/testing/release

## Build / run

Use the D: PUB_CACHE/JDK environment already configured.

    cd /d D:\Nexus_Family_OS_v2.7_Product_RC\flutter_app
    python prepare_android.py
    flutter clean
    flutter pub get
    flutter run -d <DEVICE_ID> --dart-define=API_BASE_URL=http://192.168.0.125:8000

Do not run `flutter pub upgrade --major-versions`.

## Important first-install test
To see the setup wizard as a truly new installation, uninstall the existing Nexus app from a test phone before running v2.7, or clear app data. The wizard's completion flag is stored locally.

## v2.7 acceptance
Test on both Xiaomi and Samsung:
- cold-launch native splash
- setup wizard
- time-aware Home
- Home scrolling
- expense live refresh
- Family Members + invite
- SMS Scan
- account last-4 display
- Personal/Business/Own-transfer account labels
- Re-analyse existing SMS
- transfer-pair handling
- repeated merchant learning
- bank reconciliation
- Budget/Goals/Investments
- Monthly Report
- no Flutter overflow warnings
