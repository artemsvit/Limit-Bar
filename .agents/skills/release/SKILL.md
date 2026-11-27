---
name: release
description: Release Limit Bar - release notes on the website, then the GitHub Actions release workflow (or scripts/publish-release.sh locally) that archives, signs the Sparkle appcast, and creates the GitHub release; then check the updates feed. Use when the user asks to release a Limit Bar version.
---

# Release Limit Bar

Details: `docs/sparkle-updates.md`.

## Steps

1. Agree the marketing version and build number with the user. The build must be higher than the last one (`git log --oneline -5`).
2. Write the release notes in `docs/releases/` and the HTML page under `Landing/releases/` (same shape as the last release).
3. Run the tests: `xcodebuild test -project "Limit Bar.xcodeproj" -scheme "Limit Bar" -destination 'platform=macOS'`.
4. Get the user's yes. Then start the release.
   Run: `gh workflow run release.yml -f version=<version> -f build=<build>`, then `gh run watch <id>`
   (Local alternative: `./scripts/publish-release.sh <version> <build>`.)
   Check: the run succeeds.
5. Check the release and feed.
   Run: `gh release view v<version> --json assets -q '.assets[].name'` and `curl -fsSL https://github.com/artemsvit/Limit-Bar/releases/download/updates/appcast.xml | grep -m3 -i version`
   Check: the zip/DMG is attached; the appcast lists the new build.
6. Update the README download link and deploy the landing if the user asks.

## Error recovery

| Problem | Fix |
| --- | --- |
| Workflow fails on `SPARKLE_PRIVATE_KEY` | The secret is missing. Ask the user to add it. |
| Runner "configuration not supported" | GitHub retired the runner image. Update `runs-on` in the workflow. |
| Appcast unchanged | The `updates` tag asset was not replaced. Check the publish step log. |
