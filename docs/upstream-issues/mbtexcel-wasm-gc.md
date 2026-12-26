# [mbtexcel] Add `wasm-gc` to `supported_targets` (`native+js+wasm` omits it)

> Draft issue for `moonbitlang/mbtexcel` (v0.4.1). GitHub issues are currently
> disabled on the mirrored repository and MoonHub needs an invitation code, so
> this file is kept in the repository until it can be posted upstream.
>
> Component: `moonbitlang/mbtexcel` (`moon.pkg` target declarations)
> Version: `moonbitlang/mbtexcel@0.4.1`
> Toolchain at the time of testing: `moon 0.1.20261126 (ccd306a)` · `moonc v1.0.0-rc1+3c0520448`

## Summary

`mbtexcel@0.4.1` declares `supported_targets = "native+js+wasm"` (the same list
in `xlsx/moon.pkg`, `inspect/moon.pkg`, `batch/moon.pkg` and
`xlsx2html/moon.pkg`), which omits `wasm-gc`. Any module whose default target
is `wasm-gc` (for example a library that sets `preferred_target = "wasm-gc"` or
a consumer checking with `moon check --target wasm-gc`) cannot depend on
`mbtexcel`, even when it only reads bytes in memory and never touches the async
or file APIs.

## Reproduction

In a package that depends on `moonbitlang/mbtexcel` and declares
`supported_targets = "native+js+wasm+wasm-gc"` (or in the consumer package of
`mbtexcel`):

```console
$ moon check --target wasm-gc ./core
Error: failed to run check for target WasmGC

Caused by:
    0: Failed to calculate build plan
    1: Failed to build a build plan for the modules
    2: Selected backend 'wasm-gc' is incompatible with the dependency graph. 'shine-gengar/xlsx-check/core' requires 'moonbitlang/mbtexcel' whose active dependency graph does not support this backend. Dependency path: shine-gengar/xlsx-check/core -> moonbitlang/mbtexcel
```

If the consumer itself only declares `native+js+wasm` (and is checked with
`--target wasm-gc`), the compiler rejects the consumer first:

```console
$ moon check --target wasm-gc ./core
Error: failed to run check for target WasmGC

Caused by:
    0: Failed to calculate build plan
    1: Package 'shine-gengar/xlsx-check/core' does not support target backend 'wasm-gc'. Supported backends: [js, native, wasm]
```

`moon check --target native ./core` and `moon check --target wasm ./core` both
pass for the same consumer; only `wasm-gc` is blocked by the target list.

## Request

- Add `wasm-gc` to `supported_targets` in `moon.mod` / `moon.pkg` files (or at
  least for the pure in-memory `xlsx` + root packages, if the async I/O / CLI
  packages are the ones that cannot support it).
- If something in the implementation genuinely cannot compile to `wasm-gc`
  (for example the `moonbitlang/core/archive/zip` allowance or async I/O
  helpers), a short note in the README about the reason would let consumers
  document the boundary accurately instead of guessing.

This is the only blocker that keeps `shine-gengar/xlsx-check/core` (which
supports `native`, `js` and `wasm`) from also offering `wasm-gc`; the rest of
the dependency graph already supports `wasm-gc`.
