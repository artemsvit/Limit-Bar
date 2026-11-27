---
name: capture-ui-screenshot
description: See the real rendered Limit Bar window in light and dark appearance when screencapture and System Events are blocked, by adding a temporary env-guarded snapshot hook inside the app. Use to visually check any Limit Bar UI change.
---

# Capture the Limit Bar UI

`screencapture` fails here ("could not create image from display") and `osascript` has no assistive access. A snapshot from inside the app process needs no permission.

## Steps

1. Add a temporary launch hook, guarded by an env var (for example `LIMITBAR_SNAPSHOT=/path/out`). It opens the window and, after layout, writes a PNG:
   `let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!; view.cacheDisplay(in: view.bounds, to: rep); try rep.representation(using: .png, properties: [:])!.write(to: url)` on `window.contentView`.
   Set `NSApp.appearance = NSAppearance(named: .darkAqua)` or `.aqua` to choose the theme.
2. Build without signing.
   Run: `xcodebuild -scheme "Limit Bar" -derivedDataPath "$TMPDIR/limitbar-dd" CODE_SIGNING_ALLOWED=NO build`
3. Run the binary with the env var, once per theme.
   Run: `LIMITBAR_SNAPSHOT="$TMPDIR/lb-dark.png" "$TMPDIR/limitbar-dd/Build/Products/Debug/Limit Bar.app/Contents/MacOS/Limit Bar"`
   Check: the PNG exists. Open it and look.
4. Remove the hook and rebuild.
   Check: `git diff` shows no snapshot code.

## Error recovery

| Problem | Fix |
| --- | --- |
| Accordion height wrong in the image | You used `ImageRenderer` offscreen. Use the in-window `cacheDisplay` path; it resolves preference-key layout. |
| Blank image | Take the snapshot after `onAppear` and one run-loop turn (`DispatchQueue.main.async`). |
| Hook left in the code | Delete it before handoff; search for the env var name. |
