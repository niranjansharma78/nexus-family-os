# Nexus Family OS v1.5 — Income, Tax & Personal Home

Built on v1.4.

## Corrected monthly cash-flow architecture
True surplus is now:

Recognized Income
- Actual Expenses
- Pending Commitments
= True Surplus

Goals are NOT deducted as compulsory expenses.

From True Surplus Nexus then protects:
- Liquidity buffer
- Tax reserve entered in Tax Centre

The remaining amount is Safe to Allocate.

Nexus then proposes how Safe to Allocate can be divided across:
- individual family goals
- investments

Goal allocation considers:
- priority
- target date / urgency
- monthly saving requirement
- remaining goal amount

The Monthly Report now shows goal-wise suggested allocations.

## Home
- Personalized greeting: Good morning / afternoon / evening / night + member name.
- Time-aware soothing icon/background.
- Context message based on safe surplus or pending commitments.
- Monthly Report button is directly in the Home top bar for one-click access.
- More > Monthly Reports remains as a secondary route.

## Income Reconciliation
Cash Flow now links to Income Reconciliation.

The reconciliation summary separates:
- recognized income
- bank credits
- bank credits matched to existing manual income
- income created from bank credits
- excluded transfers/ignored credits
- unmatched bank credits

For an unmatched bank credit:
`Match existing` searches manual income within ±7 days and approximately the same amount.

Matching confirms the existing income rather than creating a second income entry.

Existing statement actions for:
- Add as income
- Transfer
- Ignore
remain unchanged.

## Tax Centre foundation
More > Tax Centre

Tracks:
- financial year
- recorded income by type
- tax regime
- TDS paid
- advance tax paid
- self-assessment tax paid
- tax reserve
- tax notes

The tax reserve is protected before Nexus calculates Safe to Allocate.

Important:
This build deliberately does NOT auto-calculate Indian tax liability yet. Slabs, deductions, surcharge, cess, capital gains and regime rules need a versioned tax-rule engine before automatic tax estimates should be trusted.

## Database
No reset required.

New table:
- tax_profiles

## Existing modules retained
- bank statement import/reconciliation
- multiple accounts
- budgets
- recurring commitments
- cards/loans
- goals and goal contributions
- monthly PDF report
- surplus allocation approval
- investments
- family profiles/tree
- intelligence

## Suggested test
1. Login and verify personalized Home greeting.
2. Click Monthly Report directly from Home.
3. Verify True Surplus = Income - Expenses - Pending Commitments.
4. Verify goals no longer make True Surplus zero.
5. Check Keep Liquid, goal-wise allocations and Investments.
6. Open Cash Flow > Income Reconciliation.
7. Import/use a bank credit matching an existing manual income and choose Match existing.
8. Verify recognized income does not double.
9. Open More > Tax Centre.
10. Enter TDS/tax reserve.
11. Return to Monthly Report and verify tax reserve reduces Safe to Allocate, not True Surplus.
