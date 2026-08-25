# Nexus Family OS v2.2 — Mobile/Admin Foundation

## What changed

### Bank reconciliation: Loan Received
Credit transactions now have a dedicated Loan action.

Loan Received:
- can attach to an existing loan, or
- create a new loan from the bank credit
- increases outstanding loan principal
- does NOT create Income
- does NOT increase recognized income
- therefore does NOT inflate tax provision or True Surplus
- supports applying the classification to similar credits

Reconciliation summary now separately counts Loans.

### Nexus Admin Console foundation
Added a separate `admin_console` web interface for internal support.

Initial capabilities:
- total users/families
- Free/Plus/AI counts
- statement-import issue count
- user lookup by name/email
- Family ID/name
- plan
- role
- currency
- last statement import status

Privacy rule:
the support console does not expose household transaction descriptions or financial
amounts in this initial operational view.

For this local foundation it is protected by the server environment variable
`NEXUS_ADMIN_KEY`. Production must replace this bootstrap mechanism with staff login,
staff roles and full admin audit logs.

### Mobile direction
The existing Flutter application remains the single customer codebase for Android,
web and later iOS. v2.2 freezes the backend behaviors needed before the Android release
candidate is packaged.

The next release stage is:
- mobile authentication UI/provider integration
- cloud API endpoint configuration
- Android permissions/file handling
- device testing
- Android APK/AAB release candidate

External Google/Apple/mobile-OTP authentication and live store billing require the
production provider/store credentials and are therefore not faked in this local build.
