# Offloading builds to homelab

homelab is the fleet's build host and binary cache. Keep editing,
formatting, quick checks, publication, and delivery coordination on the
workstation; activation happens only through `system-switch`, after a
delivery that changes a closure or when the user asks.
The gating CI is the Tangled spindle on homelab ([tangled.md](tangled.md)),
whose `gate` workflow builds `gateChecks.x86_64-linux` for every `luvus/*`
branch and jj `push-*` bookmark in a microVM and imports what it builds into homelab's store: the
flake checks plus asus's system and home, so homelab's cache holds both
before asus switches. Its `remote-checks` workflow builds `remoteChecks`
nightly and gates nothing. nixbot did this from 2026-10-20 until the move
back to Tangled.

## Existing infrastructure

- Every other host builds on homelab and substitutes from its Harmonia
  cache over the tailnet (`homelab-builder-client.nix`,
  `homelab-cache-client.nix`). The luvus gate's `nix-fast-build` on asus
  offloads its builds the same way, and its `--skip-cached` skips any check
  whose output a substituter, Harmonia among them, already has.
- Harmonia serves homelab's whole store and signs with a host-local key, so
  what the spindle and offloaded builds produce is the fleet's cache. It is
  also the spindle guest's first substituter. Nothing roots what the spindle
  imports (nixbot rooted each branch's latest results), so a garbage
  collection between a gate run and asus's switch means asus builds or
  substitutes the difference itself. This is a reusable cache, not
  permanent artifact storage.

## Capacity

homelab has eight CPUs, about 15.4 GiB of RAM, and about 319 GiB free on its
root filesystem (2026-10-02). One large offloaded build can starve
everything else: on 2026-10-19 an LTO build of Codex held about 8 GiB and
most of the CPU for over an hour, and `den-inventory-tests`, normally 23
seconds, took 17 minutes behind it. The spindle's guest takes 10 GiB and six
cores while a workflow runs, so an offloaded build beside it competes for
the rest; build large packages locally rather than offloading them here.

## Access

Read-only inspection reaches homelab through OpenSSH on port 2222. Port 22
uses Tailscale SSH and requests a separate authentication check, so
automation that uses ordinary SSH keys should select the OpenSSH port.

See [Nix's distributed-build setup](https://nix.dev/tutorials/nixos/distributed-builds-setup.html)
and [the activation policy](../architecture.md).
