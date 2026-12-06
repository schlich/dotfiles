---
name: jj-graph-workflow
description: Shape and ship a change in a jj repository through jj-graph's tools and jjr's lifecycle. Use when working a GitHub or Tangled issue (luvus-issue briefings point here), when planning how to stack, split, or reorder changes, and before shipping a stack.
---

# jj-graph workflow

jj-graph's tools (`graph`, `dry_run`, `apply_plan`, `recipe`, `triage`,
`verify_stack`, `publish_plan`, and the rest) read the repository with jj's own
libraries and check every history edit against jjr's guardrails. Their own
descriptions say what each takes; this skill says when to reach for which.

The leading word is **plan**: every change to history (`new -B`, `split`,
`squash`, `rebase`, `absorb`, `describe`, `parallelize`, `abandon`, a bookmark
move) goes into a plan with `dry_run`, is read back from the graph that step
leaves, and becomes real only with `apply_plan`. Editing files needs no plan;
`@` is a change like any other and snapshots on the next jj command.

When jj-graph's tools are missing from the session, run the same jj commands
directly and keep the same order of work; the `jj` skill covers the commands.

## Steps

1. **Orient.** Run `jj git fetch`, then `preflight`, `graph`, and `diagnose`.
   Done when you can name where `trunk()` is, which revisions are yours to
   rewrite, and every diagnostic jjr reports, with its fix noted for later.
   Start from the base the repository's instructions name (in the dotfiles
   repository, `trunk()`).

2. **Read the work.** For an issue, read it and the code it touches until you
   can state the change in one sentence and list the files it reaches. When
   the issue is unclear, needs an owner's decision, or is not worth doing,
   say so and stop: on a GitHub issue with `gh issue comment`, and for a
   Tangled issue, which agents cannot comment on, in your last message,
   pushing nothing; the owner reads the session and answers on the issue.

3. **Place it in the lifecycle.** Pick the phase from jjr's six and take its
   recipes from `recipe`:

   | Phase | When | Recipes |
   | --- | --- | --- |
   | 1 Spike | the design is still open | `squash-workflow` |
   | 2 Safety net | you will change code no test covers | `characterization-tests` |
   | 3 Structural prep | a refactor, seam, or schema expansion makes the behavior change small | `tidy-first`, `expand-contract`, `branch-by-abstraction` |
   | 4 Behavior | the fix or feature itself, tests in the same change | `tdd-red-test`, `edit-workflow`, `squash-workflow` |
   | 5 Integrate and verify | several arms, fixups, conflicts | `local-megamerge`, `absorb-fixups`, `extract-shared-primitive`, `resolve-conflict`, `stack-validation` |
   | 6 Activate and converge | a switch flips, an old path goes | `isolate-activation`, `expand-contract`, `post-merge-convergence` |

   Most issues are phase 4, sometimes with a phase 3 change beneath it. Done
   when you know the changes the stack will hold, bottom to top.

4. **Build the stack.** Work the recipe's steps, each history step through a
   plan. Keep the shape jjr reads as healthy: structural changes below
   behavioral ones, tests in the change they cover, an activation switch
   alone on top. Before stacking one change on another, ask
   `assess_dependency`: stack only when the upper change needs the lower to
   build or make sense; otherwise make them siblings. Give each change a
   description as you go (`suggest_name` proposes one). A change that fixes an
   issue ends its description with `Fixes #N`; one that only prepares the fix,
   with `Refs #N`. Done when every change is described and `graph` shows no
   conflicts.

5. **Check it.** `triage` each change and fix what it flags: tangled work goes
   to its own change (`split` with paths), debug code and secrets go away.
   Then `verify_stack`, which runs `jj fix` and the repository's
   `jjr.verify-command` in every revision, and `publish_plan`, which says
   whether each layer is ready. Done when every layer is green and ready.
   `publish_plan`'s forge commands are for repositories that publish from the
   agent; where the repository has its own delivery tool, take only its
   readiness verdict.

6. **Ship.** Follow the repository's own publishing instructions. In the
   dotfiles repository, add the trailer line `Deliver: auto` to the top
   change's description and push it with `jj git push --change TOP`, for
   homelab's autodeliver to gate and deliver; or run
   `luvus-deliver --repo . --rev TOP` as a background job and report its
   outcome.

## Recovery

`apply_plan` returns the operations to undo it with: `undo_apply` with that
`op` and `before` (or no arguments, for the last apply) takes the whole apply
back out and keeps every other workspace's work since. `restore_operation`
rewinds every workspace, and refuses with several unless `allWorkspaces` is
set. To put back one change's earlier version, `evolog` lists its versions
and `dry_run` of `restore --from <commit> --into <change>` previews it.

## Normalizing

To clean up a messy graph, normalize it one stage at a time:
`normalize_start`, then per stage `normalize_preview`, ask the person each
question and pass the answer to `normalize_decide`, then `normalize_apply`.
`normalize_skip`, `normalize_back`, and `normalize_abort` defer a stage, take
out the last one, or take out all of them.

## Guardrails

jjr refuses these, so plan around them: rewriting `immutable()` history or
anything under `trunk()`, `--ignore-immutable`, stacking on a divergent
change, editing a megamerge directly (work in a child and `absorb`), and
writing with raw Git in a colocated repository. Publishing is the shipping
tool's job: push nothing yourself beyond what step 6 names.
