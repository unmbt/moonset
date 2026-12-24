# Third-party notices

Original `moonset` code is Copyright (c) 2026 UnMoonBit and licensed under MIT
([LICENSE](LICENSE)). That license does not replace the licenses of the
components below. Preserve their copyright, license and attribution notices when
redistributing source or binaries.

| Component | Source / version | License and scope |
|---|---|---|
| mizchi/semver | https://github.com/mizchi/semver, 0.1.2 | Apache-2.0; SemVer 2.0.0 parsing and increment in `engine/version.mbt` |
| unmbt/moon-manifest | https://github.com/unmbt/moon-manifest, 0.5.0 | MIT; lossless `moon.mod` / `moon.pkg` / `moon.work` parsing and edits |
| unmbt/cac | https://github.com/unmbt/cac, 0.1.1 | MIT; CLI argument parsing |
| unmbt/clack | https://github.com/unmbt/clack, 0.4.1 | MIT; interactive inline CLI prompts, terminal driver, and SGR styling |
| bombshell-dev/clack (`@clack/prompts`, `@clack/core`) | https://github.com/bombshell-dev/clack, `@clack/prompts` v1.9.0 & `@clack/core` v1.6.0 | MIT; upstream prompt behavior and themes ported/adapted in `unmbt/clack` |
| moonbitlang/moon_config | https://github.com/moonbitlang/parser, 0.4.6 | Apache-2.0; transitive dependency via `unmbt/moon-manifest` |
| moonbitlang/lexer | https://github.com/moonbitlang/parser, 0.4.5 | Apache-2.0; transitive dependency via `unmbt/moon-manifest` |
| MoonBit core and Native runtime | Actual compiler installation recorded in `BUILD-PROVENANCE.txt` | Apache-2.0, plus `core` `NOTICE` (IDEA, fdlibm, V8, Go, musl/Arm/Rich Felker, SunPro, FreeBSD notices); standard library/runtime incorporated into binaries |
| simdutf | https://github.com/simdutf/simdutf; precompiled object supplied by the MoonBit toolchain | MIT option; notice text pinned separately in [third_party/PROVENANCE.md](third_party/PROVENANCE.md) |
| libbacktrace | MoonBit toolchain `include/backtrace.h` | BSD-3-Clause; retained conservatively with runtime notices |

## Scope and host dependencies

- `unmbt/clack/term/native_stub.c` (from `unmbt/clack`, MIT) calls only Win32
  Console APIs on Windows and POSIX `termios`/`select`/`ioctl` system APIs on
  Linux/macOS; no third-party C library is vendored or statically linked.
- Linux precompiled binaries dynamically link the host system C library (glibc)
  and do not statically bundle musl.
- `doc-web/` is a private documentation site (`package.json`) not compiled into
  the `moonset` MoonBit library or CLI binaries. Its npm/Bun dependencies retain
  their own licenses if `node_modules` or built site outputs are redistributed.

## Where to find the texts

- **Source checkout & Mooncakes package**: `LICENSE`, `THIRD_PARTY_NOTICES.md`,
  `third_party/Apache-2.0.txt`, `third_party/simdutf-MIT.txt`, and
  `third_party/PROVENANCE.md`, plus installed `.mooncakes/` packages.
- **Release binary archives (`moonset-<platform>.tar.gz`)**: self-contained
  archives bundling the executable alongside `licenses/`.
- **Bare executables (`moonset-<platform>` / `moonset-win32-x64.exe`)**: must be
  redistributed together with the matching `licenses-<platform>.tar.gz` bundle,
  or use the self-contained `moonset-<platform>.tar.gz` archive.
