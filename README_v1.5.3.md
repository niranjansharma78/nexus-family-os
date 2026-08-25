# Nexus Family OS v1.5.3 — Tax Surplus + Budget Control

## Cash-flow correction
Tax provision is now deducted BEFORE True Surplus:

Recognized Income
- Actual Expenses
- Pending Commitments
= Pre-tax Surplus

Pre-tax Surplus
- Configured Tax Provision
= True Surplus

True Surplus
- Liquidity Buffer
= Safe to Allocate

Goals and Investments then compete only for Safe to Allocate.

This fixes the previous presentation where tax provision was protected only after True Surplus.

## Home PDF action
The Home action now uses a clear PDF icon:
- AI: one-click PDF download
- non-AI: opens AI upgrade/subscribe preview

## Budget Watch → Budget Control
The Home card now has a concrete purpose:
- shows budget remaining / amount over budget
- current budget usage %
- forecast month-end spending
- highlights categories at 80%+ of their budget
- gives one short recommended action
- tapping the card opens Budgets

The aim is early intervention, not just reporting what has already happened.

## Tax / ITR foundation
Tax Centre now also captures:
- taxpayer profile: Salary / Business / Salary + Business
- deductions
- tax-related investments
- eligible expenses
- optional tax section/reference
- amount and date

New backend endpoint:
- `/itr-readiness`

It assembles:
- income by type
- taxpayer type
- tax already paid
- tax provision
- deductions/investments/eligible expenses

This is the data foundation for a future ready-to-fill ITR workflow.

Important: v1.5.3 does NOT pretend to generate a legally ready ITR yet. Before that, Nexus needs a versioned India tax engine for the selected financial year, deductions/limits, capital-gains treatment, business schedules and the correct ITR form schema.

## Database
No reset required.
New table:
- tax_deduction_records

Existing TaxProfile gains:
- taxpayer_type

## Suggested test
1. Configure a fixed/percentage Tax Provision.
2. Open Monthly Report.
3. Verify tax reduces True Surplus.
4. Verify liquidity then reduces True Surplus to Safe to Allocate.
5. Check Home PDF icon.
6. Review Budget Control forecast and recommendation.
7. Open Tax Centre and set Salary / Business profile.
8. Add deduction and investment records.
