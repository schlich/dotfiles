---
type: bug
description: luvus-deliver's host listing fails under the iets nix wrapper, which reads a locked .zip tarball input as a tar archive when the source is not in the store yet.
generated:
  by: claude-code/opus-5.5
  at: 2026-12-05T06:20:00Z
sources:
- id: deliver
  resource: tools/luvus-deliver.nu
  title: wanted-closures, which runs `nix eval --impure` over every host
- id: nix
  resource: modules/home/nix/nix.nix
  title: where iets becomes the `nix` on PATH
---

# Bug: iets cannot unpack .zip inputs

## Symptom

After delivering `08291819` on 2026-12-05, `luvus-deliver` on asus could not say
what each host needs, and `luvus-deliver hosts` failed the same way:

``` text
cannot unpack input '…&type=tarball&url=https://github.com/sini/gen-schema/archive/4bd0f6eb….zip':
cannot read the tarball: numeric field was not a number: 38eb3707 when getting cksum for PK
```

The delivery itself succeeded. The luvus gate (nix-fast-build) and nixbot
evaluate the same commit without error.

## Reproduction

On asus, with a locked `.zip` tarball input missing from the store, run
`luvus-deliver hosts`. Each run fails on the next such input. Once `gen-schema`
was in the store, the same error named
`denful/nix-effects/archive/c3c68a45….zip`.

## Root cause

`nix` on PATH is iets 0.2.0 (`modules/home/nix/nix.nix:11`). It handles
`nix eval` itself and falls back to Nix 2.35.6 only for what it does not
implement. Its fetcher reads a locked tarball input with a tar reader. A GitHub
`.zip` archive starts with `PK`, and the tar reader takes bytes of the file name
as the checksum field (`38eb3707` is part of the revision). Real Nix unpacks the
same URL, and once the source is in the store, iets evaluates it too.

## Fix

Open. Workaround: put Nix 2.35.6 ahead of iets on PATH for that one command, as
done on 2026-12-05. Two possible fixes: make `wanted-closures`
(`tools/luvus-deliver.nu:604`) call Nix rather than whatever `nix` resolves to,
or fix iets's fetcher upstream for zip archives.

## Key references

Verified anchor points (line numbers as of 2026-12-05):

- `tools/luvus-deliver.nu:609` — `nix eval --impure` in `wanted-closures`
- `modules/home/nix/nix.nix:11` — the iets package
