# Nexus Family OS v1.5.2 — Direct Report + Tax Provision

## Home Monthly Report
Home no longer navigates to the Monthly Report page when the top-right report action is clicked.

AI user:
- one click downloads the current month's PDF directly.

Non-AI user:
- the same click opens the AI upgrade/subscribe preview.

The full Monthly Reports screen remains available as the analysis view for eligible plans.

PDF download inside Monthly Reports is also AI-gated.

## Tax provision
Tax Centre now supports two user-controlled provisioning methods:

1. Fixed monthly amount
   Example: ₹50,000 per month.

2. Percentage of recognized income
   Example: 15% of the month's recognized income.

For percentage mode Nexus calculates:
Monthly Tax Provision = Recognized Member Income × User Tax Provision %

For amount mode:
Monthly Tax Provision = User's configured fixed monthly amount.

Family Monthly Report sums the configured provisions of family users for the selected financial year.

## Cash-flow treatment
Tax provision does NOT reduce True Surplus.

Flow:
Income
- Expenses
- Pending Commitments
= True Surplus

Then:
True Surplus
- Liquidity protected
- Tax provision
= Safe to Allocate

Only Safe to Allocate is distributed to goals and investments.

## Not configured
If no Tax Centre provision has been configured, Monthly Report now says:
`Tax reserve: Not configured`

It provides a direct `Set tax provision` action instead of silently showing ₹0.

## Existing database
No reset required.

SQLite migration automatically adds:
- tax_profiles.tax_reserve_mode
- tax_profiles.tax_reserve_percent

## Test
1. Home > top-right Download Report.
2. AI plan: PDF should download directly.
3. FREE/PLUS: AI subscription/upgrade preview should appear.
4. More > Tax Centre.
5. Select Fixed Amount and save e.g. ₹50,000.
6. Monthly Report should protect ₹50,000.
7. Change to Percentage, e.g. 15%.
8. Monthly Report should calculate 15% of recognized income for that user/month.
9. Safe to Allocate should reduce by the provision.
10. True Surplus should remain unchanged.
