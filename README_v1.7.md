# Nexus Family OS v1.7 — Report Execution Sync + Home Shortcuts

## Fixed: deployed money was not reducing the monthly report
The monthly report previously recalculated Safe to Allocate from income, expenses, commitments, tax and liquidity, but did not subtract investment transactions already executed from an approved monthly surplus plan.

v1.7 now uses:

Remaining Safe to Allocate = Safe Before Deployment - Executed Goal Allocations - Executed Investments

Therefore an executed investment cannot be suggested or allocated a second time.

The monthly report now separately displays:
- Safe before deployment
- Goals already deployed
- Investments already deployed
- Remaining safe to allocate
- New goal suggestion from the remaining balance
- New investment suggestion from the remaining balance

The downloadable PDF uses the same logic.

## Home shortcuts
Five compact premium shortcuts are now shown at the top-right area of Home:
- Goals — PLUS
- Tax — AI
- Bank Recon — PLUS
- Budget — PLUS
- Invest — PLUS

On narrow/mobile layouts the same shortcuts wrap immediately below the welcome panel.

FREE users can see the features but opening them shows the appropriate Nexus Plus or Nexus AI subscription screen.

The More page is also gated consistently for Budget, Investments and Tax Centre so the premium restriction cannot be bypassed there.

## Test
1. Approve/adjust a monthly surplus plan.
2. Open Investments and deploy an amount from that plan.
3. Return to Monthly Financial Report and refresh/reopen it.
4. Confirm `Investments deployed` shows the executed amount.
5. Confirm `Balance safe to allocate` is reduced by the same amount.
6. Confirm suggested goal/investment allocations use only the remaining balance.
7. Download PDF and confirm the same executed/remaining figures.
8. Set Plan Simulator to FREE and test all five Home shortcuts.
