# kilo-nosigill

Unofficial **[Kilo Code](https://github.com/Kilo-Org/kilocode)** CLI builds for
old x86-64 CPUs — plain **x86-64 (SSE2)** instruction floor, no AVX/AVX2/SSE4.2
(not even POPCNT/TZCNT encodings in the embedded helpers). Part of the
[NoSIGILL](https://github.com/NoSIGILL) project.

## Why

The Kilo CLI (`kilo`) is an opencode fork compiled with `bun build --compile`:
the Bun runtime that stages the build becomes the binary's runtime. Official
builds — **including the `-baseline` assets** — target Nehalem-class CPUs
(upstream issue #15892: POPCNT in baseline builds), so they crash with
`SIGILL` (exit 132 / `0xC000001D`) on Core 2 / K10-era hardware.

This repo rebuilds the CLI with the SSE2-floor
[bun-nosigill](https://github.com/NoSIGILL/bun-nosigill) 1.4.4 runtime (built
from the exact upstream commit, so Kilo's revision pin keeps passing) and
rebuilds every embedded native helper at the same floor:

| helper | official prebuilt | this build |
|---|---|---|
| bun runtime (compile template) | Nehalem (SSE4.2) | **x86-64 (SSE2)** |
| `@opentui/core` 0.5.11 (libopentui.so / opentui.dll) | 1124 violations at SSE2 (AVX/SSSE3/SSE4.1 in the zig core) | rebuilt from source, zero violations |
| `bun-pty` 0.4.8 (librust_pty.so / rust_pty.dll) | TZCNT (POPCNT encoding) in 40 instructions | rebuilt from source, zero violations |
| `@ff-labs/fff-bun` (file finder) | 9809 violations (8877 AVX) | **not embedded** — kilo's own node fallback degrades search to the bundled ripgrep layer |
| bubblewrap (linux sandbox helper) | musl-static, SSE-clean | kept as-is |

Known limitations (same as on any SSE2 machine):
- semantic search (LanceDB) is not bundled by default upstream and its
  runtime-downloaded native package requires AVX2 — disable it or point
  `KILO_LANCEDB_PATH` at an SSE2 build if you need it.

## Download

See [releases](https://github.com/NoSIGILL/kilo-nosigill/releases). Artifacts:
`kilo-<version>-linux-x64.tar.gz`, `kilo-<version>-windows-x64.zip`, plus
`.sha256` checksums, ISA scan reports (`isa-*.txt`), floor-transfer proofs
(`cmp-*.txt`) and build logs.

## Verification

Every release carries:
- `isa-*.txt` — per-helper disassembly-level ISA scan (capstone) against the
  SSE2 floor with symbol attribution;
- `cmp-*.txt` — proof that the compiled CLI's executable sections are
  byte-identical to the gated bun template (the floor transfers to the CLI);
- a headless `--version` smoke run.

## License

The build scripts in this repo are MIT. The produced binaries are covered by
Kilo Code's MIT license (see the release notes for the embedded third-party
licenses).
