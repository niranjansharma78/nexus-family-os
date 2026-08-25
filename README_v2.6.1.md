# Nexus Family OS v2.6.1 — SMS Review + Existing Match

Focused fixes from first real Xiaomi SMS pilot.

- Review dialog now exposes all classifications directly:
  Expense, Income, Transfer, Loan received, Loan/EMI, Refund, Investment, Ignore.
- Added a Matched view.
- During SMS import Nexus now searches existing personal Expense/Income records for the same amount within +/- 1 day.
- Existing matches are linked instead of creating another transaction.
- Matched items can still be checked and corrected.
- This is the first conservative matching rule. Merchant/reference learning comes next.
- Business transactions can be marked Ignore now. Next account-learning pass can remember account-last-4 / sender patterns so known business accounts are excluded automatically.
