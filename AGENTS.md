# Repository workflows

## Shell

### Shell conventions

- The user's interactive and configured shell is Nushell. When producing
  user-facing shell commands, scripts, aliases, or templates, use valid
  Nushell syntax.
- Prefer Nushell operations and pipelines for text processing and structured
  data transformations instead of `sed`, `awk`, or similar stream-editing
  commands. Prefer the Nushell evaluate tool to run Nushell commands and
  validate snippets when it is available. Use `nu -c` only when the tool is
  unavailable or validation specifically needs a fresh Nushell process.
- Nushell does not use POSIX backslash (`\`) line continuations. For
  multi-line external commands, put the command and each argument on its own
  line without trailing backslashes.

### Privileged command approval

- When a command needs elevated privileges, request tool-level escalation with
  a user-facing justification so the host presents an inline approval control
  in the current chat session. Do not require the user to leave the session
  to approve it.
- In a shell without a terminal, such as Claude Code's Bash tool, use
  `sudo -A`: `SUDO_ASKPASS` points at sudoplz, which shows the command in a
  dialog and supplies the stored password only on approval.
- Inside the Claude desktop app's sandbox, no-new-privileges defeats
  `sudo`; use `run0 --background= /absolute/path/COMMAND` instead, which
  polkit approves in a dialog. Absolute paths are required: the transient
  unit's `PATH` lacks the NixOS system profile.
- Never pass a sudo password through chat, command arguments, stdin, or
  environment variables. If inline escalation is unavailable, tell the user
  to run the command themselves or enable approval handling in the client.

## Configuration

### Configuration

- This repository is a Nix flake. Keep tooling, shell wrappers, agent assets,
  and workflow enablement declarative through `flake.nix`, `home.nix`, and
  `modules/`.
- Target only `x86_64-linux` for all flake outputs (`packages`, `devShells`,
  `checks`, `formatter`, `apps`, `nixosConfigurations`, `homeConfigurations`,
  etc.) unless explicitly asked to support additional architectures or platforms.
- Preserve the existing modular flake structure. Do not introduce the
  Dendritic Pattern as part of an unrelated change; adopting it requires a
  deliberate architecture migration.
- The active outputs are the system
  `nixosConfigurations.asus.config.system.build.toplevel` and, apart from it,
  the standalone Home Manager configuration
  `homeConfigurations."schlich@asus"`, whose activation package is
  `homeConfigurations."schlich@asus".activationPackage`. Den derives one home
  for each inventory user with `home = true`, named `USER@HOST` as
  `nh home switch` expects (`den/inventory.nix`); each takes its host's
  package set and sees the system as `osConfig`. A user whose
  `homeActivation` is `embedded` (schlich on homelab) gets no
  `homeConfigurations` entry: the Home Manager NixOS module builds that same
  home into the host's system.
- Add user packages in `modules/home/packages.nix`, version-control wrappers in
  `modules/programs/vcs/vcs.nix`, and AI client configuration in
  `modules/tooling/ai/`.
- Ship a program's configuration with the program, not as a file in `$HOME`.
  When it reads its configuration from an environment variable or flag, wrap
  the package with `lib/wrap-with-config.nix` and point it at a store file
  rather than using `home.file`, `xdg.configFile`, or `programs.*.settings`.
  Add each path the wrapper replaces to `dotfiles.retiredHomeFiles` so
  evaluation fails if Home Manager links it again. Do not move such
  configuration to `/etc` for a program that agents run: the Claude Desktop
  sandbox hides host `/etc`, and it shows store symlinks in `$HOME` as owned by
  `nobody`. `docs/architecture.md` has the placement rules and the remaining
  inventory.
- Treat application-owned, self-mutating configuration as runtime state. Do
  not link those files directly from the Nix store. When the locked Home
  Manager module supports `mutableSettings`, use it to apply declared defaults
  through that module's supported merge or overlay while keeping app-owned
  files writable. Otherwise couple immutable defaults to the package with a
  wrapper or command-line override, or use the application's system-level
  configuration layer. Codex 0.2.0 and later supports this merge; keep
  `programs.codex.mutableSettings` enabled for its declared defaults. Home
  Manager may still manage non-mutating skills and context files.
- Use `path:` flake references for local work so new files are included without
  Git staging. For example, `nix build path:.#OUTPUT`. This includes ignored
  files as well; keep generated output and plaintext secrets outside that root.
- Update flake inputs with `nix-suite update [INPUT...]` rather than a bare
  `nix flake update`. It passes gh's GitHub token, so the update neither hits
  GitHub's limit of 60 unauthenticated requests an hour nor leaves inputs on a
  cached revision.
- The flake's inputs are grouped in flakes of at most six under `lib/inputs`
  (`github:schlich/honeycomb`); the root `flake.nix` takes the five top groups
  and says what follows what across them. Modules read an input as
  `inputs.NAME` whichever group holds it. Nix itself names one by its path,
  such as `terminal/shell/xs`; `nix-suite update NAME` and `flake-add --group`
  work that out. Add an input to the group it belongs with, and make a new
  group, not a seventh member, when that one is full. Nix ignores an input
  added to or removed from a group's `flake.nix` until it is named to
  `nix flake update`, so after such an edit run
  `nix flake update GROUP/PATH/NAME`; the `inputs-locked` check fails, with
  that command, when the two disagree.
- Format Nix changes with `nix fmt`. Do not run Nix builds or other build/test
  validation during agent responses unless the user explicitly requests it.
  When explicitly requested, use the smallest relevant build:
  `nix build path:.#homeConfigurations.schlich@asus.activationPackage`
  for Home Manager changes and
  `nix build path:.#nixosConfigurations.asus.config.system.build.toplevel`
  for system changes.

### Configuration factory architecture

- Host files and `den/inventory.nix` describe facts; reusable behavior belongs in focused Den aspects.
- Avoid hostname conditionals. Add a typed profile field and a reusable aspect when a capability is genuinely shared.
- The `master` aspect resolves host facts into behavior. Prefer extending a focused aspect over expanding a catch-all module.
- Inspect the pinned Den API before using schema, aspect, policy, or output features: read it with the Nix MCP server's `flake-inputs` action (`type: ls` or `read`, `query: "den:PATH"`), which resolves the revision in `flake.lock`.
- Every declared host must evaluate. A host whose `policy.criticality` is `disposable` evaluates in `remoteChecks`, which the spindle's nightly `remote-checks` workflow reports without blocking a landing, as do previews of a host with modules it has not adopted yet; every other host gates it through `checks`. Keep policy and aspect metadata machine-readable so affected hosts, risk, checks, and reviewer domains can be identified.
- Do not silently alter boot, storage, filesystem, encryption, swap, or security configuration. These are high-risk changes and generated hardware files remain host-local.
- Never put plaintext secrets in the repository or Nix store. Preserve encrypted inputs and recovery paths.
- Switch the current system only through `system-switch` from delivered `main`: after a delivery as "Applying configuration" describes, or when the user asks. Never use `nixos-rebuild test` or another activation outside it. The canary's own deployment timer (`policy.autoDeploy`) switches homelab on its own, and enabling it for another host is a policy change for the user to request.
- The architecture and safe recovery flow are documented in `docs/architecture.md`.

Repository checks are `nix fmt` and `nix flake check --no-build path:.`. The
flake checks evaluate the workstation and headless systems, and `remoteChecks`
build them, so build either only when explicitly requested because they are
expensive; `nix-fast-build --skip-cached --flake path:.#checks.x86_64-linux`
runs the flake checks, and `path:.#gateChecks.x86_64-linux` the set the luvus
quality gate and the spindle's `gate` workflow build.
`nixos-rebuild switch` is never an agent validation step.

### Workarounds for nixpkgs

- When this repository takes a package from another flake input, builds it
  itself, or overrides it because nixpkgs lags, lacks, or ships it without
  something this configuration needs, declare
  `dotfiles.nixpkgsWatch.<attribute>` in the same module, with `version` set
  to the version the workaround provides and `reason` naming what to remove.
  For an override that patches a package or turns on a feature, set `fix` to
  the upstream pull request or commit whose release ends it. `input` names
  the flake input it comes from (by default the input of the entry's name),
  and `repo` a local build's GitHub repository. Remove the entry with the
  workaround. `modules/home/nix/nixpkgs-watch.nix` documents the options.
- The `nixpkgs-watch-coverage` flake check fails on a workaround nothing
  covers: a flake input's package, a local build of upstream source, or an
  `overrideAttrs`. An entry named for a file (`foo` for `foo-package.nix`)
  covers it; a file whose entry lives elsewhere says `# nixpkgs-watch: NAME`,
  and one that is no workaround says
  `# nixpkgs-watch: not a workaround: REASON`. A flake input of the user's own
  goes in `dotfiles.nixpkgsWatchExempt` with its reason.
- A build warning starting "nixpkgs now ships" means the locked nixpkgs has
  caught up: propose removing that workaround as its own topic.
- The daily timer's report lists, under "Can go now", each workaround that
  can go: when nixpkgs ships it, when nixpkgs' release (or the locked input)
  contains its `fix`, or when upstream's own build of an input that follows
  this flake's nixpkgs is in cache.nixos.org, FlakeHub Cache, or a cache
  upstream's flake.nix declares, and a desktop notification says so once.
  It starts no work; removing one is a topic like any other.
- `nixpkgs-watch` prints the last daily report (open pull requests, ones that
  reached unstable, failures, `related` ones that only mention the package but
  that Jev judged, from the title, to bear on the workaround, and what
  upstream offers: the fix's state, a cached build, a FlakeHub release, a new
  flake.nix); `nixpkgs-watch check` refreshes it. Read it when the user asks
  about a watched package or before updating the nixpkgs input.

## Applying configuration

- When Nix configuration edits are ready to apply, identify whether they affect
  the NixOS system, Home Manager, or both. Apply only changes delivered to
  `main`; others cannot be switched to.
- `system-switch` applies the knot's `main` without sudo through the
  `nixos-switch-main` unit, which polkit lets the user start, and prints the
  switch's output and any failed units. `system-switch HOST` names the host
  it switches and works from any host: elsewhere it runs the switch on HOST
  over ssh. Always name the host; a bare `system-switch` switches whichever
  machine the session runs on, which is not always asus. After
  `luvus-deliver` moves `main`, it ends by listing what each deployed host
  still needs, by store path, with the command that applies it
  (`luvus-deliver hosts` lists it again later). The agent that delivered
  runs the command it gives for asus, `system-switch asus --with-home`, at
  once, without asking, and reports the outcome; a host listed as up to date
  needs nothing. Ask first only when the change needs manual steps
  before activation. A change to boot, storage, encryption, or security
  configuration switches like any other once `luvus-deliver`'s mitigations
  have passed, canary first included. Switch another host only when the user asks.
- The switch is staged: the new system runs without becoming the boot default
  while the host's health checks are watched, and a breach reverts it and
  writes a report under `/var/lib/nixos-switch-main/reports/`. When a switch
  reverts, read that report and `deploy-reverts`, and propose the pre-deploy
  check that would have caught the regression (`docs/delivery/ci-failure-review.md`).
  `deploy-reverts causes` has Jev judge every report's root cause and ranks
  causes by how many reverts a pre-deploy check could have caught; read the
  reports behind the top cause before proposing a check.
  Do not retry a reverted revision without the user's approval.
- homelab is the canary: its inventory policy sets `autoDeploy`, so its own
  `nixos-switch-main-auto` timer stages each landing of `main` through the
  same watch. Its home is embedded in its system, so the timer deploys the
  home too. That timer is configuration, not an agent action; it does not
  authorize an agent to switch any host. A revert there reaches asus as a
  desktop notification; `deploy-reverts --all` on asus lists it.
- Clan can push a landed `main` to a host instead
  (`clan machines update homelab --flake path:.`); it is the same system, and
  the same rules apply: deploy only when the user asks, and only landed
  changes. Clan has no `test` or `dry-activate` goal: every update becomes
  the boot default without the staged watch, so keep it for recovery. Hosts
  opt in with `deploy.enable` in `den/inventory.nix`.
- Create a NixOS generation only when the candidate
  `system.build.toplevel` store path differs from the active
  `/run/current-system` target. If they match, do not switch merely to record a
  source change. asus's toplevel does not contain its home: a Home Manager
  change, `home.packages` included, never needs a NixOS generation there.
  homelab's does, so a home change there is a system change. See
  `docs/architecture.md` for the full policy.
- `generation` says which system and Home Manager generation a host runs,
  which commit each came from, and whether `main` has moved past it. Use it
  to answer what a host is running before proposing a switch or activation.
- A workstation's home is standalone and a server's embedded, as each
  inventory user's `homeActivation` says. On homelab the home is part of the
  system: every switch, the canary timer's and Clan's included, applies it,
  its packages are in `/etc/profiles/per-user/schlich`, `home-activate`
  refuses there, and `system-switch --with-home` only notes the home came
  with the switch.
- On asus, Home Manager runs standalone, apart from the system, so applying a
  change is two steps: `system-switch` for the system, then the home. Clan
  and a plain `system-switch` never apply a standalone home. Apply one with
  `nh home switch`, which builds `homeConfigurations."$USER@$HOSTNAME"` from
  this checkout (`NH_FLAKE`) and needs no `sudo`; prefer `home-activate`,
  which runs it and records the change each generation came from for
  `generation`. `system-switch --with-home` does both from landed main: after
  a successful switch it activates the home from the same commit, so the
  switch after a closure-changing landing always passes it. Outside that,
  activate a home only when the user asks.
  A standalone home's `home.packages` install into `~/.nix-profile`, not
  `/etc/profiles/per-user`.
- `system-switch` refuses to start when the running system still embeds the
  user's Home Manager and main's standalone home is not active yet, because
  that switch would remove every user package (as on asus on 2026-10-19).
  `--with-home` avoids it; if a plain `system-switch` refuses, rerun it with
  `--with-home`.
- Every activation prints dix's package and version changes from the running
  system (`modules/nixos/fleet/closure-diff.nix`), so `system-switch` and Clan
  output include them. When reporting or offering a switch, mention the
  notable changes; `nix-suite diff` builds this checkout's
  system and shows them, but it is a build, so run it only when the user asks.
  `nix-suite last [N]` shows what recent switches changed.

## Version control and delivery

### Version control

- This repository is gated, merged, and delivered as Git branches, driven by
  luvus, and its changes are made with jj. `ci` is set aside here; it stays
  installed for other repositories, so its rules do not apply in this one.
  `dotfiles.tooling.gitWorkflowRepos` lists it, so the jj write guard also
  allows Git writes here and in its worktrees, and ci's context-status hooks
  leave its sessions alone.
- One task, one branch, one worktree. Start a task from the luvus
  orchestration board (`Ctrl+Space o`, or `luvus task add` and then
  `luvus task start ID --agent AGENT`), which creates a worktree on its own
  branch (`luvus/tID`) under `~/.luvus/worktrees/`, or with
  `luvus worktree create BRANCH` for work outside the board. The repository
  is colocated with jj, so luvus-jj's worktree provider (`tools/luvus-jj.nu`)
  makes that worktree a jj workspace too, named after the branch
  (`luvus-tID`), with the branch as a bookmark. Work only in the worktree
  your task owns; never make a task's edits in the `~/Nix/dotfiles` main
  checkout, which other sessions share.
- A Tangled issue is worked with `luvus-issue RKEY` (the issue's record
  key, the last segment of its URL, or the URL itself): it reads the issue
  from the knot, makes the colocated jj workspace `issue-RKEY` on `trunk()`
  under `.workspaces/` beside the checkout, records the claim in a local
  ledger, and starts an OpenCode agent there in a Rex session of the same
  name (`rex-attach --session issue-RKEY` on that host to watch it), whose
  briefing points at the
  `jj-graph-workflow` skill. The agent ships by pushing its top change with
  the `Deliver: auto` trailer, which homelab's autopilot delivers; no luvus
  task or branch is involved. Label an issue `agent-ready` and the
  delivering host's `luvus-issue sync` claims it while fewer than six issue
  workspaces are open; forget a finished one (`jj workspace forget NAME`,
  then delete its directory) to make room. Nothing is written back to
  Tangled: its changes end with `Refs: URL`, and the owner closes the issue
  once they are delivered.
- A task's workspace starts on `luvus/integration` when that holds
  `trunk()` (`main@origin`), so it sees the tasks merged before it, and
  otherwise on `trunk()`, as of the last fetch. Before the first edit, run
  `jj git fetch`; if `trunk()` moved and the task has no changes yet, start
  over on it with `jj new 'trunk()'`, or with `jj new luvus/integration`
  when the task needs work merged there but not yet delivered.
- Give each task the file globs it will touch (`--paths`), so luvus's path
  leases keep two tasks off the same files, and its dependencies (`--deps`)
  when it needs another task's work first.
- Make the task's changes with jj, in small changes with concise,
  descriptive messages (`jj commit -m`, `jj describe -m`), and reshape them
  with `jj split`, `jj squash`, `jj absorb`, or `jj undo` as needed. luvus
  gates and merges the task's Git branch, which jj does not move by itself:
  `luvus-jj sync` points it at the workspace's latest change, finishing a
  described working copy first and refusing undescribed or conflicted
  changes, and each task's gate runs it first. Git still works in the
  workspace as a fallback. Do not rewrite commits that `luvus/integration`
  or another branch already contains, and never push `main` directly.
- Before finishing, check the branch's diff for mixed deliverables, and split
  unrelated work into separate tasks rather than carrying it in one branch.
- Six at a time (`github:schlich/honeycomb`). The repository holds at most six
  open topics (branches `main` does not hold yet), six task worktrees, six
  open tasks on the board, and six luvus workspaces open in its checkouts; a
  branch runs at most six commits ahead of `main` before it is delivered or
  split. The limits are this repository's own: other projects' tasks and
  workspaces do not count against them. Run `honeycomb comb` before
  starting a task. When a count is at six or more, do not start another on
  your own initiative: finish, park, or drop one first. When the user asks
  for the new task anyway, start it and say in the first reply which counts
  are over.
- The three ways to move through the repository stay apart: between topics
  (left and right), along one topic's commits (up and down), and into a
  commit's files or out to the other worktrees (in and out).
- The jj workspaces under `.jj-workspaces/` and their topics predate the
  move to luvus. Leave them alone unless the user asks: they hold earlier
  work, some of it the user's.

### Delivery

- A task's quality gate is the repository's `gateChecks`: the flake checks
  plus the system and home asus switches to after a delivery and the
  homelab system its canary timer stages. Create tasks
  with `--gate "luvus-jj sync && nix-fast-build --skip-cached --no-nom --eval-workers 3 --eval-max-memory-size 3072 --flake path:.#gateChecks.x86_64-linux"`,
  or `--gate "luvus-jj sync && prek run --all-files"` for documentation-only
  work. luvus runs the gate with `sh` in the task's worktree, so a task
  cannot pass with its branch behind its workspace. The
  worker limits keep evaluation within asus's memory: with the default
  eight workers, the two closures pushed one gate past 10 GiB. Let a
  failing gate run to the end: it reports every failed attribute at once,
  so one round of fixes covers them all.
  `luvus task done ID` runs it; a failure holds the task at `review` with the
  output saved on the task. Run `prek run --all-files` before marking a task
  done either way.
- `luvus task merge ID` merges a done task's branch into `luvus/integration`
  in luvus's own integration worktree, one task at a time. A conflict aborts
  the merge and marks the task `blocked`: in the task's workspace, rebase it
  onto the integration branch (`jj rebase -b @ -d luvus/integration`),
  resolve the conflicts jj records, rerun the gate, and merge again.
  Resolve conflicts automatically when the intended result is clear; preserve
  the changes from both sides and rerun the relevant checks. Ask only when
  resolving the conflict requires a product decision or unclear intent.
- `luvus-deliver` delivers `luvus/integration` to `main`. It first works
  out the delivery's risk, which `luvus-deliver risk` previews: from Den,
  which hosts each changed file reaches, and from the paths it changes.
  Then it pushes the branch to the knot, waits for the spindle's `gate`
  workflow to succeed on that exact commit, fast-forwards `main` to it, and
  pushes `main` to the GitHub mirror. Tangled has no branch protection, so
  `luvus-deliver` is what guards `main`: never push `main` by hand, never
  force-push to the knot, and never merge a pull request on tangled.org
  (`docs/delivery/tangled.md`). It waits for homelab to build, so run it as a `job-log` job, which runs
  in a Rex terminal and survives a harness restart as long as its closure
  names no session variable (`job-log LOG --cwd DIR { luvus-deliver }`;
  the result's `mode` is `rex`). When
  `luvus/integration` no longer contains `origin/main`, merge `origin/main`
  into it first.
- `luvus-deliver --repo WORKSPACE --rev REV` delivers a jj change and the
  stack beneath it without a luvus branch: it rebases the stack onto
  `trunk()` when needed, pushes it as the change's `push-*` bookmark for the
  gate, and deletes that bookmark once `main` holds it. It refuses a stack
  with commits another branch holds, undescribed changes, or conflicts; the
  risk verdict, mitigations, gate wait, and mirror are the same.
- Gating, merging, and delivering run themselves; the user has authorized
  this standing path, so a finished task needs no request to deliver it.
  From a finished worktree, run `luvus-ship --task ID` as a `job-log` job,
  adding `--memory-max 10G` so its gate build cannot push asus out of memory:
  it runs prek, `luvus-jj sync`, and the gate, merges exactly the commit
  the gate passed into `luvus/integration` (aborting on a conflict), and
  marks the task done with a note naming both commits. On a host whose
  autopilot does not deliver (asus), it then delivers as well: it merges
  `origin/main` in when needed and runs `luvus-deliver`, so no merge waits
  in a branch nothing there would push (`--merge-only` stops after the
  merge). A failure stops it with the step and what to fix;
  rerun it afterwards. Only homelab's autopilot (`luvus-autopilot`,
  `services.luvusAutopilot`) merges every gated task that luvus
  workers finish (`done`) in that checkout; asus's watches task
  dependencies only. With
  `services.luvusDeliver`, homelab's starts `luvus-autodeliver.service` once
  `luvus/integration` has been quiet for ten minutes. That runs
  `luvus-deliver` with its mitigations, merging `origin/main` in first when
  needed, then removes the delivered tasks' worktrees; homelab's canary
  timer deploys the result. It never retries a commit whose delivery failed,
  never resolves a conflict, and sends a desktop notification on each
  delivery or failure. `luvus-ship --deliver` starts the delivery at once.
  When `luvus/integration` has nothing to deliver, the same unit delivers
  jj changes that opt in: a change pushed with `jj git push --change` whose
  description ends with the trailer `Deliver: auto` is delivered with
  `luvus-deliver --rev`, oldest first, once quiet for the same ten minutes.
  So an agent finishing a jj change describes it with that trailer, pushes
  it, and leaves the rest to homelab; a change pushed only for review lacks
  the trailer and is never delivered.
  `luvus-autopilot pause` stops all of it; `luvus-autopilot status` shows
  the backlog of tasks done before it took over, which it leaves alone, and
  `luvus-autopilot log` the actions it took, with the commits before and
  after each. Each delivery's output is under
  `~/.local/state/luvus-autopilot/logs/`; follow one with `watch-job LOG`.
  The autopilot switches no workstation: asus takes a delivery at its next
  `system-switch --with-home`, run when the user asks or after a delivery
  an agent on asus made.
- A user request to publish or deliver authorizes the whole path: gate,
  merge, `luvus-deliver`, and the switch "Applying configuration" describes.
  A high-risk delivery never waits for the owner. It changes `secrets/`,
  `hosts/`, the spindle's workflows, or the classifier itself, reaches several hosts
  through configuration `den/model/policy.nix` rates high or critical, or
  reaches hosts that cannot be worked out. Its verdict names the mitigations
  that run in its place. Before the push: `secret-recipients` (every age file
  is declared and encrypted to exactly its declared keys), `gate-guarantees`
  (the `gate` workflow still runs on every push of `luvus/integration` and
  of jj's `push-*` bookmarks, and builds `gateChecks`), `boot-rollback` (a changed host's
  boot menu keeps earlier generations), and `classifier-stricter` (the
  changed classifier judges the delivery too). After `main` moves:
  `canary-first`, which waits until homelab has staged the commit and made
  it its boot default. A failed mitigation fails the delivery like a failed
  check: fix it on a task branch and deliver again. When `canary-first`
  fails, `main` has moved, but switch no other host to it; fix forward. Each
  verdict and its mitigations' outcomes are kept in
  `~/.local/state/luvus-deliver/risk.jsonl` for review after landing, and a
  high-risk landing sends a desktop notification. A failed gate, CI run,
  mitigation, or unresolved merge conflict stops delivery and is reported.
- Once `main` moves, `luvus-deliver` runs `honeycomb prune --yes` itself: it
  deletes every branch `main` holds with its worktree and jj workspace,
  removes worktrees left on no branch at a delivered commit, and releases
  the leases finished tasks still hold. It keeps a worktree with uncommitted
  work, or one a live agent or open task uses, and says which it kept; finish
  or discard those by hand. `honeycomb prune` lists what is left at any
  time. `honeycomb comb` also counts stray changes: jj changes off `main`
  that no bookmark or workspace leads to, such as a commit made in the shared
  checkout. Give each a task or abandon it; never leave one. Then offer to archive the session
  in the same turn: in the Claude desktop app, end the turn with the
  wrap-up's `archive` action as the first button; elsewhere, say in one line
  that the session can be archived. Archive only on the user's click or yes.
- The Tangled knot on homelab (`origin`, `docs/delivery/tangled.md`) hosts
  `main`, `luvus/integration`, and any branch pushed for review; its
  repository is `schlich.tngl.sh/dotfiles` on tangled.org, and
  `hosts/homelab/tangled.nix` names its URLs and DIDs. Open a pull request
  on tangled.org from a task branch when the user wants review, but deliver
  through `luvus-deliver`, never Tangled's merge button. GitHub
  (`github` remote) is a read-only mirror of `main` that `luvus-deliver`
  pushes; nothing builds, gates, or merges there.
- The Tangled spindle on homelab is the gating CI. Its `gate` workflow
  (`.tangled/workflows/gate.yml`) builds `gateChecks.x86_64-linux` on every
  push of a `luvus/*` branch or a `push-*` bookmark (what
  `jj git push --change` makes) and on pull requests, in a microVM that reads
  homelab's cache and imports what it builds into homelab's store, which
  homelab's cache serves to asus. `checkmate.yml` checks formatting beside
  it, and `remote-checks.yml` builds `remoteChecks` (the headless system,
  the desktop system, the desktop's primary home, disposable hosts) nightly;
  both report and gate nothing. asus's system and full home and homelab's
  system gate delivery through `gateChecks`: a closure that fails to build,
  homelab-only packages included, stops at the gate rather than at the
  switch or the canary, and the switch after a delivery finds it already
  built. Add a check by adding a flake check. Follow runs on the
  repository's Pipelines page on tangled.org.
- Dagger (`docs/delivery/dagger.md`) runs the same `checks.x86_64-linux` in
  containers with a cache keyed by content, with `dagger check`, locally or
  on Dagger's Cloud Engines. It reports and gates nothing.

### Continuous integration and merge-conflict policy

Keep active work continuously integrated: start each task from
`trunk()` or `luvus/integration`, rebase a long-running task onto
`trunk()` (`jj rebase -b @ -d 'trunk()'`) when it falls behind or
conflicts, and never let two concurrent actors share one worktree. luvus's merge gate integrates finished tasks one at a time in its
own worktree, and `luvus-deliver` moves `main` only to a commit the
spindle's gate passed.

Resolve merge conflicts automatically when the intended result is clear,
preserving the changes from both sides. When `luvus task merge` reports a
conflict, resolve it in the task's worktree, rerun the relevant checks and
gate, and merge again. Ask the user only when the resolution requires a
product decision or the intended behavior is unclear; keep the task
`blocked` until that decision arrives.

Order dependent work with task dependencies (`--deps`): a dependent task
waits until its dependency is merged into `luvus/integration`. Keep
unrelated, conflict-free work in separate tasks.

## Agents

### Agents

- Use the `trunk-triage` agent (GPT-5.6 Luna) only for read-only repository
  status, pipeline and pull request summaries, and formatting-only fixes.
- Escalate configuration edits, conflicts, failed validation, Git mutations,
  forge writes, and delivery decisions to the primary agent.
- Hand work between agents with luvus (`luvus agent prompt`, `read`, `keys`,
  and `fork`), and coordinate parallel tasks on its orchestration board.
- Do not inspect `/nix/store` routinely. Prefer workspace files and Nix MCP
  package, option, and documentation queries; inspect the store only for an
  explicit user request, a specific path reported by a failure, or necessary
  source from an exact pinned flake input. Read those through the Nix MCP
  server's `flake-inputs` and `store` actions rather than shell or file
  tools.
- Foreground Bash is denied in Claude Code, so shell work arrives as Nushell
  MCP evaluations. A hook that guards or records shell commands must match
  `Bash|mcp__.*nushell__evaluate` and read `tool_input.input` as well as
  `tool_input.command`; one that tracks background work must also match
  `Monitor`, whose result carries `taskId`. A PreToolUse `Bash` matcher
  also gets Monitor commands, but as Bash calls it cannot allow, so a
  guard that allows any Monitor command must name `Monitor` too.
- In Antigravity ACP (`agy_acp_server`), never let long-running commands spill
  into `run_command`'s built-in background `task-*` tracker: an ACP restart
  leaves that `task-*` permanently `RUNNING` across `session/load` and hangs
  subsequent turns. Launch long commands detached via `systemd-run --user` or
  `job-log --rex` so `run_command` exits immediately.
- Keep provider-neutral agent skills under `.agents/skills/`. Keep Copilot
  plugins, hooks, and plugin-bundled agent definitions under `copilot/`, and
  wire client exposure through `modules/tooling/ai/`.
- Run sessions for this repository locally, through Remote Control, or over
  SSH on a host with the same agent configuration. Do not start or hand off
  a cloud session for it: cloud sessions cannot reach this machine's luvus
  server or activate a host. See `docs/agents/claude-session-environments.md`, which
  also covers SSH failures inside a sandboxed local session.

### User-visible progress

- Run routine inspection and formatting without dedicated updates. Do not run
  build or test validation unless the user explicitly requests it.
- Do not name skills, tools, commands, or repository policies merely to show
  compliance.
- For routine multi-step work, provide one short outcome-oriented update before
  starting. Add another only for a material result, decision, blocker, or
  long-running status.
- Mention an exact command only when the user asks, it fails, produces an
  unexpected change, requires approval, or materially affects the result.
- Group routine formatting and checks under “Validating the change.”

## Project memory

`docs/project/` is this repository's project graph, vendored from
[iwe-org/dev-workspace](https://github.com/iwe-org/dev-workspace): product,
plans, features, bugs, specs, architecture, and releases as an IWE graph under
`docs/project/data/`. Its operating manual is `docs/project/AGENTS.md`; run
`iwe` commands from `docs/project/`, where keys start at `data/`.

- At the start of a session that plans, builds, or ships repository work, read
  `docs/project/data/product.md` and the active plans in
  `docs/project/data/plans.md`, then follow `docs/project/AGENTS.md` to record
  the state change before the session ends.
- Its workflow skills (setup, explore, plan, implement, verify, ship, weekly)
  stay in `docs/project/.claude/skills/`: they are specific to this graph, so
  they are deliberately not provider-neutral skills under `.agents/skills/`.
- The IWE root is `docs/project/`, not `docs/`, so `iwe normalize` never
  rewrites the loose notes beside it in `docs/`.
- The `iwe-project-graph` flake check gates the graph, in the luvus gate and
  the spindle's `gate` workflow alike: `iwe normalize` must be a no-op,
  `iwe schema validate` must pass, no link may break, and a hub must include
  every document under its directory. prek's `iwe-project-graph` hook
  normalizes the graph in place first;
  `nu tools/iwe-graph-check.nu docs/project --fix` does the same by hand.
