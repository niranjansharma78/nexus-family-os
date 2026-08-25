# Nexus Family OS v2.1 — Plans + Expense Analysis

## Navigation cleanup
Removed from More because these already have direct Home/bottom-navigation access:
- Expense History
- Budgets
- Investments
- Goals
- Tax Centre
- Accounts & Bank Statement Reconciliation

The separate Cash Flow navigation is also removed.

Cash-flow drilldowns now open Monthly Report because Monthly Report already contains:
- Income
- Expenses
- commitments
- tax provision
- True Surplus
- liquidity
- goals/investments allocation

The old CashFlowPage class is retained internally for compatibility but is no longer part
of the user navigation.

More now focuses on:
- Family Members
- Profile & Family Tree
- Cards, Loans & Bills
- Plans & Subscription
- Monthly Reports
- Logout

## Expense Analysis
Expense History now has an analytics icon in the app bar.

Expense Analysis includes:
- monthly total
- transaction count
- daily average
- previous-month comparison
- top category
- expense by category
- expense by family member
- expense by payment mode

A downloadable PDF contains the same analysis.

Expense Analysis and its PDF are positioned as Nexus Plus features.

## Plans
Home FREE / PLUS / AI badge now opens the Plans page directly.

Indian launch pricing:
- Free: always free
- Plus: ₹149/month or ₹999/year
- AI: ₹249/month or ₹1,499/year

Supported launch-market display pricing:

USD
- Plus: $2.99/month or $19.99/year
- AI: $4.99/month or $29.99/year

GBP
- Plus: £2.49/month or £16.99/year
- AI: £3.99/month or £24.99/year

EUR
- Plus: €2.99/month or €19.99/year
- AI: €4.99/month or €29.99/year

AED
- Plus: AED 9.99/month or AED 69.99/year
- AI: AED 17.99/month or AED 109.99/year

The Plans screen switches pricing according to the family's selected base currency.

## Plan feature positioning
Free
- Manual expense tracking
- Expense history/filtering
- Family overview
- recurring bills/basic commitments

Plus
- Everything in Free
- Budgets
- Goals
- Bank statement reconciliation
- Investments
- Expense analysis + PDF
- Monthly financial analysis

AI
- Everything in Plus
- Nexus financial intelligence
- AI alerts/recommendations
- one-click monthly PDF report
- tax provision guidance
- surplus allocation guidance
- future Nexus AI ecosystem features

## Billing
The subscription UI is now ready, but v2.1 deliberately does NOT create a fake charge.
The Subscribe action shows the selected plan/price and marks the integration point for
App Store / Play Store / web payment-gateway billing.

Actual commercial billing should be connected as a dedicated next stage.
