---
"moonbit:unmbt/moonset": minor
---

Add cross-platform external code editor auto-detection and interactive editing for `moonset add` (#15): pressing Enter with an empty summary (or `Ctrl+E`) and `moonset add --open` now automatically detect running GUI editors (VS Code, Cursor, Windsurf, Antigravity, Zed, Sublime Text, JetBrains IDEs, etc.) or `PATH` fallbacks in addition to `MOONSET_EDITOR`/`LAUNCH_EDITOR`/`VISUAL`/`EDITOR`. GUI editors launch detached with a `Continue` / `Cancel` confirmation prompt (matching `@changesets/cli`), while terminal editors and `--wait`/`-w` commands inherit the TTY and block until closed. Also upgrade `unmbt/clack` to `0.4.1` and align CI workflows and `.mbti` interfaces with MoonBit `1.0.0-rc3+59b6157b9`.
