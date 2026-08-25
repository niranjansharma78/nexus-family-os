# Nexus Family OS v1.3.2 — Stability & Polish

This is the first of the three controlled stages before the mobile build.

## Dashboard chart refinement
- Prevented curved-line overshoot around low-value days.
- Reduced curve smoothness so actual daily values are represented more faithfully.
- Softened the area fill to stay within the Nexus blue visual system.
- Reduced selected-point size and standardized the tooltip.

## Intelligence scrolling
- Intelligence now owns its ScrollController.
- Page Up / Page Down buttons are wired directly to that controller.
- Visible draggable scrollbar.
- Mouse wheel, trackpad and touch remain supported.

## More scrolling
- More now owns its ScrollController.
- Page Up / Page Down buttons are wired directly to that controller.
- Visible draggable scrollbar.
- Extra bottom padding prevents bottom navigation from covering the last controls.

## Scope
No business logic, bank reconciliation, goals, budgets, expenses or account data behavior was changed in this patch.

## Database
No reset required.
