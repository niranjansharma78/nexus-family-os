# Nexus Family OS v1.5.1 — Goal-wise Allocation Fix

## Why v1.5 approval could fail
The v1.5 suggested allocation mixed protected money with allocatable money:
- liquidity was already subtracted before Safe to Allocate, but was added again in the approval payload
- an Emergency Fund goal could be included both under Emergency Fund and again under total Goals

That could make the approval total larger than Safe to Allocate even though the visible suggestion looked valid.

## Corrected accounting invariant
True Surplus
- Protected Liquidity
- Protected Tax Reserve
= Safe to Allocate

Only these items consume Safe to Allocate:
- Individual Goal Allocations
- Investments

Therefore:

Sum(Individual Goal Allocations) + Investments <= Safe to Allocate

Liquidity and tax reserve are displayed, but never counted a second time.

## Individual goal adjustment
Adjust now shows every active goal separately.

For each goal the user can manually enter an amount. The screen also shows:
- member
- priority
- remaining goal amount

Investment allocation is a separate field.

The dialog continuously shows:
- allocated amount
- unallocated amount
- over-allocation amount

Approval is disabled if the plan exceeds Safe to Allocate.

## Persistence
New table:
- surplus_goal_allocations

This stores the amount approved for each individual goal for each monthly surplus plan.

No database reset required.

## PDF
The monthly PDF now uses the same corrected structure:
- liquidity protected
- tax protected
- goal-wise allocation
- investments
- allocation total
- safe to allocate

## Test
1. Open Monthly Report.
2. Note Safe to Allocate.
3. Press Approve Suggestion — it should save without the old false exceed error.
4. Press Adjust.
5. Change individual goals separately.
6. Confirm Goals + Investments do not exceed Safe to Allocate.
7. Approve.
8. Re-open the month and verify the plan persists.
