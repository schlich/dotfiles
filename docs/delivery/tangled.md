# Tangled: the knot and the spindle

This repository lives on [Tangled](https://tangled.org). homelab runs both of
its halves: the **knot**, the Git server that holds `main` and the `push-*`
bookmarks of changes being gated, and the **spindle**, the CI that
runs `.tangled/workflows/` on each push. GitHub keeps only a read-only mirror
of `main`; nothing builds, gates, or merges there.

`hosts/homelab/tangled.nix` names everything else reads: the owning account
(`schlich.tngl.sh`, `did:plc:cnyy2sz5ddr4gls245vjgbrd`), the repository's DID,
the knot's and spindle's hostnames, the clone URLs, and the gate's name.
`modules/nixos/builds/tangled.nix` runs both services.

| What                | Where                                                                             |
| ------------------- | --------------------------------------------------------------------------------- |
| Web                 | <https://tangled.org/schlich.tngl.sh/dotfiles>                                    |
| Clone (HTTPS)       | `https://knot.tail338351.ts.net/did:plc:cnyy2sz5ddr4gls245vjgbrd/dotfiles`        |
| Push (ssh, tailnet) | `ssh://git@knot.tail338351.ts.net:2223/did:plc:cnyy2sz5ddr4gls245vjgbrd/dotfiles` |
| Spindle API         | `https://homelab.tail338351.ts.net/xrpc/...`                                      |
| Mirror              | <https://github.com/schlich/dotfiles> (`main` only)                               |

## How a commit reaches main

1. A change enters the delivery queue, homelab's autodeliver, when it is
   pushed as its `push-*` bookmark with the trailer `Deliver: auto`:
   `luvus-deliver --rev REV` adds the trailer, pushes it, submits it, and
   waits until `main` holds it. The queue stacks every ready change onto the
   current `main` into one train, leaving out any that conflict, and runs
   `luvus-deliver land` for its top, one train at a time, which pushes the
   top to the knot (`origin`) as `gate/ID` and deletes that ref and the
   train's `push-*` bookmarks once `main` holds it. The knot tells the
   spindle, which runs every workflow whose `when` matches; only a train
   pushes `gate/*`, so a push for review, or a change waiting in the queue,
   runs no gate.
1. `gate.yml` builds `gateChecks.x86_64-linux` (the flake checks, asus's
   system and home, and homelab's system) in a microVM, with one evaluator
   that never restarts, so the hosts' configurations are evaluated once.
1. `luvus-deliver` asks the spindle for the gate's run on that exact commit
   (`org.tangled.ci.queryPipelines`, which needs no credentials) and waits
   until it succeeds. A failed, timed-out, or cancelled run stops the
   delivery and names the run's page.
1. It fast-forwards `main` on the knot to that commit, then pushes `main` to
   the `github` remote when the checkout has one. A failed mirror push is
   reported and undoes nothing.
1. `remote-checks.yml` builds `remoteChecks`, and `checkmate.yml` checks
   formatting, only when started by hand (`checkmate.yml` also on a pull
   request). They report only, and stay out of the gate's one slot.

### What guards main

Tangled has no branch protection, required checks, or server-side hooks, so
the knot cannot refuse a push to `main` the way GitHub's retired ruleset did.
What guards `main` instead:

- Only the owner can push: the repository has no collaborators, and the
  knot admits no other account.
- Only `luvus-deliver` pushes `main`, and only to the commit the gate passed.
  It never forces; the knot refuses a non-fast-forward push without `--force`.
- The gate itself is guarded twice: the `tangled-gate` flake check, and
  luvus-deliver's `gate-guarantees` mitigation for any delivery that changes
  `.tangled/workflows/`, both fail unless `gate` still runs on every push of
  the `gate/*` refs deliveries push and builds `gateChecks`.

So agents never push `main` by hand, never pass `--force` to the knot, and
never use Tangled's **Merge** button on a pull request: each would put a
commit on `main` the gate never judged.

## The spindle

- One workflow at a time (`maxJobCount = 1`), in a NixOS microVM with 6
  vCPUs, 10 GiB, and a sparse 96 GiB writable store. The stock 4 GiB, 24 GiB
  guest ran nix-eval-jobs out of memory and filled its store on this
  repository's host checks.
- Workflows time out after 3 hours, and `luvus-deliver` waits as long.
- The guest substitutes from homelab's Harmonia, then cache.nixos.org, and
  every path it builds is imported into homelab's store as it finishes
  (`uploadUrl = "daemon"`), so a run that times out leaves the next one less
  to do and the fleet substitutes the results like any other homelab build.
- Admission is closed: only the owner's repositories run here. The daemon
  upload trusts the guest with homelab's store, which is safe only for that.
- Because the knot's MagicDNS address is in `100.64.0.0/10`, the spindle runs
  with `server.dev = true`, `IDRESOLVER_DEV=1`, and a patch to its microVM DNS
  proxy so dev mode passes MagicDNS answers through (closed admission keeps
  only the owner's repos runnable, though dev mode also relaxes microVM
  private network egress).
- `pipelines.microvm.limits.total` is capped to one guest (`10496 MiB` — 10 GiB
  plus spindle's 96 MiB runner buffer — and 6 vCPUs) so `gate.yml` and
  `checkmate.yml` serialize on homelab's 15 GiB / 8 cores.
- The gate evaluates with one worker that restarts past 6 GiB; a Den host
  evaluation peaks near that.

The spindle that ran here until 2026-10-19 never passed a run: its 2 GiB
evaluators ran out of memory, its 30-minute timeout cut every cold run short,
and pushes to tangled.org's knot did not reach it. The guest size, the 3-hour
timeout, the Harmonia cache, and the self-hosted knot address each of those.

## The knot

- knot-rs, as its own tailnet node `knot` with its own userspace tailscaled,
  so its `did:web` identity does not depend on homelab's name. Tailscale
  Serve publishes its HTTPS privately on 443 on the tailnet (never Funnel);
  git over ssh answers on the tailnet on 2223, because homelab's OpenSSH
  holds 22 and 2222. `http.block_private_addresses = false` lets the knot
  notify the spindle over MagicDNS.
- SHA-1 repositories: jj's Git backend cannot read SHA-256 ones, and the
  GitHub mirror cannot receive them.
- `/var/lib/knot-secrets/knot.env` holds `KNOT_MASTER_KEY`, which unseals the
  knot's signing keys. `knot-master-key` writes one on a host that has never
  run a knot. **Back it up off the host**: without it the knot's keys are
  lost.

## Pull requests and issues

Pull requests ("pulls") and issues live on tangled.org. A pull request is for
review; it is never merged there, because only `luvus-deliver` moves `main`.
Its round is checked by `gate.yml` and `checkmate.yml`. `luvus-issue` claims
open issues labelled `agent-ready`, reading them from the knot, and starts an
agent on each in its own jj workspace and Rex session; the agent pushes its
change with the `Deliver: auto` trailer for autodeliver to deliver. It
cannot label, assign, or comment on issues, which needs a signed-in
AT Protocol session, so a delivered issue is closed by hand.

## Setting it up

Each step needs the owner's account or a host, so the owner runs them, once,
after the delivery that adds the knot and spindle reaches homelab. Until step
5 finishes, every delivery fails at the gate, so pause autodeliver first:
`autodeliver pause` on homelab.

1. **Tailscale.** Both services are served privately on the tailnet via
   Tailscale Serve (no Funnel node attribute required). If
   `systemctl status tailscale-knot-serve` on homelab reports that the node
   needs login, put a Tailscale auth key for `knot` in
   `/var/lib/knot-secrets/tailscale-authkey` and restart the unit.
   Check from the tailnet:
   `http get https://knot.tail338351.ts.net/xrpc/org.tangled.knot.describeKnot`
   and `http get https://homelab.tail338351.ts.net/xrpc/org.tangled.spindle.describeSpindle`.

1. **Keys.** Back up `/var/lib/knot-secrets/knot.env` and
   `/var/lib/spindle-secrets/spindle-key.pem`. Add homelab's
   `~/.ssh/id_ed25519.pub` (`schlich@homelab`, in `hosts/login-keys.nix`) to
   the account's SSH keys on tangled.org beside asus's, so homelab's
   autodeliver can push.

1. **Account & repository.** With tailnet-only Serve, neither node is
   reachable from `tangled.org` (so Settings → Knots/Spindles registration is
   not used). Ensure `homelab`'s SSH key is published on the owner's ATProto
   account and the `dotfiles` repository exists on `knot.tail338351.ts.net`
   pointing at the `homelab.tail338351.ts.net` spindle; if its DID is not
   `did:plc:eyvsc3w6mzv3crzqnuasvsth`, put the new one in
   `hosts/homelab/tangled.nix` and deliver that first.

1. **Remotes.** In `~/Nix/dotfiles` on asus and `/home/schlich/dotfiles` on
   homelab:

   ```nu
   git remote rename origin github
   git remote add origin ssh://git@knot.tail338351.ts.net:2223/did:plc:cnyy2sz5ddr4gls245vjgbrd/dotfiles
   git push origin main
   jj git fetch --remote origin
   jj bookmark track main@origin
   ```

1. **Prove the gate.** Pushing a change with `jj git push --change REV`
   starts a pipeline. Follow it on the repository's Pipelines page and wait
   until `gate` succeeds. Then resume autodeliver (`autodeliver resume`).

The GitHub gate is retired: `.github/rulesets/` and `luvus-deliver`'s nixbot
path are gone, and the spindle's `gate` is the only gate. GitHub is a
read-only mirror of `main`. What is left there is done by hand on GitHub:
delete the `main-checks` ruleset, uninstall and delete the
`nixbot-schlich-dotfiles` App, disable Actions, set the repository's
description to point here, and turn off Dagger Cloud Checks
(`dagger cloud checks off`).
