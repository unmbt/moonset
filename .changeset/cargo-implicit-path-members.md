---
"moonbit:unmbt/moonset": patch
---

Discover implicit Cargo workspace members referenced via local `path` dependencies (including transitive, target-specific, and `[workspace.dependencies]`-inherited paths) so legitimate mixed-workspace changes enter release plans properly.
