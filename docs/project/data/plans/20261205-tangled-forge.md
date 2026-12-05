---
type: plan
description: Replace GitHub Actions, nixbot, the main-checks ruleset, and GitHub pull requests and issues with Tangled's self-hosted knot and spindle on homelab.
created: 2026-12-05
generated:
  by: claude-code/opus-5.5
  at: 2026-12-05T22:50:00Z
sources:
- id: tangled-module
  resource: tangled:nix/modules/spindle.nix
  title: Locked spindle module (pipelines.nixCache, microvm, quota)
- id: knot-module
  resource: tangled:nix/modules/knot-rs.nix
  title: Locked knot-rs module
- id: tangled-docs
  resource: https://tangled.org/docs/
  title: Tangled 1.0 documentation
---

# Move the forge to Tangled

## Context

The owner asked to replace GitHub Actions and pull requests with their Tangled
counterparts throughout the delivery pipeline. The decision and its alternatives
are in [Tangled trunk](../architecture/tangled-trunk.md); the operating guide is
`docs/delivery/tangled.md`.

## Tasks

### Task 1: Knot and spindle on homelab (t113)

- [x] `tangled` input in the `builds` group in place of `nixbot`.
- [x] `modules/nixos/builds/tangled.nix`: knot-rs on its own tailnet node,
  spindle with a 10 GiB, 6-vCPU, 96 GiB guest, Harmonia reads, daemon uploads,
  3-hour timeout, and tailnet-only Tailscale Serve on homelab's 443 (with
  `http.block_private_addresses = false`, `server.dev = true`, and
  `IDRESOLVER_DEV=1` for MagicDNS).
- [x] `hosts/homelab/tangled.nix` names the identities everything reads.
- [x] Remove nixbot: module, App IDs, secrets, `nixbot.toml`, `nixbot-register`,
  and their checks.

### Task 2: Workflows and delivery (t113)

- [x] `.tangled/workflows/`: `gate`, `checkmate`, `remote-checks`.
- [x] `luvus-deliver` waits for `gate` through `queryPipelines`, pushes to the
  knot, mirrors `main` to GitHub; `gate-guarantees` replaces
  `ruleset-guarantees`; the `tangled-gate` flake check.
- [x] Switch units, ssh, jj, and Fieldnotes read the knot.
- [x] `luvus-issue` and `jev` read Tangled issues and pulls.
- [ ] Port spindle status to jj-graph's workflow views. Trunk retired the local
  workflow-status plugin before t113 landed.
- [x] Retire GitHub-only tooling: `nix-ci.yml` and its action, the pull request
  template, `jj-ci-webhook`, `ci-trace`, and `cachix-seed`.

### Task 3: Go live (owner)

- [x] Pause homelab's autopilot, then deliver t113 through the GitHub path it
  replaces.
- [ ] Deliver tailnet-only Serve + `tangled` `nixos-26.05` `nixpkgs` fix so
  homelab builds `hydrant-ffi` and switches to knot-rs + spindle.
- [ ] Verify knot node's Tailscale login (Serve, no Funnel); back up the knot's
  master key and the spindle's key; add homelab's key to the account.
- [ ] Create or move `dotfiles` on `knot.tail338351.ts.net` with the homelab
  spindle.
- [x] Point `origin` at the knot and add the `github` mirror remote, on asus and
  homelab.
- [ ] A `gate` run passes on `luvus/integration`; resume the autopilot.
- [ ] On GitHub: delete the ruleset and nixbot's App, disable Actions, turn off
  Dagger Cloud Checks.

### Task 4: Retire the GitHub gate (t44)

- [x] Delete `.github/rulesets/` and `luvus-deliver`'s nixbot path
  (`wait-nixbot`, `report-check`, `origin-is-github`) and its test. The
  spindle's `gate` is the only gate; GitHub is a read-only mirror of `main`.

## Spec changes

None: no spec covers delivery yet.

## Key references

Verified anchor points (line numbers as of 2026-12-05):

- hosts/homelab/tangled.nix:1 — identities
- modules/nixos/builds/tangled.nix:1 — knot and spindle
- .tangled/workflows/gate.yml:1 — the gate
- tools/luvus-deliver.nu:444 — `gate-problems`
