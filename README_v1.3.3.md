# Nexus Family OS v1.3.3 — Compact KPI + Keyboard Scroll

## Home KPI cards
The three cockpit cards (Today / This Month / Monthly Budget) are now compact horizontal KPI tiles:
- smaller height
- smaller icon block
- label + value aligned horizontally
- value scales down if needed
- less vertical whitespace

This frees substantial space above the monthly overview.

## Intelligence + More keyboard scrolling
The previous keyboard behavior depended on widget focus.

This build uses HardwareKeyboard handlers registered while each page is active:
- Arrow Down / Arrow Up
- Page Down / Page Up
- Home / End

This means scrolling no longer depends on whether focus is currently on the page body, app bar or bottom navigation.

The visible page-up/page-down buttons and draggable scrollbars remain.

## Database
No reset required.
