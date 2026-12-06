---
type: architecture
description: The trunk moves back to Tangled — a self-hosted knot and spindle on homelab — with luvus-deliver as the only guard of main, since Tangled has no branch protection; GitHub keeps a read-only mirror.
generated:
  by: antigravity/gemini-4-neon-medium
  at: 2026-12-05T19:54:00Z
sources:
- id: tangled-facts
  resource: hosts/homelab/tangled.nix
  title: The owner, repository, knot, and spindle identities
- id: tangled-module
  resource: modules/nixos/builds/tangled.nix
  title: The knot and spindle on homelab
- id: gate
  resource: .tangled/workflows/gate.yml
  title: The workflow luvus-deliver waits for
- id: deliver
  resource: tools/luvus-deliver.nu
  title: The gate wait and the gate-guarantees mitigation
- id: tangled-docs
  resource: https://tangled.org/docs/
  title: Tangled 1.0 documentation (knot, spindle, workflows, API)
---

# Tangled trunk

On 2026-12-05 the owner moved the repository's forge from GitHub back to
Tangled, replacing GitHub Actions, nixbot's GitHub App, the `main-checks`
ruleset, and GitHub pull requests with Tangled's own knot, spindle, and pulls.
It supersedes [GitHub trunk](github-trunk.md).

- **Hosting**: a knot-rs on homelab, its own tailnet node `knot`, published
  privately on the tailnet via Tailscale Serve (never Funnel); SHA-1
  repositories, which jj and the GitHub mirror need.
- **CI**: a spindle on homelab replaces nixbot and GitHub Actions. `gate` builds
  `gateChecks` on every push of `luvus/*` and jj's `push-*`; `checkmate` and
  nightly `remote-checks` report only. Its microVM substitutes from Harmonia and
  imports what it builds into homelab's store.
- **Guarding main**: Tangled has no branch protection, required checks, or
  server-side hooks, so nothing on the server can refuse a bad push to `main`.
  `luvus-deliver` is the guard: it pushes `main` only to the commit on which the
  spindle reports `gate` succeeded (`org.tangled.ci.queryPipelines`,
  unauthenticated), never forces, and nobody else pushes `main`. The gate itself
  is held by the `tangled-gate` flake check and the `gate-guarantees`
  mitigation, which replaced `ruleset-guarantees`.
- **Mirror**: `luvus-deliver` pushes `main` to GitHub after each delivery; a
  failed mirror push is reported and undoes nothing. Once every checkout's
  `origin` was the knot, its nixbot path and `.github/rulesets/` were deleted
  (t44), so GitHub gates nothing.
- **Hosts** read `main` from the knot's tailnet HTTPS clone URL. Because
  MagicDNS resolves both nodes into `100.64.0.0/10`, `knot-rs` sets
  `http.block_private_addresses = false` and `spindle` runs with
  `server.dev = true` and `IDRESOLVER_DEV=1` under closed admission.

The spindle that failed here in October is not the one that returns: that one
ran 2 GiB evaluators in a 4 GiB guest with a 30-minute timeout behind a knot
that did not notify it. This one has a 10 GiB guest with a 96 GiB store, one
evaluator restarting past 6 GiB (nixbot's proven budget), a 3-hour timeout,
homelab's cache as its first substituter, and its own knot.

## Alternatives considered

- **tangled.org's hosted knot**: nothing to run, but delivery and every host's
  switch would depend on a service outside the fleet, and the old spindle never
  received that knot's pushes.
- **Keep nixbot, building from the GitHub mirror**: the gate would still need
  GitHub, which is what the move removes.
- **A dedicated bot identity as the only collaborator**: would put an account,
  not a convention, between agents and `main`, but needs a second AT Protocol
  account and its keys on homelab. Worth revisiting if a pre-receive hook or
  branch protection never arrives in Tangled.
- **Running the gate on every push of `main` too**: `main` only receives a
  commit the gate passed on `luvus/integration`, and the spindle runs one
  workflow at a time, so it would only delay the next gate.
