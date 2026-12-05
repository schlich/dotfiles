# Workflow status

An OpenCode plugin that keeps the agentic workflow around a session in view
and current, in the TUI and in the desktop app.
`modules/tooling/ai/shared/plugins.nix` builds it and installs it as
`~/.config/opencode/plugins/workflow-status`, where OpenCode's server (the
shared service, and the desktop app's own) loads its server part and each
front end its own part.

## Parts

| File                                 | Runs in                     | Does                                                                                                                                                      |
| ------------------------------------ | --------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `index.ts`                           | OpenCode's server           | Serves each directory a front end watches through the `workflow-status` RPC, and lets it go a minute after the last request                               |
| `collect.ts`, `tools.ts`             | OpenCode's server           | The collectors: one repository hub per directory and one host hub per server, shared by every location that watches them; the programs they run           |
| `shared/rpc.ts`                      | everywhere                  | The RPC: `state` (a directory's snapshot, or `unchanged` since a version), `refresh`, and the `changed` and `notice` events                               |
| `shared/client.ts`                   | the TUI and the desktop app | Watches each directory in view: asks for its snapshot at once, on each `changed` event, and every 20 seconds, which keeps the server's collectors running |
| `shared/views.ts`, `shared/model.ts` | everywhere                  | Parsing, summaries, and each section's rows, which both front ends draw                                                                                   |
| `tui.tsx`                            | the TUI                     | The sidebar, footer, and workflow panel; opening and copying in the terminal                                                                              |
| `desktop/gui.tsx`, `desktop/gui.css` | the desktop app             | The composer pill and the Workflow tab, which `desktop/build/` bundles into `gui-experimental.cjs`                                                        |

A front end connected to a remote server shows that server's repository and
host. Each OpenCode server collects on its own: with the TUI and the desktop
app both open, the shared service and the desktop app's server each run the
collectors for what they show.

## Views

In the TUI:

- **Sidebar**: a Workflow section with one line per source — always version
  control and CI, the others while they report or need attention. A line opens
  the panel at its section.
- **Home footer**: the same summary in one item.
- **Workflow panel** (`ctrl+x o` or `/workflow`): every row of every section,
  in the session's side panel, or full screen outside a session.
- **Toasts**: a failed or lost job, CI turning red, nixbot passing, a task
  blocked or in review, and a switch finishing, failing, or reverting. Errors
  also go through OpenCode's attention notifications when they are enabled.

In the desktop app:

- **Composer pill**: the sidebar's lines in one pill above the session's
  composer, colored by the line that needs the most attention. Its menu lists
  each line; picking one opens the Workflow tab at that section.
- **Workflow tab** (`/workflow`, **Workflow status** in the command palette,
  or the side region's **+** menu): every row of every section in the
  session's side region. A row opens to its details, with **Open** for its
  URL and **Copy**; the refresh button reads the section again, and with
  shift every section.
- **Toasts** for the same notices, and a system notification for errors when
  no app window has focus.

| Section | Shows                                                                                                                                          | Source                                                                                                            |
| ------- | ---------------------------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------- |
| VCS     | JJ: the working-copy change, its bookmarks, commits ahead of trunk, and, when colocated, Git's live edits. Git: branch, upstream, and changes. | `jj log --ignore-working-copy` (never snapshots), `git status --porcelain=v2` without optional locks              |
| CI      | Check runs and commit statuses on the latest pushed commit, nixbot's gate first among equals, and its pull requests                            | `gh api repos/OWNER/REPO/commits/SHA/{check-runs,status,pulls}`                                                   |
| Jobs    | Running and recently finished `job-log` and ci MCP jobs with their latest progress report, Claude Code background tasks, and OpenCode shells   | cross.stream `job.*` frames, `LOG.job.nuon`, `LOG.status.jsonl`; Fieldnotes' agent-tasks records; OpenCode's data |
| Tasks   | This checkout's luvus task and the repository's other open tasks                                                                               | `luvus task list --json`                                                                                          |
| Deploy  | The staged NixOS switch in progress, the last generation, and the last revert                                                                  | `/var/lib/nixos-switch-main/{status,generations,reverts}.jsonl`                                                   |

A section with nothing to show on a host, such as Tasks without luvus or Deploy
off a switching NixOS host, is left out.

## Keys and modes

The panel's bottom line always shows the current mode and every key that works
in it. While the docked panel does not have focus, the mode reads `PROMPT` and
the line shows how to focus it (`ctrl+x →`) or close it.

| Mode   | Enter with         | Leave with             | Keys                                                                                                                                                    |
| ------ | ------------------ | ---------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------- |
| NORMAL | focusing the panel | `esc` or `q` closes it | `j`/`k` move, `g`/`G` top/bottom, `h`/`l` or `tab` section, `1`–`5` jump, `⏎` details, `o` open, `y` copy, `r`/`R` refresh section/all, `f` full screen |
| DETAIL | `⏎`                | `esc`, `⏎`, or `q`     | `j`/`k` scroll, `o` open, `y` copy, `r` refresh                                                                                                         |

The keys follow Fieldnotes' NORMAL and DETAIL modes. `ctrl+x o` toggles the
panel from anywhere, as `ctrl+space o` opens Luvus's board. `o` opens a URL in
the desktop's browser; without a desktop session it copies the URL instead.

## Refresh

Version control refreshes every 6 seconds, on changes to the Git directory or
JJ's operation heads, and after OpenCode finishes a turn or a shell. CI polls
every 20 seconds while a check runs and every 2 minutes otherwise, and at once
when the pushed commit changes. Jobs follow cross.stream as frames arrive.
Collectors run only while a view needs them: a directory's server location
watches it while front ends ask, and its hubs stop 30 seconds after the last
location lets them go.

## Development

`tools.ts` names the programs the collectors and the TUI run; the Nix package
replaces it with store paths. The tests in `shared/` cover the parsing,
summaries, and views (`bun test ./shared`).
`desktop/build/` holds the desktop part's build: run `npm ci` there and link
the plugin directory as `plugin` (`ln -s ../.. plugin`). Then
`npx tsc -p tsconfig.json` checks the server and desktop parts, and
`npx vite build` writes `dist/gui-experimental.cjs`. The Nix package does all
of that and installs the bundle at the plugin's root; the
`opencode-workflow-status` flake check builds it and transpiles the TUI part,
whose OpenTUI types are not available there.
