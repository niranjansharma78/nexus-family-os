# Nexus Family OS v1.8 — Simplified Money Flow

v1.8 reduces the monthly planning workflow to one decision.

## One monthly money plan
Nexus calculates the surplus and recommends one split between Goals and Investments.
The user chooses `Use this plan` or `Adjust`.

Editing the plan updates the same monthly plan instead of creating another duplicate plan.

Once approved, the money is treated as reserved immediately. Recording an investment later only records where the investment money actually went; it does not allocate the same money a second time.

## Monthly calculation
Income
- Expenses
- Pending commitments
- Tax provision
= True Surplus

True Surplus
- Liquidity protection
= Available before money plan

Available before money plan
- Goal allocation
- Investment allocation
= Still unallocated

## Investments
The main screen is reduced to:
- Current value
- Gain/loss
- Monthly SIP
- collapsed Portfolio details
- one current-month investment task, only when investment money is still waiting to be recorded

The investment task shows:
Planned / Invested / Balance to record

Historical adjusted plans and individual goal allocation rows no longer crowd the Investments screen.

Goal allocations remain with the Goals workflow. Goal funds can later be invested without making the monthly surplus user repeat the allocation process.

## Monthly Report
The screen is now an executive report:
- Income
- Spent + committed
- True surplus
- Free after plan
- one Money Plan card

Detailed arithmetic is hidden under `How this month is calculated`.
Spending and Goals are collapsible.

The PDF uses the same simplified structure.

## Existing data
No database reset is required.
Older duplicate plan rows are left intact for history, but only the latest authoritative monthly plan is used.
