# Limit Bar — agent guide

Limit Bar is a macOS menu bar utility that shows AI usage limits (current and weekly) for Codex and Claude Code. It reads local CLI session data only: no browser cookies, no hosted scraping. It has low-balance and recovery alerts and local usage history. Requires macOS 15.6+. Ships through GitHub Releases with Sparkle (feed tag `updates`).

## Project map

- `Limit Bar/`, `Limit Bar.xcodeproj` (scheme `Limit Bar`), `Tests/`.
- `Vendor/`: third-party code. `Packaging/`: DMG assets. `Config/`: build settings.
- `Landing/`: website `https://limitbar.artsvit.com` (release history at `/releases/`), deployed via `wrangler.jsonc` (`limitbar-landing`).
- `script/build_and_run.sh`: Debug build and run. `scripts/build-signed-dmg.sh`, `scripts/publish-release.sh <version> <build>`.
- `.github/workflows/release.yml`: manual release workflow (inputs `version`, `build`) on `macos-26`.
- `docs/sparkle-updates.md`, `docs/releases/`. `.agents/skills/`: also holds third-party skills (`accessibility`, `bash-defensive-patterns`, `frontend-design`, `seo`).

## Commands

| Task | Command |
| --- | --- |
| Build and run Debug | `./script/build_and_run.sh` |
| Tests | `xcodebuild test -project "Limit Bar.xcodeproj" -scheme "Limit Bar" -destination 'platform=macOS' -derivedDataPath <scratch>/dd` |
| Local release | `./scripts/publish-release.sh <version> <build>` |
| CI release | `gh workflow run release.yml -f version=<v> -f build=<n>` |
| Deploy landing | `npx wrangler deploy` |

## Rules

- Local-first. Never add browser cookie reading or hosted scraping.
- Provider CLIs change flags. Check the installed CLI's `--help` before you pass a flag (a Codex approval flag broke once).
- Never open Terminal windows or start interactive sessions from the app (Antigravity regression).
- Shipped providers are Codex and Claude Code. Gemini code is scaffolding; do not advertise it.
- History: one observation per provider per five minutes, kept 30 days in `~/Library/Application Support/Limit Bar/usage-history-v1.json`. Recovery alerts need a confirmed ≥5% after a 0% reading.
- Never commit the Sparkle private key. CI reads it from the `SPARKLE_PRIVATE_KEY` secret.

## Verify before handoff

- `git diff --check`, the tests, and a look at the menu bar UI in light and dark (see `capture-ui-screenshot`).

## Git and release

- Branch `main`. `origin` pushes to Gitea and GitHub (`local-origin` is Gitea only). Release commits: "Release <version>: <summary>".

## Skills

- `capture-ui-screenshot`: see the real rendered window without screen recording permission.
- `release`: publish a Sparkle release through GitHub.
- `log-papercut`: record friction with docs, scripts, or skills in `.agents/papercuts.md`.

When the user gives a durable rule, add it to this file.
