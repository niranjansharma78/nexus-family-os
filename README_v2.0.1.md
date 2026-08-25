# Nexus Family OS v2.0.1 — Backend Load Fix

## Fixed
v2.0 accidentally inserted the live goal-allocation calculation into
`income_reconciliation_summary()` instead of `monthly_financial_summary_data()`.

That caused two problems:
- Income reconciliation referenced undefined `plan` / `goal_rows`.
- Monthly financial summary returned `goal_allocated_this_month` without defining it.

v2.0.1 moves the logic to the correct function.

## Result
`/monthly-financial-summary` can now return:
- goal allocations for the current month
- investment monthly/portfolio totals
- tax monthly/FY totals
- safe-to-allocate calculations

without the undefined goal-allocation variable.

No database reset required.
