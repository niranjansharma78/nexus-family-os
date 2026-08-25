# Nexus Family OS v1.6 — Investments + Goal Linking

## Why approved allocations were not appearing in Investments
Earlier builds stored surplus allocation as a monthly PLAN only. The Investments module
showed only ACTUAL holdings, so an approved investment amount appeared to vanish.

v1.6 makes this distinction visible.

### Planned deployment
Approved surplus allocations now appear immediately under:
Investments > Planned deployment

Two kinds can appear:
- General investment allocation
- Goal-specific allocation

They remain `planned` until the user records where the money was actually invested.

## Deploying an allocation
Press `Deploy` and select the actual holding.

Nexus records:
- amount
- date
- investment
- surplus plan
- goal, when applicable

The selected investment's invested amount/current value is increased.

For a goal-specific allocation Nexus also:
- records an actual Goal Contribution
- links the investment to that goal
- keeps the investment economically earmarked to the goal

Therefore the same money is not treated as disposable just because it is invested.

## Detailed Investments
Investment records now support:
- investment/asset type
- scheme/asset name
- AMC/bank/broker/institution
- invested amount
- current value
- gain/loss and %
- units/quantity
- lump sum vs SIP
- monthly SIP
- risk level: low / medium / high
- investment date
- maturity/target exit date
- folio/account/broker reference
- notes
- goal links
- transaction history

Current market/value figures can be updated independently.

## Portfolio analytics
Investments now shows:
- total invested
- current value
- gain/loss
- monthly SIP commitment
- goal-earmarked principal
- asset mix
- risk mix
- planned allocation still awaiting deployment

## Goal-linked investments
The goal-linked section shows:
- invested principal earmarked to goal
- estimated current investment value
- gain/loss
- remaining months
- number of linked investments

## Goal glide path
Nexus now gives a horizon status:
- >36 months: Growth window
- 13–36 months: Balanced window
- 4–12 months: Start de-risking
- <=3 months: Keep liquid

This is a planning signal, not an automatic trade.

Nexus flags:
- high-risk goal investments within 12 months
- medium/high-risk goal investments within 3 months

The aim is to avoid leaving money needed shortly exposed to unnecessary market volatility.

## Accounting rule
An approved allocation is not an investment transaction.

Plan approval:
`planned`

Actual deployment:
`executed investment`

For goal-specific deployment:
`executed investment + goal contribution + goal-investment link`

Investment gains/losses affect the goal's investment value but are not counted as new
monthly income or new savings.

## Database
No reset required.

New tables:
- investment_transactions
- goal_investment_links

Investment table automatically gains:
- institution
- risk_level
- investment_date
- maturity_date
- units
- status
- source

## Test
1. Approve a monthly surplus allocation containing Goals and Investments.
2. Open Investments.
3. Confirm both appear in Planned deployment.
4. Add an investment holding if none exists.
5. Deploy the general investment allocation into that holding.
6. Verify Portfolio invested/current values increase.
7. Deploy a goal allocation into an investment.
8. Verify it disappears/reduces from Planned deployment.
9. Verify the goal appears under Goal-linked investments.
10. Open the investment and verify transaction history and linked goal.
