# Nexus Family OS v1.3.1 — Goal Savings + Home Summary

## Goal monthly saving
Goals now support actual contribution entries.

For every goal:
- Nexus calculates monthly saving required from target amount / amount already saved / target date.
- `Save toward goal` records an actual contribution.
- contribution date and source are recorded.
- the goal shows:
  - saved this month
  - monthly amount required
  - monthly progress bar
  - amount still to save this month
  - overall goal progress

The original `Already saved` field is treated as opening savings. New savings are recorded separately as contribution history, avoiding repeated editing of the goal balance.

## Home goal summary
Home now includes a compact Family Goals card showing:
- number of goals
- total saved
- saved this month
- total monthly saving required
- overall progress %

The card opens Goals for Plus/AI users.

## Backend
New table:
- `goal_contributions`

New endpoints:
- POST `/goals/{goal_id}/contributions`
- GET `/goals/{goal_id}/contributions`

Goal summaries now include actual monthly contributions.

## Database
No reset required.
