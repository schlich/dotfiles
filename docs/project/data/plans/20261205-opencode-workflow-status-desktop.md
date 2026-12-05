---
type: plan
description: Give the workflow-status plugin a desktop part, with a server part both front ends read over an RPC in place of the TUI's own collectors.
created: 2026-12-05
generated:
  by: claude-code/opus-5
  at: 2026-12-05T06:35:00Z
sources:
- id: gui-api
  resource: https://opencode.ai/docs/build/plugins/gui
  title: OpenCode GUI plugins (panels, composer pills, commands, shared modules, the Vite preset)
- id: rpc-api
  resource: https://opencode.ai/docs/build/plugins/rpc
  title: OpenCode plugin RPC (methods, events, locations)
- id: server-api
  resource: https://opencode.ai/docs/build/plugins/server
  title: OpenCode server plugins (setup per location, event stream)
- id: jj-graph
  resource: github:schlich/jj-graph:.opencode/plugins/jj-graph
  title: jj-graph's OpenCode plugin, whose server, TUI, and desktop parts share an RPC
---

# Give the workflow-status plugin a desktop part

## Context

[The workflow-status plugin](20261106-opencode-workflow-status.md) shows the
workflow around a session only in the TUI, whose part runs the read-only
commands itself. The desktop app loads a plugin's `./gui-experimental` part in
its windows, where Node built-ins are inert placeholders, so a desktop part
cannot run those commands[^gui-api]. jj-graph's plugin already splits the work
this way: a server part collects and publishes through an RPC, and its TUI and
desktop parts read it[^jj-graph].

## Approach

The plugin takes jj-graph's layout, so both front ends share everything but
their drawing:

- **Server part** (`index.ts`): each location OpenCode's server loads it
  in[^server-api] serves one directory through the `workflow-status`
  RPC[^rpc-api] (`shared/rpc.ts`): `state` answers the directory's snapshot, or
  `unchanged` since a version; `refresh` pokes a section; `changed` and `notice`
  events announce news. A location watches while front ends ask and lets go a
  minute after the last request.
- **Collectors** (`collect.ts`): the TUI's collectors, without Solid. One
  repository hub per directory and one host hub per server process, shared by
  every location through a registry keyed by the file's store path.
- **Shared front-end layer** (`shared/`): `client.ts` watches each directory
  in view (at once, on `changed`, and every 20 seconds, which keeps the
  collectors running) and shows each notice once; `views.ts` holds the section
  rows, summaries, and overview lifted out of `tui.tsx`, beside `model.ts` and
  the RPC.
- **TUI part** (`tui.tsx`): unchanged on screen, now fed by `client.ts`.
- **Desktop part** (`desktop/gui.tsx`, `desktop/gui.css`): a composer pill that
  sums the workflow up and opens a section, and a Workflow tab in the session's
  side region with every row, **Open**, **Copy**, and refresh.
  `desktop/build/` bundles it with the GUI Vite preset into
  `gui-experimental.cjs`, and type-checks the server and desktop parts against
  the plugin SDK, with jj-graph's `opencode-gui` lockfile.

The directory is grouped six to a cell, as the `honeycomb-census` check
requires: the entries and the server's files at the root, then `shared/` and
`desktop/`. The installed plugin keeps that layout, with the bundle at its
root.

This reverses the earlier plan's rejection of an RPC between a server plugin and
the TUI: that held while the TUI was the only front end.

Rejected: collecting in the desktop app's Electron main process behind a typed
`Ipc` would leave the TUI and the desktop app with two collectors and two
transports; keeping the TUI's own collectors beside a server part for the
desktop app would run collection twice whenever both are open. The user chose to
move the TUI onto the RPC as well.

## Implementation Steps

### Task 1: Split collection from the TUI

**Files:** Create: `plugins/workflow-status/index.ts`,
`plugins/workflow-status/shared/rpc.ts`,
`plugins/workflow-status/shared/client.ts`,
`plugins/workflow-status/shared/views.ts`,
`plugins/workflow-status/shared/views.test.ts`; Move:
`plugins/workflow-status/model.ts` and `model.test.ts` to `shared/`; Modify:
`plugins/workflow-status/collect.ts`, `plugins/workflow-status/tui.tsx`

- [x] Replace the hubs' Solid signals with cells that announce changes and
  notices to every watching location, and share the hubs per server process.
- [x] Serve them through the RPC, with idle release and VCS refreshes on
  OpenCode's turn, shell, and VCS events.
- [x] Move the view logic to `views.ts` and the TUI onto `client.ts`.
- [x] Fold the TUI's open and copy helpers into `tui.tsx`, their only user.
- [x] Smoke-test the server part and the client outside OpenCode against this
  checkout: every section filled, `since` short-circuits, notices dedupe.

### Task 2: Add the desktop part

**Files:** Create: `plugins/workflow-status/desktop/gui.tsx`,
`plugins/workflow-status/desktop/gui.css`,
`plugins/workflow-status/desktop/build/`

- [x] Composer pill, Workflow tab, `/workflow` command, and **+** menu launcher,
  with toasts and error notifications for notices and OpenCode's own shells
  among the jobs.
- [x] Build `gui-experimental.cjs` with Vite; it requires only the modules the
  app provides.

### Task 3: Package and deliver

**Files:** Modify: `modules/tooling/ai/shared/plugins.nix`, `.gitignore`,
`plugins/workflow-status/README.md`

- [x] Build the plugin with `buildNpmPackage`: tsc, the tests, then Vite.
- [x] Pass the gate, deliver, and switch asus: delivered as `901cfc6b`, home
  generation 132.
- [x] Answer `state` as plain JSON. A private `opencode serve` showed the
  delivered server part failing OpenCode's output check
  (`rpc.invalid_output`, "Expected JSON value"): the collectors leave fields
  `undefined`, which the stand-in harness had let through. Checked against a
  private server before delivering the fix.
- [ ] Open the desktop app on a session in this repository: the pill shows, and
  the Workflow tab lists every section; the TUI's sidebar and panel still
  update.

## Spec changes

None — this graph has no `data/spec/` documents. The plugin's README holds its
parts, views, keys, and sources.

## Verification

- `nix build path:.#homeConfigurations."schlich@asus".config.dotfiles.tooling.checks.opencode-workflow-status`
  builds the package (tsc, the tests in `shared/`, and the Vite bundle) and
  transpiles the TUI part.
- After activation and a reload (`/reload`), `opencode api get /api/plugin`
  lists `dotfiles.workflow-status` with its server, TUI, and GUI features. A
  running service keeps the plugins it loaded until then.
- Without touching the service, a private `opencode serve` loads the installed
  plugin fresh: `POST /api/rpc/workflow-status/state` with
  `location[directory]` set answers the directory's snapshot.

## Out of scope

- A default keybind in the desktop app: `/workflow` and the palette open the tab
  until one is chosen that the app does not use.
- Following a desktop window's server restart for notices: snapshots recover
  through the heartbeat, but notices announced while the event subscription was
  down are missed.

## Key references

Verified anchor points (line numbers as of 2026-12-05):

- `plugins/workflow-status/shared/rpc.ts:56` — `WorkflowStatus`, the RPC
- `plugins/workflow-status/index.ts:41` — `Plugin.define`, the server part
- `plugins/workflow-status/index.ts:100` — `attach`, a location's watch
- `plugins/workflow-status/collect.ts:200` — `cell`, a published value
- `plugins/workflow-status/collect.ts:1138` — `hubs`, the per-process registry
- `plugins/workflow-status/shared/client.ts:70` — `createWorkflowClient`
- `plugins/workflow-status/shared/views.ts:98` — `buildViews`
- `plugins/workflow-status/tui.tsx:129` — `useWatch`
- `plugins/workflow-status/desktop/gui.tsx:123` — `WorkflowPanel`, the
  Workflow tab
- `plugins/workflow-status/desktop/gui.tsx:363` — the composer pill
- `modules/tooling/ai/shared/plugins.nix:65` — `workflowStatus`, the package

[^gui-api]: OpenCode's GUI plugin guide, "One file, two processes" and "Shared
modules".

[^rpc-api]: OpenCode's plugin RPC guide, "Define" and "Subscribe".

[^server-api]: OpenCode's server plugin guide, "Lifecycle" and "Events".

[^jj-graph]: `.opencode/plugins/jj-graph/rpc.ts`, `index.ts`, `tui.tsx`, and
`gui.tsx` in github:schlich/jj-graph.
