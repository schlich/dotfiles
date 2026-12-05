---
type: feature
description: Open marimo notebooks from a terminal on asus, served on asus or homelab by servers that keep running in Rex terminals, in the browser on asus, with remote edit servers bridged into local marimo hosts-v1 discovery.
stage: accepted
generated:
  by: antigravity/gemini-4-neon-medium
  at: 2026-12-05T08:35:00Z
sources:
- id: module
  resource: ../../../../modules/tooling/terminals/rex-notebooks/default.nix
  title: The notebook commands, notebook-serve, notebook-bridge, and their check
- id: marimo-package
  resource: ../../../../modules/tooling/knowledge/marimo-package.nix
  title: Packaged marimo tracking upstream main with host protocol extensions
- id: marimo-host-pr
  resource: https://github.com/marimo-team/marimo/pull/12224
  title: marimo host protocol API extensions
- id: rex-docs
  resource: https://www.superlogical.com/rex/docs
  title: Rex documentation
---

# marimo notebooks in Rex

## Purpose

Open a marimo notebook from a repository, on asus or on homelab, with one
command in a terminal on asus, keep its server running in Rex rather than in
that terminal, and expose remote edit servers to local marimo host-protocol
clients (`marimo pair`, `@marimo-team/client`).

## Behaviour

- `notebook open PATH` starts `marimo edit` on the notebook's folder in a Rex
  terminal labelled `nb:FOLDER`, in the session `notebooks` on the host that
  holds the files, and opens its URL in the browser on asus. A later open reuses
  the running server, and a notebook below a served folder opens in that
  folder's server.
- `HOST:PATH`, or `--on HOST`, names a host from `dotfiles.rex.hosts`. That
  host's marimo listens on its own loopback and reaches asus through
  `rex forward open`, which a local terminal labelled `fwd:HOST:LABEL` keeps
  running.
- For remote edit servers (`nb:*`), Rex's server-side `marimo_host_record`
  action (`host-record.lua` + `marimo-host-record`) reads the live
  `$XDG_STATE_HOME/marimo/hosts-v1/*.json` record on the host, and
  `notebook-bridge` wraps `rex forward open` behind a local loopback proxy that
  rewrites `Host` to the remote server's port on `/api/marimo/v1/*` host API
  requests (leaving browser editor requests and WebSockets untouched) and
  publishes a local `hosts-v1` record labelled `marimo (HOST)`. Stopping or
  restarting the forward removes the local `hosts-v1` record and closes the
  remote tunnel.
- `notebook-serve` picks the environment on the host: a uv project
  (`uv run marimo`), a pixi project, an allowed `.envrc` whose Python has
  marimo, PEP 723 notebooks (`--sandbox`), or else the packaged marimo (which
  tracks upstream `main` with PR #12224's host API extensions).
- `notebook ls`, `notebook log`, and `notebook stop` list, read, and stop the
  servers. `--app` serves a notebook read-only with `marimo run` without
  publishing a `hosts-v1` record.

## Scenario

### Scenario: Open a homelab notebook from asus

- **WHEN** `notebook open homelab:Research/whiteboard/notebooks` runs on asus
- **THEN** homelab's Rex server runs marimo in the whiteboard uv project, asus
  forwards and bridges its port into `$XDG_STATE_HOME/marimo/hosts-v1` as
  `marimo (homelab)`, the browser on asus opens the bridged URL with marimo's
  token, and local `marimo pair` / host-protocol clients can connect to the
  remote `/api/marimo/v1` host API
