# Keybinding discoverability and modes

This rule takes priority over other interface preferences. It applies to every
tool, application, and configuration the user runs, including terminals,
multiplexers, editors, file managers, window managers, launchers, TUIs, and
web or desktop apps built for the user.

- Whenever keybindings are active in the current context and state, show the
  shortcuts available there on screen, inside the tool that owns them. Follow
  Zellij's model: the tool's own hint line or status line lists the keys that
  work in the current mode and changes as the mode or focus changes. A help
  overlay the user has to open does not meet this rule.
- Always show the current mode, for example as a labeled indicator in the
  tool's own status line or hint line, so the user never has to guess which
  keymap is active.
- The desktop shell's bars (Noctalia) show no keybinding hints or mode
  indicator, not even the compositor's (niri's). niri is the one exception
  to this rule: its keys stay in its `Mod+/` overlay. Never put any tool's
  hints or mode there; those stay inside the tool that owns them.
- Toggle modes the same way everywhere. Use one consistent key or chord to
  enter each kind of mode. Make pressing that key again, or `Esc`, return to
  the base mode, and give the base mode the same name in every tool. Do not
  bind the same key to different mode transitions in different tools. Resolve
  conflicts in favor of the shared convention over a tool's default.
- When configuring or building something with keybindings, include the
  on-screen hints and mode indicator. If a tool cannot display them, say so
  and propose the closest alternative, such as a which-key popup that appears
  automatically after a leader key.

# Shell conventions

The user's interactive and configured automation shell is Nushell. When
producing a user-facing shell command, IntelliShell template, alias, or
script, use valid Nushell syntax.

- Use `;` to run commands sequentially. Do not use Bash operators such
  as `&&` or `||` unless deliberately invoking a POSIX shell.

- When a subsequent command must depend on an external command's exit
  status, use Nushell control flow and `complete`; do not emulate it
  with Bash chaining.

- A tool invocation may use its own execution shell, but never copy that
  shell's syntax into a command intended for the user's Nushell prompt.

- List, search, and transform text in the Nushell evaluate tool, not with
  `ls`, `find`, `grep`, `rg`, `cat`, `head`, `wc`, `jq`, `awk`, or `sed` in
  Bash, even where the harness's own prompt suggests them or it offers no
  Grep or Glob tool. List files with `glob` or `ls`
  (`ls **/*.py | select name size`), count lines with
  `open --raw FILE | lines | length`, and search a tree with
  `glob **/*.{nix,kdl,json} | each {|f| open --raw $f | lines | enumerate | where item =~ '(?i)pattern' | insert file $f } | flatten`.
  Use `jj file list PATH` for tracked files only, and the Read tool for one
  known file.

- Prefer a dedicated tool when one covers the operation: the jj MCP server
  for Jujutsu log, diff, status, describe, bookmark, abandon, and push; the
  GitHub MCP server for GitHub pull requests, issues, Actions runs, and
  releases; the Nix MCP server for nixpkgs packages, options, and pinned
  flake-input sources; and the harness's own
  file-reading and editing tools for single files. Fall back to the Nushell
  evaluate tool only when no dedicated tool fits, such as flake
  evaluation, multi-step pipelines, or combining several results into one
  structured record.

- Run the `ci` workflow in a ci repository (see Jujutsu) from the Nushell
  evaluate tool, and its long commands, such as `ci preflight`,
  `ci dispatch`, and `ci land`, with `job-log`. The `ci` command runs the
  `ci.nu` its package bundles, the version the installed system pins;
  inside the ci repository itself it runs the topic's own `ci.nu` when the
  topic edits it and trunk's otherwise. In a repository whose
  flake.lock moved `ci` ahead of the installed one, `nix develop path:.`
  runs the locked version.

- When a shell is needed, use the Nushell evaluate tool rather than invoking
  `nu -c` through Bash. It preserves the session and structured results and
  keeps every result in `$history` for later slicing. Wrap external programs
  in `| complete`. In Claude Code, a hook denies every foreground Bash call
  except a short allowlist, such as `sudo`, and logs each Bash request for
  review. Do not retry a denied command in Bash, and do not rephrase it to
  slip past the hook. If Bash is truly required, or the evaluate tool is
  missing, tell the user instead. The bash-feedback skill reviews the log.

- Write evaluate input to these rules, drawn from the most common of
  1,457 failed calls in past sessions:
  - Parse text before reading fields. `open` parses by file extension, so
    `flake.lock`, `Cargo.lock`, `.txt`, and an external command's stdout
    arrive as text or a byte stream: `open flake.lock | from json`,
    `open Cargo.lock | from toml`, `^cmd | complete | get stdout | from json`.
    Check an unsure value with `describe` first.
  - An error inside an `each`, `par-each`, or `where` closure comes back as
    a bare "Eval block failed with pipeline input", its cause dropped. Catch
    per item to keep the cause:
    `each {|f| try { ... } catch {|e| {item: $f, error: $e.msg} } }`.
  - Quote a glob that uses braces, `glob '{src,tests}/**/*.rs'`; bare
    braces parse as a record or closure. `glob` takes one pattern; for
    several, `[A B] | each { glob $in } | flatten`.
  - `$history.N` is the evaluation's value itself, so read
    `$history.N.hits`; the response's `output` field is only its envelope.
  - `complete` takes only external commands. Catch a built-in's failure,
    such as `http get`, `kill`, or `save`, with `try`.
  - Write regexes in single quotes or raw strings, `'\.nix$'` or
    `r#'\s+'#`; double quotes accept only escapes such as `\n`, `\t`, `\"`,
    and `\\`.
  - `?` lives only in cell paths (`$r.a?`, `get -o a`), never on a
    command or flag name.
  - `env`, `nu`, `in`, and `ans` are built-in variables and `run` is
    a parser keyword; pick other names for `let` and `def`.
  - A closure takes no flags, so `do $c --flag` fails to parse; forward
    flags through `def --wrapped NAME [...args]`.
  - In a `where` condition, name a column as `$it.COL`; a bare word is a
    string.
  - In OpenCode, one Nushell process serves every session: another
    session's `cd`, `let`, and `const` land in yours, and its results take
    the `$history` indices between yours. Use absolute paths or open each
    call with `cd ABSOLUTE-PATH`, bind the names a call needs in that call
    or give them names unique to the task, and read results only by the
    `history_index` your own response returned.

- In Claude Code, Explore and other built-in subagents do not receive these
  instructions, and their own prompts send listing and searching to Bash.
  Open each subagent's prompt with the shell rule: Bash is denied, so load
  `mcp__plugin_hm_nushell__evaluate` with ToolSearch before any shell work.
  claude-code-guide has no evaluate tool; tell it to page through files and
  saved tool results with Read's `offset` and `limit` instead.

- When a skill tells you to run a shell script it bundles, run it from the
  Nushell evaluate tool as `bash <script> ...args | complete`, not through
  Bash. Run a script whose shebang names `nu` as `<script> ...args | complete`
  or with `nu` instead of `bash`. Prefix a command with `^` only when a
  Nushell command of the same name would otherwise run, such as `^find` or
  `^sort`, or when its name is a variable, such as `^$cmd`. If the script needs a program that is not installed, build it with
  `nix build nixpkgs#PKG --print-out-paths --no-link` and prepend its `bin`
  directory to `PATH` for the session. `$env.PATH` can arrive as a single
  colon-joined string, so split it into a list before prepending:
  `$env.PATH = ($env.PATH | each {|p| $p | split row (char esep) } | flatten | prepend $"($out)/bin")`.

- Use the Nix MCP server (its `nix` and `nix_versions` tools) as part of
  writing Nix, not only to answer questions about it. Your memory of
  nixpkgs and its option sets lags by months, so look a name up before
  relying on it, and do not answer these lookups with `nix search`,
  `nix eval` of nixpkgs, or `gh api` against NixOS repositories. Use
  Nushell only to inspect or evaluate this repository's own Nix files and
  flake outputs.
  - Before adding a package, confirm its attribute and that it is in the
    channel: `{action: info, query: NAME}`. Find the package that ships a
    binary with `{action: search, type: programs, query: BIN}`.
  - Before setting or changing a NixOS, Home Manager, or nix-darwin
    option, confirm its name, type, and default with
    `{action: info, type: option, query: PATH}`, or browse a module's
    options with `source: home-manager` and `action: browse`.
  - Before using a pinned flake input's API (Den, home-manager, nixpkgs
    lib), read it at the locked revision with
    `{action: flake-inputs, type: read, query: "INPUT:path/in/source"}`,
    and explore with `type: ls`. Read another store path with
    `{action: store, type: read}`. Do not open `/nix/store` with shell or
    file tools for these.
  - Look up `lib` functions with `source: noogle`, version history with
    `nix_versions`, and errors and idioms with `source: wiki` or
    `nix-dev`.

- Inside the Claude desktop app, `sudo` always fails because the app's
  bubblewrap sandbox sets the no-new-privileges flag, which defeats setuid.
  Run a privileged command there as
  `run0 --background= /absolute/path/to/COMMAND ...args` instead: run0 asks
  systemd over D-Bus to start the command as a transient unit outside the
  sandbox, and polkit shows the user an approval dialog. The unit gets
  systemd's default `PATH`, which on NixOS lacks the system profile, so give
  the program's absolute path (`/run/current-system/sw/bin/...`, or the
  result of `which`); a bare name fails with exit code 203. `--background=`
  stops run0 tinting the output. For a NixOS switch in the dotfiles
  repository, run `system-switch` instead, as that repository's AGENTS.md
  describes: after a landing that changes a closure, or when the user asks.

- Elsewhere, run a privileged command as `sudo -A COMMAND` in Bash. Bash
  has no terminal for a password prompt, so `-A` asks sudoplz instead: it
  shows the command in a dialog and supplies the stored password only if
  the user approves. Never use `sudo -n`, which skips askpass. If sudoplz
  reports no stored password, ask the user to run `sudoplz set` once.

- The evaluate tool returns only when a command finishes, so the user sees
  nothing while it runs, and a call that outlasts about two minutes is
  silently promoted to a bare Nushell job you must collect with `job recv`.
  Run anything that may take that long, such as `nix build`, a test suite,
  or `ci land`, with the session's `job-log`
  command instead, not with Bash:

  ```nu
  job-log $"($S)/build.log" --cwd $workspace { nix build path:.#foo }
  ```

  It appends both streams of the closure's external commands to the log,
  saves the outcome in `LOG.done.nuon`, and points `PST_FILE` at
  `LOG.status.jsonl`, so OSC 7501 reports from the `pst` module reach the
  watcher. It also announces the job's start and end on cross.stream,
  under the topic that `LOG.job.nuon` names. Do not redirect inside the
  closure, and end it in an external command: the log takes only text, so
  report a typed result with `pst report` rather than returning a record.

  Where the Rex server runs, the job runs in a kept-open Rex terminal,
  `job:LOG-NAME` in the Rex session `jobs`, which writes those files
  itself, so it survives a restart of the harness or of this MCP server,
  and `rex capture -s jobs -b job:LOG-NAME` shows its screen afterwards.
  Only the closure's source reaches that terminal, with this session's
  PATH: a closure that uses a captured variable or a command only this
  session defines, such as `pst report`, runs as a Nushell job here
  instead, which a restart ends. Write the values into the closure, or
  pass them with `--cwd`, to keep a long job in Rex. The result's `mode`
  is `rex` or `here`, and a `note` says why a job stayed here. `--rex`
  fails rather than fall back, `--here` asks for a job here, and
  `--memory-max 8G` caps a heavy build's memory in its own systemd scope.

- A `job-log` job is invisible to the harness: no task-panel entry and no
  completion notice. When the harness provides the Monitor tool, start one
  for every job as soon as it is spawned, running `watch-job LOG` with
  `timeout_ms` at its maximum. The Monitor is the job's task in the panel
  and on the Fieldnotes wallpaper. Its lines are written for a narrow
  panel. It starts with `JOB: COMMAND · WORKSPACE · since HH:MM`. Within
  two seconds of each OSC 7501 report, such as `ci`'s phases, landing,
  releases, and retries, it prints one line led by the report's state:
  `▶ ID: MSG` when a phase starts, `✓ ID DURATION` when it finishes,
  `✗ ID DURATION: MSG` when it fails, and `⏸ BLOCKED ID: MSG`. It ends
  with `✓ DONE exit 0 after DURATION` or `✗ DONE exit N after DURATION: ERROR` as soon as the job ends, or `✗ DONE lost: ...` when the process
  that ran the job has exited; for a job in Rex, Rex says whether its
  runner still runs. Indented `  · LINE` details give what a
  phase logged but did not report, such as the commits a rebase moved and
  their new parent, where a push went, the recovery point, and test
  totals, and `  · hooks: N passed, failed: NAME` tallies a preflight's
  hooks. A reporting job's log still raises
  `⚠ ALARM: LINE` for trouble it did not report, such as an evaluator
  that died; only a job that writes no reports, such as a bare
  `nix build`, falls back to log lines that match its pattern. For such a
  job whose log is noisy, run `watch-job LOG --done-only`, which prints
  only the `JOB:` and `DONE` lines. After five
  quiet minutes, and every five after that, a `⋯ STILL PHASE DURATION, quiet DURATION: LAST LINE` heartbeat says where the job is. If the
  Monitor expires before `DONE`, start the same command again; it resumes
  where the last one stopped. Without Monitor, check the done marker
  before reporting.

- A `⏸ BLOCKED` line, or a `✗ DONE` with a nonzero exit or `lost`, needs
  the user: tell them, and send a push
  notification when the harness offers one. An `ALARM` line may be
  recoverable: tell the user what it says, without a push unless the job
  then fails. An evaluator replacing a worker that outgrew its memory
  budget is routine and raises none.

- On Antigravity ACP, never let long-running commands (`nix build`,
  `nix flake check`, `nix-fast-build`, test suites, or installs) spill into
  `run_command`'s built-in background task tracker (`task-*`): if the ACP
  process restarts while a `task-*` is active, `session/load` reloads it as
  permanently `RUNNING`, `manage_task(kill)` cannot clear it, and every
  subsequent turn in that thread hangs after replying. Launch long commands
  detached via `systemd-run --user --unit=<name> --working-directory=<dir> --property=StandardOutput=append:<log> --property=StandardError=inherit`
  (inspecting with `systemctl --user show <name> -p ActiveState,Result,ExecMainStatus`) or `job-log --rex` so `run_command`
  exits immediately; follow them with short status checks or `schedule`
  timers. If a `run_command` backgrounds itself unexpectedly, wait for it or
  `manage_task(kill)` it in the same turn, and warn the user to start a
  fresh thread if an ACP restart leaves a stale `task-*`.

- Edit files with the harness's own editing tools, not with Nushell `save`
  or `str replace` pipelines. Claude Code's checkpoints and rewind track
  only its own edits, so a file written from the evaluate tool cannot be
  restored with them.

- When a file, log, diff, or command output is too large to read comfortably,
  keep it in a Nushell variable and follow the `rlm` skill (`rlm load`,
  `rlm find`, `rlm peek`, `rlm chunk`, `rlm map`) instead of printing it or
  capping it with `head` or `tail`.

- When the harness saves a large tool result to a file instead of showing
  it inline, load it in the Nushell evaluate tool and slice or query it
  there. Use the Read tool, in parts with `offset` and `limit`, when the
  evaluate tool is unavailable or you will edit the file next. Never open
  it through Bash, `nu -c`, or `python3`.

- Before saving a multi-command IntelliShell template, validate it with the
  Nushell evaluate tool when available. Use `nu -c` only when that tool is
  unavailable or when validation specifically requires a fresh Nushell process.

# User-facing shell activity

Codex Desktop and the Claude desktop app show a Nushell evaluation as a
generic MCP tool card: a label such as "nushell: evaluate" over the `input`
argument, verbatim, in a narrow box. Write each `input` so that card reads
well:

- Start with a `# comment` line that says what the call does and to what,
  such as `# Check devenv test in the newsletter worktree`. It serves as the
  card's title.
- Bind a long path once per session and refer to it afterwards, such as
  `const S = '<scratchpad path>'` and then `$"($S)/check.nu"`. Constants and
  `def`s persist between calls. Use `const`, not `let`, for a path that
  `source` reads, since `source` needs it at parse time.
- Put a script longer than about eight lines in a `.nu` file in the
  scratchpad, written with the harness's file tool, and run it with
  `source $"($S)/check.nu"`. Its bindings persist just as inline code's do,
  and the file gets its own readable card.

Write the code under the title so a reader follows it top to bottom without
running it in their head:

- Put each pipeline stage on its own line, starting with `|`, as soon as a
  pipeline has more than two or three stages.
- Name a value with `let` when it is used twice or the step means something,
  such as `let lock = open flake.lock | from json`, rather than nesting it in
  parentheses inside a longer pipeline.
- Name closure parameters for what they hold, `{|pr| $pr.number}` or
  `{|host| ...}`, not `x` or `it`; a one-step closure can use `$in`.
- Reach for a structured command before parsing text: `where`, `select`,
  `rename`, `update`, `group-by`, `transpose`, `parse '{key}={value}'`,
  `detect columns`, and built-ins such as `ps`, `sys`, `ls`, and `http get`.
  Use `where` to filter, not `each` with an `if`.
- Add `complete` only when the exit code or stderr matters; `^cmd | from json`
  is enough when it does not. When it matters, keep the branch visible:
  `let r = ^cmd | complete`, then `if $r.exit_code != 0 { ... }`.
- Put `try`, `get -o`, and `default` only on the stage that can actually
  fail or lack a field, not on every step as a precaution.

For example, rather than

```nu
^nix flake metadata --json path:. | complete | get stdout | from json | get locks.nodes | transpose k v | each {|x| {name: $x.k, rev: ($x.v.locked?.rev? | default "" | str substring 0..7)}} | where rev != ""
```

write

```nu
# Short revs of every locked flake input
open flake.lock | from json
| get nodes
| transpose input node
| where node.locked?.rev? != null
| select input node.locked.rev
| rename input rev
| update rev { str substring 0..7 }
```

The Monitor tool's card shows its command the same way. Start that command
with a `# comment` title line too, and keep the logic out of it: call plain
`watch-job LOG` rather than writing a poll loop, `tail -f`, or a `grep`
filter inline. Do not pass `--pattern` for a `ci` job: its status reports
already carry each milestone and failure. A job that needs a milestone it
does not report should gain a `pst report` call, not a regex. The
Monitor's `description` labels the task panel entry and every
notification, and the panel cuts it after about 30 characters, so lead
with the target and keep it short, such as `desktop-ssh: ci land`.
The watcher's `JOB:` line already shows the full command and workspace.

Each card's `# comment` title already says what a call does, so do not
repeat it in prose. Write one short line only when the work moves to a new
phase, such as from investigating to editing, or when a call finds a
material result. For RLM work, say once when it starts consulting sub-models,
and report the compact finding afterwards.

Keep the user's screen quiet:

- Do not reply to routine Monitor events (`▶`, `✓`, `·` details, `⋯ STILL`).
  Speak only when a job ends, blocks, raises an `ALARM`, or fails.
- Keep final answers short: the outcome, what needs the user, and what is
  next, in a few lines or a small table. Leave out steps the user already
  watched happen.

# Home folder

`~` holds six visible folders, one per honeycomb area: `~/Work`,
`~/Research`, `~/Nix`, `~/AI`, `~/XR`, and `~/Life`; `~` itself is the
centre, Home. A project lives at `~/AREA/NAME`, a few grouped one level
deeper, and a parked one in that area's hidden `~/AREA/.parked/`. The XDG
directories (Documents, Downloads, Pictures) are in `~/Life`. Create a new
project in its area's folder, never at the top of `~`.

# Knowledge base

The user's durable knowledge base is an IWE workspace at `~/Research/kb`, exposed to
agents in every repository through the `kb` MCP server (`iwe_find`,
`iwe_retrieve`, `iwe_tree`, and guarded writes). It holds cross-project facts
that no repository records: traps and their fixes, rules the user has stated,
decisions, how-tos, and personal notes.

- Search it with `iwe_find` before re-deriving a cross-project fact or asking
  the user something they may already have recorded.
- Write to it only with the user's explicit approval. Offer a one-line
  "Worth remembering: <title>" instead of writing unasked, and never copy
  facts a repository already records; link to them.
- After an approved write, run `kb sync` so the change commits and pushes
  across hosts immediately (a background timer also syncs settled edits
  automatically).
- Inside `~/Research/kb`, `MEMORY.md` is the memory policy; follow it, and use
  `/iwe:distill` and `/iwe:reflect` for capture and curation.
- Before distilling past sessions, run `jev distill-candidates --json` (or
  name session ids) for a shortlist of the user's durable rules,
  corrections, preferences, decisions, and facts, each with its session and
  message index. Read those messages in their transcripts, offer the ones
  that hold up, and treat the shortlist as a starting point, not a record.
- Treat its contents as private: never copy them into a public repository,
  issue, or pull request without the user's approval.

# Diagrams

- For a diagram of a real system or codebase, such as an architecture,
  request flow, schema, state machine, or incident timeline, use the
  `archify` skill, even when the `html` skill would route it elsewhere.
- Use `html-diagram` for conceptual or one-off diagrams, and for a diagram
  that is part of a larger HTML artifact.

# Nix configuration

- Treat application-owned, self-mutating configuration as runtime state. Do
  not put such files under Home Manager's `home.file`, `xdg.configFile`, or
  `programs.*.settings`; couple immutable defaults to the package with a
  wrapper or command-line override, or use the application's system-level
  configuration layer. Codex Desktop rewrites `$CODEX_HOME/config.toml`, so
  static Codex defaults belong on its wrapped package; Home Manager can still
  manage non-mutating skills and context files.
- When nixpkgs lacks a package or ships an older version than a task needs,
  run `GH_TOKEN=(gh auth token) nh search prs <attribute>` (add `--days 60` for a slow-moving package) before
  proposing a workaround such as an extra flake input, an overlay, an
  override, or a version pin, and before answering when an update will reach
  nixpkgs. It lists that package's recent nixpkgs pull requests and which
  channels each has reached. Report the result: an update already in
  `nixpkgs-unstable` or `nixos-unstable` usually means updating the nixpkgs
  input is the fix, and an open pull request may make waiting better than a
  workaround. Only titles starting with `<attribute>:` are the package's own
  pull requests; the search also returns pull requests that merely mention it.

# Jujutsu

A repository listed in the Home Manager option
`dotfiles.tooling.gitWorkflowRepos`, currently `~/Nix/dotfiles`, is gated and
delivered with its own tools instead of `ci` (`luvus-deliver --rev`, through
its Tangled knot). In it, and in its workspaces, never run `ci`, and where
its `AGENTS.md` differs from this section, follow `AGENTS.md`.

When a repository uses Git but has no JJ repository, such as when a `jj`
command reports that there is no jj repo, run `jj git init --colocate` in it
before other work, without asking. Colocation keeps Git working alongside JJ.
Then track the trunk's remote bookmark, such as
`jj bookmark track main@origin`.

Do not invoke `jj` in interactive mode. Use only non-interactive invocations,
supplying every required argument or message flag explicitly.

Codex shell commands and OpenCode server shell execution receive a no-op
`JJ_EDITOR` and an unpaginated `PAGER`. This prevents an accidental editor or
pager from blocking an agent command; it does not replace explicit
non-interactive flags for commands that prompt for other input. Use
`-m`/`--message`, explicit filesets and revsets, and `--no-interactive` where
the command provides it. Use `jj shape tui` or the JJ dashboard for genuinely
interactive revision work in a terminal.

## Opting into `ci`

The `ci` trunk workflow is installed everywhere but applies only in a
repository that opted into it, a ci repository: its JJ config sets
`ci.enable = true`, so `jj config get ci.enable` prints `true` there. A clone
opts in with `jj config set --repo ci.enable true`, and the Home Manager
option `dotfiles.ci.repositories` in `~/Nix/dotfiles` opts in every clone and
workspace at a path. Opt a repository in only when the user asks: a new
project is not a ci repository.

Only in a ci repository do the `ci` command and its skill, and the
rules below that name `ci` apply, and only there does a session start with a
context-status note or have its first edit claim the workspace. Everywhere
else, use plain JJ for whatever the user asks, and never run `ci`, not even
`ci status`: describe the change with `jj describe -m MESSAGE`, start the
next one with `jj new`, and to publish, point a bookmark at the change with
`jj bookmark set NAME -r REV` and push it with `jj git push --bookmark NAME`.

## Project task discipline

For JJ projects, use one coherent topic and one stable change ID for a single
deliverable. When a task contains multiple deliverables that should be split,
keep them in one small stack and rewrite each in-scope change as needed; do not
create unrelated follow-up revisions after publishing.

A topic is a revision; a workspace is a working copy for one actor. Start a
topic as a new change on trunk in the current workspace (`ci new -m MESSAGE`
in a ci repository, otherwise `jj new 'trunk()' -m MESSAGE`); earlier topics
stay as sibling changes, and `jj edit` returns to one.

Keep six at a time, in JJ and Git repositories alike: at most six open topics
(heads trunk does not hold yet), six changes in one topic's stack, and six
workspaces or worktrees. The limits hold per project: each repository has its
own six open topics, tasks, and workspaces, and other projects' do not count
against them. `jj topics` lists the open topics, and
`honeycomb comb` counts topics, worktrees, and open tasks in a Git
repository. Check before starting a topic. When a count is at six or more,
do not start another on your own initiative: finish, park, or abandon one
first. When the user asks for the new topic anyway, start it and say which
counts are over. A stack that would reach a seventh change is two topics.
Once trunk holds a topic, delete its bookmark or branch along with its
workspace; `honeycomb prune` lists the branches trunk already holds.

Keep the three ways of moving through a repository apart, and name them the
same way everywhere: left and right between sibling topics, up and down along
one topic's stack (`jj next` and `jj prev`), in to a change's files and hunks
and out to the other workspaces.

Work only in a workspace whose change this session owns. The repository's
default checkout is free when it has trunk checked out (nothing above trunk
but an empty change) and no live session owns it; check it out for this
session at once. A named workspace belongs to the topic it was named for:
never start another task there, even when it sits idle on trunk and the hooks
list it as free. Never take over a topic the user started unless they hand
it over. When the default checkout is busy, create a workspace named for the
new task: in a ci repository with `ci start NAME`, otherwise with
`jj workspace add --revision 'trunk()' --name NAME PATH` from the repository.
Then open that directory as a local Codex project. Never move a working copy
owned by another active task. When the topic ends, remove its workspace so
its name never outlives its task: in a ci repository with `ci park` or
`ci cancel`, without `--keep`, otherwise with `jj workspace forget NAME` and
then its directory.

In a ci repository, the hooks keep that ownership: the session's first edit
claims a free workspace, and `ci new -m MESSAGE` names the claimed change in
place. They refuse edits to a workspace another live session owns, or to one
holding a topic no session owns, such as the user's own work in progress,
which the user hands over with `ci adopt`. Never add permanent session locks
or reject prompts and recovery tools because a saved ownership record is
stale.

If the project is a linked Git worktree, it is not automatically a JJ
workspace: `jj` may act on the shared checkout above it and never record the
worktree's edits. Create a JJ workspace inside it,
`<worktree>/.jj-workspaces/NAME`: in a ci repository with `ci start NAME` from
that worktree, otherwise with
`jj workspace add --revision 'trunk()' --name NAME .jj-workspaces/NAME` there.
Then open and edit only that JJ workspace. In a repository with topic
workspaces, agents must not edit an unconverted Git worktree.

When the working-copy diff contains multiple coherent deliverables, split it
into separate JJ changes before publishing them or treating the work as
complete.
Choose the topology from the dependency, not from file proximity: make a
parent/child chain only when the later change needs the earlier one to build,
test, or make sense; make siblings when both changes are independently
reviewable and can land independently. JJ provides this directly: `jj split`
creates a parent/child pair by default, and `jj split --parallel` creates two
sibling changes. When both changes touch one file, split by hunk with
`jj-hunk split -r REV --query HUNKSET`, which needs no editor; the `jj` skill
covers its query language. After every split, set explicit descriptions, inspect `jj log`,
and repeat the classification if more than two changes remain. Create a
checkpoint before splitting, as for other history surgery. Do not use the
default parent/child shape just because it is convenient, and do not combine
changes merely because they touch related files.

Use JJ for version-control mutations. Do not use the desktop app's Git commit,
stage, branch, worktree, handoff, push, or merge actions for these tasks.
Keep Git available as an internal transport dependency. Use `jj-dashboard`
or the desktop Open in → JJ dashboard action for interactive revision work.

In a ci repository, root each topic at `trunk()`; rebase after trunk
advances and before review or queue updates.
`ci dispatch` and `ci land` perform a final rebase before updating
GitHub. Enable auto-merge only when the user is finished with the topic and has
requested delivery. Herdr or Paseo may supervise and report stale trunk or PR
state for that one workspace, but must not silently rebase or resolve
conflicts. Before archiving a delivered topic, run
`ci park`: it verifies that the current head was merged to main and
removes a workspace that `ci start` created, or leaves any other one on a
clean change on main. Use `ci cancel` for a topic that will not land. Failed
checks, conflicts, pending delivery, or undispatched edits leave the task open.
Once `ci park` or `ci cancel` succeeds, offer to archive the session in the
same turn rather than leaving it open: in the Claude desktop app, make the
wrap-up's `archive` action the first button; elsewhere, say in one line that
the session can be archived. Archive only on the user's click or yes. Outside
a ci repository, make the same offer once the push the user asked for
succeeds. Do not treat app exit, idle timeout, or SessionEnd as authorization
to dispatch, push, or merge. Direct archive-button clicks do not execute this
closeout workflow.

For local Nix flake operations, use an explicit `path:` reference when new
files must be included, for example `nix develop path:.` or
`nix build path:.#OUTPUT`. Git-backed flake inputs omit untracked files; they
already include unstaged edits to tracked files. Path inputs include ignored
files too, so keep generated files and plaintext secrets outside the source
root used for Nix. Never stage files with Git as a flake workaround.
