---
type: architecture
description: Why a ship on a host whose autopilot does not deliver delivers at once, so no merge waits in a luvus/integration branch that nothing on that host pushes.
generated:
  by: claude-code/opus-5.5
  at: 2026-12-05T06:20:00Z
sources:
- id: ship
  resource: tools/luvus-ship.nu
  title: luvus-ship, which merges and, where no autopilot delivers, delivers
- id: user
  resource: den/aspects/users/schlich.nix
  title: which host's autopilot merges the dotfiles checkout
- id: agents
  resource: AGENTS.md
  title: Delivery
---

# Deliver on ship

*Superseded on 2026-12-06 by [jj delivery](jj-delivery.md): `luvus-ship` and
`luvus/integration` are no longer part of delivery.*

## Decision

Every host keeps its own `luvus/integration` branch, and only GitHub's copy is
shared. A merge into a host's branch counts once it is pushed, so each merge has
to reach a delivery on the host that made it:

- On a host whose autopilot delivers (homelab, `services.luvusDeliver`), the
  autopilot merges finished tasks and delivers them once the branch is quiet, as
  before.
- On any other host (asus), `luvus-ship` merges `origin/main` into
  `luvus/integration` when the branch lacks it, merges the task, and runs
  `luvus-deliver` in the same run. `--merge-only` stops after the merge.
- Only the delivering host's autopilot lists the dotfiles checkout in
  `autopilot.repositories`. The other hosts' autopilots watch task dependencies
  only.

The two hosts can both push. A push to `luvus/integration` or `main` is never
forced, and `main` takes only a fast-forward that the spindle's gate passed. If
two hosts race, one push is refused, and that ship stops with what to do.

Owner's decision, 2026-12-05.

## Why

On 2026-12-04, `luvus-ship` on asus merged t99 into asus's own
`luvus/integration` and stopped there, as it did on any host without a delivery
unit. homelab never reads asus's branch, so nothing on either host would push
it. It waited there until a session comparing the branches found it and
delivered it by hand. asus's autopilot log shows that most dotfiles work ships
from asus, so this could happen with any ship there.

## Rejected alternatives

- **homelab as the only merger** — `luvus-ship` would refuse to merge on asus,
  and every dotfiles task would go through homelab's board. That makes
  `luvus/integration` single-writer but moves day-to-day shipping off the
  laptop, where most sessions run.
- **Delivering from both autopilots** — the schema allows one delivering host
  (`luvusDeliver`). Two quiet-period timers would race for every landing.
- **Rex as the shared state** — Rex keeps terminal sessions on the server that
  made them and shares only a home server's host list and shortcuts. It holds no
  Git branch, and `REX_HOME` does not change which server a command reaches. Rex
  stays the place long jobs run (`job-log --rex`).

## Consequences

- A ship on asus waits for the spindle's gate like a hand-run `luvus-deliver`,
  so run it as a `job-log` job, as `AGENTS.md` says.
- Tasks that luvus workers finish on asus's board without `luvus-ship` stay at
  `done`, unmerged, where the board shows them. Before, asus's autopilot merged
  them into a branch nothing pushed.
- Delivery from asus still prunes worktrees that `main` holds. An empty task
  worktree whose branch sits on the delivered commit is removed with them.
- Pruning deletes the task worktree a ship started in. So `luvus-ship` changes
  to the main checkout before delivering, and `luvus-deliver` works from there
  and prunes last, after the canary, the ledger, and the host report (t101).
  Before that fix, t102's delivery landed but then failed on its missing working
  directory. A delivery started by hand inside a worktree that `main` holds
  leaves pruning for later and prints what to run.
- With two hosts delivering, a host's `luvus/integration` is often behind
  `main`. The autopilot delivers only a branch with commits `main` lacks (t104).
  Before that, homelab delivered its stale branch as an empty merge of `main`
  (`7f2f9a35`), and the push collided with asus's t101 delivery.

## Key references

Verified anchor points (line numbers as of 2026-12-05):

- `tools/luvus-ship.nu:115` — `bring-in-main`
- `tools/luvus-ship.nu:156` — `deliver_here`
- `den/aspects/users/schlich.nix:52` — `autopilot.repositories`
