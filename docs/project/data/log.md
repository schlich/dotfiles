# Project Update Log

The history of this workspace, newest first. The `ship` skill appends a dated
group on every release; any skill that creates or retires a document adds a line
to the current day's group.

## 2026-12-06

- **Delivery**: Recorded [Delivery queue](architecture/delivery-queue.md). Every
  delivery goes through homelab's autodeliver, which stacks the ready changes
  into one train gated once; `luvus-deliver --rev` submits and waits. The gate
  runs only on the `gate/*` refs a train pushes and evaluates without restarting
  (about half the evaluation time); `remote-checks` and `checkmate` run only by
  hand.
- **Agents**: The one OpenCode server runs on homelab, as OpenCode's shared
  service, published on the tailnet at `https://homelab.TAILNET:4096` for the
  desktop app on asus (paired with `opencode pair`); the `opencode-server` user
  unit every home ran is gone.
- **Architecture**: Recorded [jj delivery](architecture/jj-delivery.md): a jj
  change, pushed as its `push-*` bookmark, is the unit of delivery, through
  `luvus-deliver --rev` or homelab's autodeliver; `luvus-jj`, `luvus-ship`,
  `luvus-task-start`, and `luvus-autopilot` are gone, and the gate no longer
  runs on `luvus/*`. It supersedes luvus jj workspaces and Deliver on ship.
- **Delivery**: Pinned the spindle guest's NixOS label, so homelab's staged
  switches no longer restart the spindle and cancel the gate it is running.
- **Tooling**: Removed the `honeycomb-census` flake check and its baseline.
- **Agents**: Removed Luvus itself: its flake input and package, its server and
  Luvus Web on homelab (the `luvusWeb` service fact), the Rex bridge, the Claude
  Code hook, OpenCode's session plugin, Codex's hooks and skill, and its
  multiplexer layer in the input stack. `luvus-issue` moved to
  `modules/programs/vcs/delivery/issues.nix` (options `dotfiles.issues`);
  `luvus-deliver` and `luvus-issue` keep their names. Deprecated [Rex
  integration in Luvus](features/rex-luvus.md).
- **Delivery**: autodeliver tracks a change's `push-*` bookmark before
  delivering it, so `luvus-deliver` may rebase it, and delivers newer changes
  past one that failed instead of stalling; `autodeliver retry` forgets a
  failure.
- **Tooling**: `job-log` closes finished Rex job terminals before the `jobs`
  session reaches Rex's 64-window limit.

## 2026-12-05

- **Desktop**: Replaced JabRef with the command-line reference manager `pubs`
  (t139), dropping t138's Chrome native-messaging host and force-installed
  JabRef extension.
- **Desktop**: JabRef takes references from Google Chrome in one click, as
  Zotero Connector does (t138): Chrome policy force-installs the JabRef browser
  extension and `/etc/opt/chrome` registers the `jabrefHost.py` native-messaging
  host that nixpkgs' `jabref` ships only for Firefox.
- **Delivery**: Retired the GitHub delivery gate (t44): `.github/rulesets/` and
  `luvus-deliver`'s nixbot path are gone, so the spindle's `gate` is the only
  gate and GitHub only mirrors `main` ([cutover
  plan](plans/20261205-tangled-forge.md)).
- **Tooling**: `watch-job` and `ci-trace` share one reader of a job's record,
  owner, and outcome (`scripts/watch-job/job-files.nu`, t135), so ci-trace asks
  Rex whether a job's runner lives, as the Monitor does.
- **Tooling**: Added `ci-trace` (t134), a live trace timeline of every job's OSC
  7501 status reports, served by http-nu as a Datastar app ([Live trace timeline
  of jobs](features/ci/ci-trace-live.md)).
- **Delivery**: Switched homelab's Tangled knot and spindle from public
  Tailscale Funnel to private tailnet-only Tailscale Serve (with
  `http.block_private_addresses = false`, `server.dev = true`, and
  `IDRESOLVER_DEV=1` for MagicDNS) and stopped forcing `tangled` onto unstable
  `nixpkgs` so `hydrant-ffi` builds without `AWS_LC_SYS_USE_SYSTEM=1`.
- **Tooling**: The root `.prekignore` skips hook discovery under `templates/`
  (t126), so the dotfiles checks no longer run either scaffold's local hooks.
- **Delivery**: Prepared the move to a self-hosted Tangled knot and spindle
  ([Tangled trunk](architecture/tangled-trunk.md), [cutover
  plan](plans/20261205-tangled-forge.md), t113). GitHub becomes a mirror of
  `main` after registration and a passing spindle run.
- **Tooling**: Replaced `jjui` across the Home Manager VCS config, Niri session
  and JJ dashboard launchers, flake devShell and apps, and agent instructions
  with `jj-shape tui` (`jj shape tui`) from the `jj-graph` input (t42). Ported
  the Bombadil keymap and Ghostty mode-hint checks to `jj-shape tui`, moved them
  into the landing gate, and removed `modules/tooling/keymap-checks/remote.nix`.
- **Tooling**: The workflow-status plugin moved into jj-graph
  (`github:schlich/jj-graph`, `.opencode/plugins/jj-graph/workflow/`), and
  `plugins/workflow-status` is gone (t117). OpenCode's jj-graph plugin entry now
  carries the workflow views, with their programs named by store path through
  `opencode-plugin.withWorkflowTools`. Its CI section groups checks under one
  heading per reporter, worst first, and folds passed and skipped checks into
  one row per group.
- **Delivery**: The `iwe-project-graph` flake check gates this graph (t116):
  normalize must be a no-op, schemas must validate, no link may break, and every
  document under a hub's directory must be included. It found [plans](plans.md)
  and [bugs](bugs.md) including none of their 18 documents, their links stacked
  on consecutive lines; they now have one link per paragraph.
- **Tooling**: Updated Rex from snapshot to stable 1.0 (`1.0.1`), added
  `rex-attach` (`github:nivox/rex-attach`), and integrated Rex into Luvus ([Rex
  integration in Luvus](features/rex-luvus.md)): a `REX` sidebar dock,
  `bottom-right` bar widget, `luvus-rex` event watcher, and pane actions for
  attach, capture, port forwarding, and closing blocks across local and remote
  `dotfiles.rex.hosts`.
- **Delivery**: GitHub issues become luvus tasks (t107). `luvus-issue N` claims
  an issue (assignee, `in-progress` label, a comment) and starts an OpenCode
  worker on the `jj-graph-workflow` skill, jjr's six-phase lifecycle through
  jj-graph's dry-run tools; homelab's `luvus-issue sync` claims issues labelled
  `agent-ready` for the autopilot, which now starts a task with the agent its
  `agent NAME` note names. OpenCode takes jj-graph's plugin from the flake, and
  `jjr.verify-command` is `prek run --all-files` in this repository.
- **Terminal**: Updated [marimo notebooks in Rex](features/rex-notebooks.md) for
  the marimo host protocol
  ([marimo#12224](https://github.com/marimo-team/marimo/pull/12224)). Packaged
  marimo now tracks upstream `main` with host API extensions, Rex loads a
  server-side `marimo_host_record` action, and `notebook open HOST:PATH` bridges
  remote edit servers into local `$XDG_STATE_HOME/marimo/hosts-v1` discovery via
  `notebook-bridge`.
- **Tooling**: `job-log` jobs survive a harness restart (t98, replacing the
  `job-unit` draft of t36). Where Rex runs, a job now runs by default in a
  kept-open Rex terminal whose program, `job-runner.nu`, writes the log, the
  status reports, and the outcome itself, instead of a follower inside the
  Nushell MCP server that died with it. A closure that needs the session's
  variables or commands stays a session job, and says so; `--memory-max` caps a
  job's memory in its own systemd scope, and `watch-job` asks Rex whether a
  job's runner still runs.
- **Tooling**: Planned and built [a desktop part for the workflow-status
  plugin](plans/20261205-opencode-workflow-status-desktop.md). A server part now
  collects, and the TUI and the desktop app read it over the plugin's RPC; the
  desktop app shows a composer pill and a Workflow tab. Delivered to asus, with
  a follow-up that answers the RPC in plain JSON; it awaits a try in the desktop
  app.
- **Architecture**: [Deliver on ship](architecture/deliver-on-ship.md). On a
  host whose autopilot does not deliver (asus), `luvus-ship` now merges
  `origin/main` in, merges the task, and delivers in one run. Only homelab's
  autopilot merges dotfiles tasks on its own. A ship on asus had left t99 merged
  in asus's own `luvus/integration`, where nothing would push it.
- **Bug**: [iets cannot unpack .zip
  inputs](bugs/iets-cannot-unpack-zip-inputs.md). `luvus-deliver`'s host listing
  fails on locked GitHub `.zip` inputs that are not in the store yet.
- **Delivery**: `luvus-deliver` works from the main checkout and prunes last
  (t101). Pruning had deleted the worktree a delivery ran from, so the steps
  after it failed and the canary check could be skipped ([Deliver on
  ship](architecture/deliver-on-ship.md)).
- **Delivery**: the autopilot delivers only a `luvus/integration` with commits
  `main` lacks (t104). homelab had delivered its stale branch, which asus's
  deliveries had passed, as an empty merge.
- **Delivery**: `luvus-ship` and `luvus-deliver` declare `main` with `--env`
  (t105). Nushell restores a script's starting directory when `main` returns, so
  a ship whose worktree pruning had deleted exited 1 after a delivery that
  succeeded. A delivery started in the integration worktree prunes again.

## 2026-11-26

- **Terminal**: Prepared [marimo notebooks in Rex](features/rex-notebooks.md).
  `notebook open` serves a repository's notebooks from a Rex terminal on asus or
  homelab, in the project's Python environment, and opens them in the browser on
  asus, through `rex forward open` for homelab. The change awaits validation and
  delivery.

## 2026-11-24

- **Tooling**: jj-graph's normalizer moved, with its history, to
  github:schlich/jj-graph as `crates/jj-shape`, and its feature, both plans, and
  the normal-form decision moved with it. This repository takes it from the
  `jj-graph` flake input, and jj runs it as `jj shape`.

## 2026-11-23

- **Homelab**: Configured private Gerrit with tailnet sign-in and Git over
  HTTPS. Activation awaits delivery.
- **Tooling**: Packaged the upstream Jujutsu description generator and added the
  `jj ai-describe` alias. It asks Claude Code (Haiku by default) instead of
  `llm`, so a Claude subscription covers it without API keys.
- **Version control**: Configured KDiff3 for `jj resolve` to show the common
  ancestor, both sides, and the editable merge result together.
- **Architecture**: [Delivery risk](architecture/delivery-risk.md) no longer
  holds a delivery for approval. A high-risk verdict names mitigations that run
  in its place: secret recipients, ruleset guarantees, the boot menu's rollback,
  the changed classifier's own verdict, and canary first, which waits for
  homelab to deploy the commit before any other host switches.
- **Delivery** adds live GitHub check states and nixbot attribute progress to
  `luvus-deliver` and `watch-job`.
- **Architecture**: [luvus jj workspaces](architecture/luvus-jj-workspaces.md).
  In a repository colocated with jj, each luvus task worktree is a jj workspace
  on the task branch, and `luvus-jj sync` moves that branch before the gate;
  this repository's tasks make their changes with jj again.
- **Architecture**: [Embedded server
  homes](architecture/embedded-server-homes.md) records homelab's home moving
  into its system, so the canary deploys it; [Configuration
  factory](architecture/configuration-factory.md) keeps standalone homes for
  workstations.

## 2026-11-21

- **Retired**: [Reactive CI and Nix dashboard](features/ci/ci-nix-dashboard.md).
  homelab stops serving it on the tailnet's 8443, and its source and its two
  checks are removed; Fieldnotes' CI panel covers the same view.
- **Architecture**: [Delivery risk](architecture/delivery-risk.md) no longer
  asks Jev. `luvus-deliver` stops for approval only on its approval paths, high-
  or critical-risk configuration reaching several hosts, or an unknown reach.

## 2026-11-19

- **Desktop**: Prepared the switch from Hex's upstream flake to the pinned
  nixpkgs `anomaly-hex` release. Home Manager provides the on-demand user unit
  used by the existing Niri shortcuts.
- **Architecture**: [Workaround watch](architecture/workaround-watch.md). A
  flake check now fails on a flake input's package, local build, or
  overrideAttrs that no `dotfiles.nixpkgsWatch` entry covers; entries gain an
  upstream `fix`, and the daily check also asks public caches for upstream's own
  build of an input and FlakeHub for a local build's repository. The timer
  queues a luvus task for each workaround that can go. Twelve workarounds that
  had no entry gained one.

## 2026-11-06

- **Delivery**: Updated every flake input; nixpkgs moved from 2026-10-15 to
  2026-11-03. Landing it took six fixes: hex's package override dropped (fixed
  upstream), the Tangled knot's operator email (a newly required option),
  marimohub patched without an RPATH (patchelf's edit made it segfault),
  tangled's lix flake-compat dropped (Nix 2.34 cannot refetch it, which failed
  nixbot's prefetch), tailscale serve units that wait for tailscaled (asus
  reverted the first switch over t3code-tailscale-serve), and nixpkgs' nushell
  0.116.1 for the MCP server.
- **Workflow**: The update spent most of its hours waiting on builds. Nothing
  built asus's system or home before a switch, so the switch built them on asus;
  flake inputs that follow nixpkgs rebuilt from source; failures surfaced one
  round at a time; and Claude restarts killed job-log jobs.
- **Workflow**: `gateChecks`, the flake checks plus asus's system and home, is
  what the luvus gate and nixbot build, so a closure that fails to build stops
  before delivery and the switch finds it built. fh and jj-starship come from
  nixpkgs' cache, `nix-suite update` passes gh's token to GitHub,
  `luvus-deliver` fast-forwards the local main that tasks branch from, and a
  den-config test requires tailscale serve and funnel units to wait for
  tailscaled (it caught homelab's nixbot-funnel).

## 2026-10-29

- **Desktop**: Prepared Noctalia Minimizer with Niri shortcuts and persistent
  hints; the change awaits validation and delivery.
- **Workflow**: Allow agents to resolve merge conflicts automatically when
  intent is clear, preserving both sides and rerunning checks; ask only for
  ambiguous intent or product decisions.
- **Bug**: [nixbot roots only jj topics](bugs/nixbot-roots-only-jj-topics.md);
  `branches.topics` now matches the `luvus/*` branches nixbot builds.
- **Delivery**: The product page, the nixbot, homelab-builds, and
  session-environment docs, and the pull request template describe the luvus
  gate, `luvus-deliver`, and nixbot instead of `ci land`.
- **Bug**: [The staged switch crashes on socket
  units](bugs/staged-switch-crashes-on-socket-units.md); homelab's dead-man
  reverted `807fe228` when nixbot.socket restarted, and the watch now judges
  units without a restart count or a result.
- **Delivery**: homelab runs the fixed watch since `1860874b`, delivered with
  nixbot's root rule held at `jj-*` so that the old watch could stage it; the
  delivery after it restores `luvus/*`.
- **Architecture**: Recorded [delivery risk](architecture/delivery-risk.md):
  `luvus-deliver` classifies each delivery with Jev and holds a high-risk one
  for the owner's approval of that exact commit.
- **Plan**: [Run the flake checks with Dagger](plans/20261029-dagger-ci.md);
  Dagger 1.0 beta runs `checks.x86_64-linux` locally and as Dagger Cloud Checks,
  beside nixbot and nix-ci.

## 2026-10-27

- **Delivery**: Landed the work left open when this repository moved from jj and
  `ci` to Git and luvus: `nix-fast-build` and a worktree-safe
  `den-inventory-tests` for the luvus gate, luvus's PATH order, niri's
  left-aligned columns and slower scrolling, the keymap fixes, quieter agent
  output, the show-me skill, the Discord digest (off until its secret exists),
  the Cachix cache in CI, the staged switch's TLA+ model, Helix on homelab, and
  Zed's removal. The rest was closed as superseded or stale.
- **Delivery**: [Commute jj-graph's edits of one
  file](https://github.com/schlich/jj-graph/blob/main/crates/jj-shape/docs/plans/20261020-jj-graph-commutation.md)
  done.

## 2026-10-24

- **Architecture**: Recorded [ci opt-in](architecture/ci-opt-in.md): the `ci`
  workflow, its hooks, and its prompt segment apply only where jj's config sets
  `ci.enable`; other repositories use plain jj.

## 2026-10-20

- **Plan**: [Commute jj-graph's edits of one
  file](https://github.com/schlich/jj-graph/blob/main/crates/jj-shape/docs/plans/20261020-jj-graph-commutation.md);
  two changes that touch one file keep their order only when jj cannot move each
  past the other, with mergiraf as an opt-in structural fallback.
- **Delivery**: [Make nixbot's GitHub App and secrets
  declarative](plans/20261019-nixbot-app-declarative.md) done: release
  2026.10.20.3 turned nixbot on at homelab, which builds every push and reports
  `nixbot/nix-eval` and `nixbot/nix-build` on GitHub.

## 2026-10-19

- **Plan**: [Make nixbot's GitHub App and secrets
  declarative](plans/20261019-nixbot-app-declarative.md); `nixbot-register`
  creates the App from the flake's manifest and stores its secrets with agenix
  for homelab.
- **Architecture**: Recorded [host secrets](architecture/host-secrets.md):
  agenix with each host's OpenSSH key, chosen over Clan vars for pull-based
  deploys.

## 2026-10-16

- **Bug**: [The CI dashboard's exploration hid the page behind a GitHub
  tab](bugs/ci-dashboard-exploration-hides-the-page.md); its keyboard actions no
  longer press links that open new tabs.
- **Delivery**: Added Stately's hosted MCP server to shared AI client
  configuration; it is available on `main`.
- **Delivery**: [Reactive CI and Nix dashboard](features/ci/ci-nix-dashboard.md)
  implemented and deployed to homelab with tailnet-only HTTPS access; the live
  `/api/tower` feed returned fresh data.
- **Setup**: Vendored the workspace into the dotfiles repository at
  `docs/project/`; drafted [product](product.md) from the code and captured the
  [configuration factory](architecture/configuration-factory.md) architecture.
- **Onboarding**: Filled Users, Constraints, and Authoring rules in
  [product](product.md) from the setup interview and removed the example
  documents.
- **Architecture**: Recorded [generation
  provenance](architecture/generation-provenance.md): hosts log which commit
  produced each generation beside it, not in the closure.

## 2026-08-01

- **Initialization**: Created the project workspace — [product](product.md) as
  the foundation, with [plans](plans.md), [backlog](backlog.md),
  [milestones](milestone.md), and [someday](someday.md) for work, and
  [features](features.md), [bugs](bugs.md), and [releases](releases.md) for
  delivery.
- **Creation**: Seeded the reference side — [spec](spec.md),
  [codebase](codebase.md), [architecture](architecture.md), and
  [concept](concept.md) — with example documents showing the shape of each type.
