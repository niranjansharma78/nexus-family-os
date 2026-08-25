# Nexus Family OS v2.6 — SMS Transaction Pilot

## Goal
Reduce user effort by detecting likely bank/card debit and credit SMS on Android, while keeping Bank Recon as the authoritative verification layer.

## Plan entitlement
SMS transaction automation is a Nexus PLUS feature.
AI can later add deeper ambiguity resolution, learned patterns and proactive explanations.

## Privacy-first flow
1. User explicitly opens SMS Transaction Capture.
2. Nexus shows a prominent disclosure.
3. Android requests READ_SMS permission.
4. SMS scanning happens locally on the phone.
5. Nexus ignores messages that do not look like financial debit/credit SMS.
6. Raw personal SMS content is not uploaded.
7. Only structured fields are sent:
   - transaction date/time
   - bank/card sender
   - debit or credit
   - amount
   - merchant/counterparty hint
   - account last-4 hint where available
   - transaction/reference hint where available
8. Backend suggests a classification.
9. User reviews/changes if required.
10. Expense and Income confirmations create Nexus records.
11. Bank Recon later matches statement entries to avoid double counting.

## Current classifications
- Expense
- Income
- Transfer
- Loan received
- Loan / EMI payment
- Refund
- Investment
- Ignore

## Android implementation
No third-party SMS plugin was introduced.

`prepare_android.py` adds:
- READ_SMS permission
- runtime permission request
- native SMS inbox query
- local financial SMS filtering
- local field extraction

The previous native file bridge and dependency cleanup remain intact.

## Where to use it
Open:
Accounts & Bank Statements -> SMS icon

Then:
- Scan recent SMS
- review candidates
- confirm classification

## Play Store requirement
Google Play treats SMS access as sensitive. SMS-based money management/budget tracking is an eligible exception, but production release still requires Play review/declaration, a privacy policy, prominent disclosure/consent and data-minimization compliance.

## Test command
Use the D: PUB_CACHE environment already configured.

    cd /d D:\Nexus_Family_OS_v2.6_SMS_Transaction_Pilot\flutter_app
    python prepare_android.py
    flutter clean
    flutter pub get
    flutter run -d RZCW920TGKL --dart-define=API_BASE_URL=http://192.168.0.125:8000

## Suggested pilot test
- Open SMS capture.
- Read disclosure and grant SMS permission.
- Scan 14 days.
- Check whether debit/credit amounts are being extracted correctly.
- Confirm one genuine Expense.
- Confirm one genuine Income if present.
- Classify a transfer/loan/refund if present.
- Confirm Home and Expense History update after an Expense confirmation.
- Later import the bank statement and confirm Bank Recon does not double count the transaction.

This is the capture/classification pilot. The next intelligence layer will learn repeated merchant/description mappings so Nexus can move high-confidence recurring patterns toward one-tap or automatic classification.
