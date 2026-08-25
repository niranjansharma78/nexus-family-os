# Nexus Family OS v1.9 — Simple Allocation Flow

## Principle
The monthly report decides how much surplus exists.
The Goals page decides which goals receive goal money.
The Investments page decides where the remaining investment money goes.

No repeated deploy workflow is required for normal monthly use.

## Goals
Goals keeps the existing family-goal summary and goal cards.

A new compact monthly allocation panel shows:
- Fund available for goals
- One amount field per goal
- Total allocated
- Balance
- One Save allocation button

This updates the same monthly money plan.

## Investments
Monthly investment allocation is now completed on one page.

The top card shows:
- Available to invest
- Allocated now
- Balance

There are four simple rows:
- Investment head dropdown
- Amount field

Default heads prefer the family's existing portfolio mix and otherwise use:
- Fixed Deposit
- Mutual Fund
- Gold
- Other

The user can change any row to Stock, SIP, PPF/EPF, Bond, Crypto, Real Estate, etc.

One `Save investments` action records all rows together and updates the monthly money plan.

Detailed broker/folio/maturity screens are no longer required for monthly allocation.

The existing portfolio is still available below in a single collapsed Current Portfolio section.

## Monthly Report
The Money Plan card now acts as a navigation/control point:
- Goals
- Investments
- Balance

Buttons go directly to:
- Allocate/Review Goals
- Allocate/Review Investments

The previous Edit Plan allocation dialog is no longer part of the normal user flow.

## Accounting
Available before money plan
- Goal allocation
- Investment allocation
= Balance / unallocated

Goals and Investments edit the same monthly plan, so values stay synchronized.

## Existing data
No database reset required.
Existing investments and historical plans remain available.
