---
type: plan
description: Replace GitHub Actions, nixbot, the main-checks ruleset, and GitHub pull requests and issues with Tangled's self-hosted knot and spindle on homelab.
created: 2026-12-05
generated:
  by: claude-code/opus-5.5
  at: 2026-12-05T16:20:00Z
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
  3-hour timeout, and its Funnel on homelab's 443.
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

- [ ] Pause homelab's autopilot, then deliver t113 through the GitHub path it
  replaces.
- [ ] Knot node's Tailscale login and funnel attribute; back up the knot's
  master key and the spindle's key; add homelab's key to the account.
- [ ] Register the knot and spindle on tangled.org; create or move `dotfiles` to
  the knot with the homelab spindle.
- [ ] Point `origin` at the knot and add the `github` mirror remote, on asus and
  homelab.
- [ ] A `gate` run passes on `luvus/integration`; resume the autopilot.
- [ ] On GitHub: delete the ruleset and nixbot's App, disable Actions, turn off
  Dagger Cloud Checks.

## Spec changes

None: no spec covers delivery yet.

## Key references

Verified anchor points (line numbers as of 2026-12-05):

- hosts/homelab/tangled.nix:1 — identities
- modules/nixos/builds/tangled.nix:1 — knot and spindle
- .tangled/workflows/gate.yml:1 — the gate
- tools/luvus-deliver.nu:444 — `gate-problems`
