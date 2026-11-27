---
name: log-papercut
description: Record friction in this repository as a short structured entry in .agents/papercuts.md. Use it without being asked when a doc, AGENTS.md rule, skill, script flag, or command is wrong, fails silently, or needs a workaround, or when you spend more than three tries on a tooling problem.
---

# Log a papercut

A papercut is a small, structured bug report about the way agents work in this repository. The owner reads `.agents/papercuts.md` and turns entries into fixes for `AGENTS.md`, skills, and scripts.

## Steps

1. Search for the same problem first.
   Run: `rg -n "<short keyword>" .agents/papercuts.md`
   Check: if an entry already describes it, add a line `- Seen again: <YYYY-MM-DD>` under that entry and go to step 4.
2. Append a new entry at the end of `.agents/papercuts.md` with this exact shape:

   ```markdown
   ## <YYYY-MM-DD> <area>: <one-line summary>
   - Tried: <the command, skill step, or doc instruction you followed>
   - Expected: <what should have happened>
   - Happened: <what happened; quote the short error text>
   - Workaround: <what you did to continue, or "none">
   - Fix: <the change that would remove the problem, and the file to change>
   ```

   `<area>` is one of: `agents-md`, `skill:<name>`, `script:<path>`, `docs:<path>`, `tooling`, `environment`.
3. Check the entry: it has no secrets, tokens, passwords, customer names, or personal data.
4. Continue the original task. Do not fix the papercut now unless it blocks the task or the user asks.
5. Name the papercut in your final handoff in one line.

## Error recovery

| Problem | Fix |
| --- | --- |
| `.agents/papercuts.md` does not exist | Create it with the line `# Papercuts` and then append the entry. |
| You cannot tell which file causes the problem | Write `Fix: unknown` and describe where you first saw it. |
| The problem is in the user's product code, not in agent tooling | Do not log it here. Report it to the user as a product bug. |
| The same entry already has three "Seen again" lines | Tell the user it is recurring and propose the fix. |
