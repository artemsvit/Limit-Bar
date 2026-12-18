# Limit Bar

Limit Bar is a macOS menu bar utility that keeps AI usage limits visible while you work. It reads local Codex, Claude Code, and Antigravity sessions, shows current and weekly remaining balance, highlights reset timing, and can notify you before you start a task that will run past your available headroom.

## Highlights

- Menu bar status for current and weekly usage windows
- Local-first provider integration with installed CLI sessions
- Configurable low-balance notifications and test notifications
- Recovery alerts after depleted usage becomes available again
- Local in-popover Usage Stats with 24-hour, 7-day, and 30-day burn slots, token counts, and quota cycles
- macOS notification permission status and direct access to System Settings
- Reconnect actions with guidance after provider refresh failures
- Start at login support
- Automatic in-app updates through Sparkle
- Developer ID signed and notarized release distribution

## Supported Providers

- Codex
- Claude Code
- Antigravity

Gemini scaffolding exists in the codebase, but the shipped app currently focuses on the providers above.

## Download

Latest release: [Limit Bar 1.3.0 DMG](https://github.com/artemsvit/Limit-Bar/releases/download/v1.3.0/Limit-Bar-1.3.0.dmg)

Release notes: [Limit Bar release history](https://limitbar.artsvit.com/releases/)

All release assets: [GitHub Releases](https://github.com/artemsvit/Limit-Bar/releases)

Requirements:

- macOS 15.6 or later

## How It Works

Limit Bar uses the local tools you already have installed. It does not rely on browser cookies or hosted scraping. Provider status is collected from local CLI-accessible usage data, then rendered in a compact menu bar experience with a deeper settings and status view.

## Updates

The app uses Sparkle for signed in-app updates.

- Appcast feed: [appcast.xml](https://github.com/artemsvit/Limit-Bar/releases/download/updates/appcast.xml)
- Update configuration notes: [docs/sparkle-updates.md](docs/sparkle-updates.md)

## Usage Stats and recovery alerts

Switch to **Usage Stats** inside the menu bar popover using the chart icon. Filter by
24 hours, 7 days, or 30 days, and switch between session and weekly limits. Provider cards
show burned tokens or local chat counts, quota cycles used, burn pace or runway, and
hoverable activity bars. **Export CSV** saves recorded observations. Local telemetry scans
existing Codex and Claude Code session logs on disk without uploading anything.

Successful refreshes record up to one observation per provider per five-minute interval.
Records expire after 30 days and stay in `~/Library/Application Support/Limit Bar/usage-history-v1.json`.
Recording can be paused and saved history can be cleared in Usage Stats or Settings.

Recovery alerts are enabled by default when usage notifications are on. After an observed
limit reaches 0%, a later successful refresh must confirm at least 5% remaining in that
window. An observed depleted weekly window also has to recover. Each depletion sends
one recovery alert. Missing data and elapsed reset timers do not trigger alerts.

Notification permission appears in Settings even when the app's notification toggle is
off. macOS Focus and notification settings still control alert presentation.

## Development

Project layout:

- `Limit Bar/` - macOS app sources
- `Config/` - app configuration plist values
- `Vendor/Sparkle/` - vendored Sparkle framework and tools
- `scripts/` - release, signing, DMG, and publishing scripts
- `Landing/` - static landing page

Useful release scripts:

```sh
scripts/build-signed-dmg.sh 1.3.0 18
scripts/publish-release.sh 1.3.0 18
```

`build-signed-dmg.sh` produces the signed distribution artifacts. `publish-release.sh` publishes the GitHub release assets and Sparkle appcast.

Build and run locally with `./script/build_and_run.sh --verify`.
Run the recovery and history checks with:

```sh
xcrun swiftc 'Limit Bar/UsageInsightsModels.swift' 'Limit Bar/HistoryAnalysis.swift' Tests/UsageInsightsTests.swift -o build/usage-insights-tests
build/usage-insights-tests
```

## License

This repository includes Sparkle, which is distributed under its own license in [Vendor/Sparkle/LICENSE](Vendor/Sparkle/LICENSE).
