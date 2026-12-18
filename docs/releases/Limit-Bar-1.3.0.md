# Limit Bar 1.3.0

In-popover Usage Stats, refreshed Precision Scale Dial branding, updated Antigravity, Codex, and Claude Code connectors, and reliable background refresh.

## What's new

- **In-popover Usage Stats**: Switch straight to **Usage Stats** inside the menu bar popover instead of opening a separate window. View **24h**, **7d**, and **30d** activity for both **Session** and **Weekly** windows with interactive burn slots you can hover to inspect.
- **Local token and quota cycle telemetry**: Reads local Codex and Claude Code JSONL sessions on disk (plus local Antigravity chat counts) to show burned tokens, output/cached breakdowns, full quota cycles used (such as `1.8× 5H QUOTAS`), resets, burn pace, and remaining runway.
- **Adaptive Precision Scale Dial icon & refreshed header**: Updated app icon and Settings branding with distinct Light and Dark macOS appearance variants, plus the dual-ring icon and concise **Usage Limits** header inside the popover.
- **Updated Antigravity, Codex, and Claude Code connectors**: Updated Antigravity CLI parsing (`agy usage --json` and `agy login --status`), added Codex `prolite` plan and weekly window classification, and improved Claude Code non-persistent status, account email, and plan detection.

## Improvements

- **More reliable background refreshes**: Unified timer-driven refresh scheduling (`RefreshPolicy`), App Nap activity guard during refreshes, and coalesced wake/activity bursts so limits stay fresh without waiting for a manual refresh.
- **Cleaner Settings layout**: Unified `108×29` action pills across connected provider badges, refresh interval selector, Clear button, System Settings button, and test notification controls, alongside clearer notification guidance.
- **Two-step stats clearing & pause control**: Toggle local recording or pause directly in the Usage Stats footer, export saved observations as CSV, or clear saved data with confirmation.

Requires macOS 15.6 or later.
