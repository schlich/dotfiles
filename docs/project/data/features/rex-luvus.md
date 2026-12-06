---
type: feature
description: Track local and remote Rex 1.0 sessions and terminal blocks inside Luvus, and attach interactively with rex-attach; removed with Luvus.
stage: deprecated
status: deprecated
generated:
  by: antigravity/gemini-4-neon-high
  at: 2026-12-05T10:32:00Z
sources:
- id: rex
  resource: ../../../../modules/tooling/terminals/rex/default.nix
  title: Rex 1.0 and rex-attach Home Manager configuration
---

# Rex integration in Luvus

*Deprecated 2026-12-06: the owner removed Luvus, and with it the `dotfiles.rex`
Luvus module, the `luvus-rex` service, and its check. Rex and `rex-attach`
stay.*

## Purpose

Surface live Rex 1.0 sessions and terminal blocks from this machine and
configured `dotfiles.rex.hosts` directly inside Luvus, with interactive attach,
scrollback capture, port forwarding, and block management from the sidebar and
status bar.

## Behaviour

- Rex tracks the stable `1.0` channel (`stable.tar.gz`) and installs
  `rex-attach` (`github:nivox/rex-attach`) alongside `rex` on every host with
  Rex.
- The `luvus-rex` user service registers the `dotfiles.rex` Luvus module,
  streams `rex events --all --json` for the local server and every configured
  remote host in `dotfiles.rex.hosts`, and snapshots each server in one `rex do`
  Lua call (`snapshot.lua`).
- A `REX` sidebar dock lists sessions and terminal blocks with OSC 7501
  `program_status` dots and tones (`working`, `blocked`, `done`, `error`), exit
  codes, active foreground process names, and listening TCP ports.
- Left-clicking a block attaches interactively in a split Luvus pane using
  `rex-attach` locally or `ssh -t HOST rex-attach` remotely; clicking a session
  header opens `rex-attach`'s interactive browser. Right-clicking offers Attach,
  Capture output (`rex capture --trim` in a pager), Forward for each listening
  port (`rex forward open`), Close block, and Refresh.
- A compact `rex` widget in Luvus's `bottom-right` bar summarizes active and
  blocked terminal counts; clicking it forces a refresh.

## Scenario

### Scenario: Attach to a homelab Rex block from Luvus on asus

- **WHEN** a Rex terminal on `homelab` emits an OSC 7501 `blocked` status or
  listens on a port, and the user clicks its row in Luvus's `REX` dock on `asus`
- **THEN** the dock and bar update via `rex events`, and clicking the row opens
  a split Luvus pane running
  `ssh -t homelab -- rex-attach --session ... --block ...`
