# luvus-task-start: resolve the project and start a worker without stealing
# focus. Check that the worker runner consumed the staged briefing before
# returning; this does not prove the agent stayed up.

# The packaged luvus, substituted at build time.
const LUVUS = '@luvus@'

def --wrapped luvus-json [...args: string] {
  let r = (^$LUVUS ...$args | complete)
  let reply = (try { $r.stdout | from json } catch { null })
  if $reply == null {
    error make { msg: $"luvus ($args | str join ' ') failed: ($r.stderr | str trim)" }
  }
  if ($reply.error? != null) {
    error make { msg: $"luvus ($args | str join ' '): ($reply.error.code): ($reply.error.message)" }
  }
  $reply.result
}

# The luvus workspace whose directory is this repository's main checkout.
def workspace-for-repo [] {
  let common = (^git rev-parse --path-format=absolute --git-common-dir | str trim)
  let root = ($common | path dirname)
  let matches = (luvus-json workspace list | get workspaces | where cwd == $root)
  if ($matches | is-empty) {
    error make { msg: $"no luvus workspace is open at ($root); pass --workspace-id" }
  }
  $matches | first | get workspace_id
}

# luvus stages a manual worker's briefing here and the worker deletes it when
# it starts (src/orch/worker.rs), for the default session.
def staged-launch [pane: string] {
  $"($env.HOME)/.luvus/task-launch-($pane).json"
}

# Panes already open in a directory: luvus reuses such a pane for the task.
def panes-in [dir: string] {
  if ($dir | is-empty) { return [] }
  luvus-json pane list | get panes | where cwd == $dir | get pane
}

# Start task ID with an agent.
def main [
  id: string                 # task to start, such as t68
  --agent: string = "claude" # agent command for the worker
  --workspace-id: string     # luvus workspace; defaults to this repository's
  --wait: duration = 10sec   # how long to wait for the pane's first launch
] {
  let workspace = ($workspace_id | default (workspace-for-repo))
  # A reused pane may ignore worker input; start only in a new pane.
  let existing = (panes-in (luvus-json task get $id | get task.worktree? | default ""))
  if not ($existing | is-empty) {
    error make { msg: $"($id)'s worktree is already open in pane ($existing | str join ', '); close it first: luvus pane close <id>" }
  }
  luvus-json task start $id --agent $agent --no-focus --workspace-id $workspace | ignore
  let task = (luvus-json task get $id | get task)
  let pane = ($task.assignee | into string)

  # The worker runner deletes its staged launch when it starts.
  let staged = (staged-launch $pane)
  let deadline = ((date now) + $wait)
  while ($staged | path exists) and ((date now) < $deadline) { sleep 250ms }
  let launched = not ($staged | path exists)
  if not $launched {
    error make { msg: $"($id)'s worker did not start in pane ($pane) within ($wait); it is still marked running: check the pane, then `luvus task release ($id)`" }
  }
  {
    task: $id
    pane: $pane
    worktree: $task.worktree
    launch: "briefing consumed"
  }
}
