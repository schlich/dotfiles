---
type: architecture
description: Since 2026-12-06 a jj change is the unit of delivery — pushed as its push-* bookmark, gated by the spindle, and moved onto main by luvus-deliver --rev or homelab's autodeliver — and luvus no longer takes part in gating, merging, or delivering.
generated:
  by: claude-code/opus-5.5
  at: 2026-12-06T08:00:00Z
sources:
- id: deliver
  resource: tools/luvus-deliver.nu
  title: --rev, the rebase onto trunk(), and the push-* bookmark
- id: autodeliver
  resource: tools/autodeliver.nu
  title: The timer that delivers changes with the Deliver auto trailer
- id: issue
  resource: tools/luvus-issue.nu
  title: An issue's jj workspace and its agent in Rex
- id: gate
  resource: .tangled/workflows/gate.yml
  title: The gate, on pushes of push-*
---

# jj delivery

From 2026-11-23 luvus gated and merged each task's Git branch into
`luvus/integration`, and jj made the changes. jj moves no branch by itself, so
`luvus-jj` glued the two together: a worktree provider that made each task
worktree a jj workspace, and `luvus-jj sync`, which every gate ran first to
point the task's branch at the workspace's latest change. luvus exposes no hook
for its gate or merge, only for worktrees, so a luvus plugin could not remove
that glue, only repackage it.

The owner chose to take luvus out of delivery instead, in phases delivered one
at a time on 2026-12-05 and 2026-12-06:

- **The change is the unit.** `luvus-deliver --rev REV` rebases a change's stack
  onto `trunk()` when needed, refusing commits another bookmark holds,
  undescribed changes, and conflicts; pushes it as the change's `push-*`
  bookmark, which `jj git push --change` makes and vcs.nix pins; waits for the
  spindle's gate on that exact commit; fast-forwards `main`; and deletes the
  bookmark. The risk verdict and its mitigations are unchanged.
- **The gate runs on `push-*` only.** `gate.yml` no longer matches `luvus/*`,
  and `gate-guarantees` holds it to `push-*`. Branch delivery remains, but
  refuses a branch the gate does not run on.
- **Opt-in autodelivery.** homelab's autodeliver timer delivers a pushed change
  whose description has the trailer `Deliver: auto`, once it has stayed at one
  commit for ten minutes. It replaced `luvus-autopilot`, which watched the luvus
  board.
- **Issues get workspaces, not tasks.** `luvus-issue` makes the colocated jj
  workspace `issue-RKEY` beside the checkout and starts the agent there in a Rex
  session; the agent ships with the trailer.
- **No queue.** `nixpkgs-watch` reports what can go and queues nothing, since
  Tangled issues need an AT Protocol login to write.
- **Removed:** `luvus-jj` and its worktree provider, `luvus-ship`,
  `luvus-task-start`, `luvus-autopilot`, `luvus-auto`, and the
  `honeycomb-census` flake check. luvus stays as the terminal multiplexer and
  agent host; its tasks are no longer part of this repository's workflow.

Phase 4 reached `main` twice: `bd1cc529` is empty, because the working copy sat
on a change that had just become immutable, jj moved the edits to a new change,
and the empty plan change was delivered in its place; `d099e7d1` carries the
work. AGENTS.md now says to `jj new 'trunk()'` after a delivery.

Rejected: a luvus plugin (the provider boundary is the only VCS hook, so it
would keep the sync step); Tangled stacked pull requests as the delivery path
(creating them needs an AT Protocol session agents do not hold); luvus panes or
headless runs on homelab as the issue agents' host (the owner chose Rex);
keeping the luvus board as the nixpkgs-watch queue (the owner chose a report
only); renaming `luvus-deliver` to `deliver` (the classifier's own
`classifier-stricter` check fails a delivery that deletes
`tools/luvus-deliver.nu`).

It supersedes [luvus jj workspaces](luvus-jj-workspaces.md) and [Deliver on
ship](deliver-on-ship.md). Since the evening of 2026-12-06 every delivery goes
through one queue, and the gate runs on `gate/*` refs rather than `push-*`: see
[Delivery queue](delivery-queue.md).
