---
type: architecture
description: Since 2026-12-06 every delivery goes through one queue on homelab, which stacks the ready changes into a train that the spindle gates once, and the gate runs only on the gate/* refs a train pushes, with one evaluator that never restarts.
generated:
  by: opencode/claude-opus-5.5
  at: 2026-12-06T11:40:00Z
sources:
- id: queue
  resource: tools/autodeliver.nu
  title: The queue, its trains, and how a failed train is split
- id: deliver
  resource: tools/luvus-deliver.nu
  title: luvus-deliver --rev (submit and wait) and luvus-deliver land (the train's top)
- id: gate
  resource: .tangled/workflows/gate.yml
  title: The gate, on gate/* refs, with one evaluator
---

# Delivery queue

On the night of 2026-12-05 the spindle's one slot held eight pipelines at once
and a change waited over two hours. Three causes stacked up:

- **Gates nobody used.** The gate ran on every push of a `push-*` bookmark and
  of `luvus/*`, so review pushes, abandoned bookmarks, the retired luvus lane,
  and changes whose base had moved all took the slot. The nightly
  `remote-checks` run, scheduled at 03:00 local, sat ahead of the gate for most
  of an hour.
- **Racing deliveries.** Sessions ran `luvus-deliver --rev` side by side. Each
  gated its change on the `main` it saw; whichever landed first sent the others
  back through the gate at the end of the queue, and their final push of `main`
  was refused. autodeliver meanwhile had stalled behind one failed change, and
  rebasing a change it had not tracked was refused as immutable.
- **A slow gate.** A run took about 16 minutes, 11 of them evaluating
  `gateChecks` with one evaluator capped at 6 GiB. It restarted after nearly
  every host-sized attribute and evaluated each host again for the next one. On
  asus that took 256 seconds, against 130 seconds and under 7 GiB for one
  evaluator that keeps what it evaluated.

What changed:

- **One queue.** homelab's autodeliver is the only deliverer. A change is queued
  when pushed as its `push-*` bookmark with the trailer `Deliver: auto`;
  `luvus-deliver --rev` adds the trailer, pushes, submits with
  `autodeliver submit` (over ssh from asus), and waits until `main` holds the
  change. Each pass stacks every ready change, oldest first, onto `main` in
  homelab's checkout and runs `luvus-deliver land` for the top. One train runs
  at a time, so the gate always judges exactly what `main` becomes, and one gate
  covers the whole train. Change IDs survive the rebase, so the submitter sees
  its change in `main`.
- **Failures stay small.** A change that conflicts with those ahead of it, is
  undescribed, or sits on another branch's commits is left out and marked
  failed. A failed train of several is not blamed on any change: the next trains
  carry one change each until one passes. A failed change waits until it is
  pushed again or `autodeliver retry`; the rest still go. A failed train is
  undone with `jj op restore`, so the queue's checkout always starts from what
  the knot holds.
- **The gate runs only for trains.** `gate.yml` matches `gate/*`, which only
  `luvus-deliver land` pushes; `gate-guarantees` and the `tangled-gate` check
  hold it to that. `push-*` stays in its trigger until every host's
  `luvus-deliver` pushes `gate/*`, because the one delivering this change still
  waited on `push-*`. `remote-checks` and `checkmate` run only by hand
  (`checkmate` also on pull requests).
- **One evaluator that keeps its work.** The gate's `--eval-max-memory-size`
  rose from 6144 to 8192 MiB in a 10 GiB guest, so it never restarts.

Rejected: gating on homelab's host instead of the spindle's microVM (more memory
and no copying into a fresh store, but it gives up the spindle as the record of
what passed, and was not needed for the halving above); raising the guest's
memory (homelab has 15 GiB for everything it runs); several evaluators (each
would evaluate the hosts again within the same 10 GiB); removing the duplicate
host evaluations from `gateChecks` (one evaluator shares them anyway); deleting
the `luvus/integration` mode from `luvus-deliver land` (its cases test the
verdict and mitigations, and the gate no longer runs on that branch, so a
delivery of it is refused up front); cancelling superseded pipelines (cancelling
needs the owner's AT Protocol session, and with one queue none are superseded).

It extends [jj delivery](jj-delivery.md).
