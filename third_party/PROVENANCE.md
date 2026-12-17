# Fixed license inputs

- `Apache-2.0.txt`: verbatim Apache License, Version 2.0 text matching
  `.mooncakes/mizchi/semver/LICENSE` (`mizchi/semver@0.1.2`,
  https://github.com/mizchi/semver). Also supplies the Apache-2.0 license text
  for `moonbitlang/moon_config@0.4.6` and `moonbitlang/lexer@0.4.5` (whose
  Mooncakes archives declare `license = "Apache-2.0"` in `moon.mod` without a
  bundled `LICENSE` file) and for the MoonBit standard library (`core`) and
  runtime.
- `simdutf-MIT.txt`: upstream `LICENSE-MIT` at commit
  `df8bfed3256cf5ca29969a9dd1db677e835b2c6c` (v7.3.5),
  https://github.com/simdutf/simdutf/blob/df8bfed3256cf5ca29969a9dd1db677e835b2c6c/LICENSE-MIT.
  We select MIT. This pins the notice text, **not** the version of the
  precompiled `simdutf` object shipped by MoonBit. That object has no
  independently verified upstream version here; each build records the compiler
  version and object SHA-256 in `BUILD-PROVENANCE.txt`. A toolchain update
  requires reviewing its third-party notices.

Build-time inputs are read directly from `.mooncakes/` (`mizchi/semver`,
`unmbt/moon-manifest`, `unmbt/cac`, `unmbt/clack` including its bundled
`THIRD_PARTY_NOTICES.md` and `third_party/clack-MIT.txt` for upstream
`bombshell-dev/clack`, `moonbitlang/moon_config`, `moonbitlang/lexer`) and the
actual MoonBit toolchain installation: `core` `LICENSE`, `NOTICE` and
`moon.mod`, `runtime/*.c` copyright headers, `include/backtrace.h`'s
BSD-3-Clause notice, and runtime object hashes. Missing required inputs fail
staging; no guessed fallback license is substituted.
