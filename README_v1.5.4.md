# Nexus Family OS v1.5.4

## Critical database fix
v1.5.3 added `tax_profiles.taxpayer_type` to the SQLAlchemy model but the startup
migration omitted the ALTER TABLE for existing databases. This caused:

`sqlite3.OperationalError: no such column: tax_profiles.taxpayer_type`

v1.5.4 adds the missing idempotent migration:
`ALTER TABLE tax_profiles ADD COLUMN taxpayer_type VARCHAR(30) DEFAULT 'salary'`

No database reset is required. Restart the backend once so startup migration runs.

## Goal-funded investing — approved architecture
Goal allocations should not have to remain idle cash until the goal date.

Each goal will distinguish:
- Goal allocation: money economically reserved for that goal.
- Goal cash: uninvested portion.
- Goal investments: invested portion earmarked to that goal.
- Goal value: cash + current investment value.
- Available-to-spend: liquid/de-risked money as goal date approaches.

Planned glide path:
- Long horizon: allow suitable growth investments according to user risk/profile.
- Medium horizon: progressively reduce risk.
- Near goal date: move required amount toward liquid/low-volatility holdings.
- At goal date: protect the required goal amount from market risk.

Investment gains/losses belong to the goal and must not be counted as new income or
new monthly savings.

Nexus should warn when a goal is underfunded because an earmarked investment has
fallen in value, and recommend additional monthly contribution or de-risking.

This architecture will be implemented with the investment/goal ledger rather than
simply subtracting goal allocation from spendable cash.
