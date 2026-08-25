# Nexus Family OS v2.0 — Global Currency + Live Monthly Reporting

## 1. Goals now reflect immediately in Monthly Report
Monthly Report no longer uses only `GoalContribution.saved_this_month` to describe the
monthly goal decision.

It now reads the current month's active money-plan goal allocations and exposes:
- `goal_allocated_this_month`
- `allocated_this_month` for every goal

The Goals section therefore shows:
`Allocated this month`
instead of incorrectly showing `₹0 saved this month` immediately after a plan allocation.

Returning from Goals to Monthly Report triggers `load()` so the revised allocation is
refetched immediately.

## 2. PDF — investment breakup and totals
Monthly PDF now includes an Investments section with:
- each investment head recorded in the selected month
- total invested during the selected month
- total current portfolio value

Example:
- Fixed Deposit — month amount
- Mutual Fund — month amount
- Gold — month amount
- Invested this month — total
- Portfolio current value — total

## 3. PDF — tax monthly and financial-year total
The PDF Tax Provision section shows:
- configured percentage by member
- tax provision generated for that member in the month
- total tax provision this month
- financial-year-to-date tax provision

## 4. Tax simplified
Core Nexus no longer attempts ITR/tax-return preparation.

Tax Centre is now one field:
`Tax provision percentage`

Monthly calculation:
Recognized income × user tax provision % = monthly tax provision.

The provision is deducted before True Surplus.

Legacy tax/ITR database structures are left in place only for compatibility; they are not
part of the current core UI. A market-specific tax/ITR product can be built separately.

## 5. Global family currency
Supported family base currencies:
- INR ₹
- USD $
- GBP £
- EUR €
- AED د.إ

New registrations automatically choose a starting currency from the device/browser
country where recognized:
- India -> INR
- United States -> USD
- United Kingdom -> GBP
- UAE -> AED
- Euro-area countries -> EUR

The selected currency is stored at FAMILY level so all family members share the same
base currency.

Home top-right shows:
`symbol + currency code`

Family admin can change it there.

Important: this is a BASE CURRENCY setting, not an FX converter. Existing numeric values
are not exchange-rate converted when the base-currency setting changes.

PDF download passes the selected currency code to the backend.

## 6. FREE / PLUS / AI badge
The development Plan Simulator has been removed.

`users.subscription_plan` is now the source of truth:
- free
- plus
- ai

Home displays the actual category as a small FREE / PLUS / AI chip.

For migration only, existing pilot users are upgraded to AI so current testing remains
unblocked after the simulator is removed. Newly registered users default to FREE.

## Database migration
No reset required.

Added:
- `families.currency_code`
- `users.subscription_plan`

Existing pilot users -> AI during this migration.
New users -> FREE.

## Test checklist
1. Start backend once so migrations run.
2. Open Goals and change the current-month allocation.
3. Return to Monthly Report.
4. Confirm Goals says the allocated amount, not 0.
5. Download PDF.
6. Confirm Investments section shows month breakup + month total + portfolio total.
7. Confirm Tax section shows current-month provision + FY-to-date provision.
8. Open Tax Provision and save a percentage.
9. Confirm monthly True Surplus changes from the percentage provision.
10. Home: change INR/USD/GBP/EUR/AED and verify symbols change across screens.
11. Confirm Home shows AI for the existing pilot account.
12. Create a new account and confirm its backend subscription category is FREE.
