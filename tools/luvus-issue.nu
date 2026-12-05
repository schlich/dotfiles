# luvus-issue: work a GitHub issue as a luvus task.
#
# `luvus-issue N` claims issue N of this checkout's GitHub repository and
# starts a worker on it:
#   1. reads the issue;
#   2. refuses when a task on the board already works it (its `issue #N`
#      note), or when the issue is closed; and when a queued task no issue
#      claims shares most of its title's words, as the nixpkgs-watch timer's
#      tasks do, names it: `--task ID` attaches the issue to that task,
#      putting the briefing in front of its prompt, and `--new` makes a task
#      anyway;
#   3. adds a task titled `TITLE (#N)`, gated like every task, whose prompt
#      carries the issue and the jj-graph workflow (the jj-graph-workflow
#      skill), with the notes `issue #N` and `agent AGENT`;
#   4. assigns the issue to the gh user, labels it CLAIMED, drops READY, and
#      comments with the task and its branch;
#   5. starts the worker with luvus-task-start, or with --auto leaves the
#      task to luvus-autopilot, which starts it with the agent its note names.
#
# `luvus-issue sync` does the same with --auto for every open issue labelled
# READY that nothing claimed yet, while the board has room under its limit of
# six open tasks (github:schlich/honeycomb). The luvus-issue-sync timer runs
# it on the host that delivers.
#
# The worker's commits end with `Fixes #N`, so the issue closes when
# luvus-deliver moves main past them.
#
# Usage:
#   luvus-issue N [--agent A] [--auto] [--no-start] [--task ID | --new]
#                                                     claim N and start on it
# The task goes to the luvus workspace open at this checkout, or the one
# --workspace-id names.
#   luvus-issue sync [--dry-run]                      claim the READY issues
#   luvus-issue briefing N                            print N's task prompt
#   luvus-issue plan-sync ISSUES.json TASKS.json      sync's decision, no actions

# Substituted at build time.
const LUVUS = '@luvus@'
const TASK_START = '@taskStart@'
const GATE = '@gate@'
const AGENT = '@agent@'
const CAP = 6
const READY = 'agent-ready'
const CLAIMED = 'in-progress'
const LABELS = [
  [name color description];
  [agent-ready '0e8a16' 'Ready for a luvus worker to pick up']
  [in-progress 'fbca04' 'A luvus task is working on it']
]
# Board states that count as open work.
const OPEN = [queued running review blocked failed done]

# ── Pure: the tests run these against fixtures ───────────────────────────

def issue-note [n: int]: nothing -> string { $"issue #($n)" }

# Issue numbers that open tasks on the board are working.
export def claimed-numbers [tasks: list<any>]: nothing -> list<int> {
  $tasks
  | where {|t| ($t.status? | default '') in $OPEN }
  | each {|t| $t.notes? | default [] | each {|n| $n | into string | str trim } }
  | flatten
  | parse --regex '^issue #(?<n>\d+)$'
  | get n
  | each {|n| $n | into int }
  | uniq
}

# The open task working issue N, or null.
export def task-for [tasks: list<any>, n: int]: nothing -> any {
  $tasks
  | where {|t| ($t.status? | default '') in $OPEN }
  | where {|t| $t.notes? | default [] | any {|x| ($x | into string | str trim) == (issue-note $n) } }
  | get --optional 0
}

# The words of a title that say what it is about: lowercase, four
# characters or more, without the filler every title shares.
def topic-words [title: string]: nothing -> list<string> {
  $title | str downcase | str replace --all --regex "[^a-z0-9.]+" ' ' | split row ' '
  | each {|w| $w | str trim --char '.' }
  | where {|w| ($w | str length) >= 4 and $w not-in [this that with from into when then them does have make uses]}
  | uniq
}

# Queued tasks no issue claims yet whose titles share most of their topic
# words with the issue's: work another source (the nixpkgs-watch timer, a
# person) already put on the board. At least two words, and at least half
# of the shorter title's.
export def overlapping-tasks [tasks: list<any>, title: string]: nothing -> list<any> {
  let mine = (topic-words $title)
  $tasks
  | where {|t| ($t.status? | default '') == 'queued' }
  | where {|t| not ($t.notes? | default [] | any {|n| ($n | into string | str trim) =~ '^issue #\d+$' }) }
  | where {|t|
      let theirs = (topic-words ($t.title? | default ''))
      let shared = ($mine | where $it in $theirs | length)
      let shorter = ([($mine | length) ($theirs | length)] | math min)
      $shared >= 2 and ($shared * 2) >= $shorter
    }
  | each {|t| { id: $t.id, title: $t.title } }
}

# The prompt of an existing task an issue is attached to: the issue's
# briefing, then what the task already said.
export def attached-prompt [brief: string, old: any]: nothing -> string {
  let old = ($old | default '' | str trim)
  if $old == '' { $brief } else { $"($brief)\n\n## Steps already worked out\n\n($old)" }
}

# Which READY issues `sync` claims: open, labelled READY, not CLAIMED, not
# assigned, not already on the board, oldest first, up to the room left
# under CAP open tasks. An issue a queued task already covers is not
# claimed but listed under `overlapping`, for a person to attach with
# `luvus-issue N --task ID`.
export def plan-sync [issues: list<any>, tasks: list<any>, --cap: int = 6]: nothing -> record {
  let open_tasks = ($tasks | where {|t| ($t.status? | default '') in $OPEN } | length)
  let room = ([($cap - $open_tasks) 0] | math max)
  let on_board = (claimed-numbers $tasks)
  let labels = {|i| $i.labels? | default [] | each {|l| if ($l | describe) == 'string' { $l } else { $l.name } } }
  let candidates = ($issues
    | where {|i| ($i.state? | default 'OPEN' | str upcase) == 'OPEN' }
    | where {|i| $READY in (do $labels $i) and $CLAIMED not-in (do $labels $i) }
    | where {|i| ($i.assignees? | default [] | is-empty) }
    | where {|i| $i.number not-in $on_board }
    | sort-by number
    | insert overlaps {|i| overlapping-tasks $tasks ($i.title? | default '') | get id })
  let fresh = ($candidates | where {|i| $i.overlaps | is-empty })
  {
    room: $room
    claims: ($fresh | first $room | get number)
    waiting: ($fresh | skip $room | get number)
    overlapping: ($candidates | where {|i| $i.overlaps | is-not-empty } | each {|i| { issue: $i.number, tasks: $i.overlaps } })
  }
}

# The task prompt: the issue, then how to work it.
export def briefing [issue: record, repo: string]: nothing -> string {
  let body = ($issue.body? | default '' | str trim)
  let labels = ($issue.labels? | default [] | each {|l| if ($l | describe) == 'string' { $l } else { $l.name } } | where $it not-in [$READY $CLAIMED])
  [
    $"Work GitHub issue #($issue.number) of ($repo): ($issue.title)"
    $issue.url
    (if ($labels | is-empty) { '' } else { $"Labels: ($labels | str join ', ')" })
    ''
    '## The issue'
    ''
    (if $body == '' { '(no description)' } else { $body })
    ''
    '## How to work it'
    ''
    '- Load the jj-graph-workflow skill and follow it: read the graph with jj-graph before anything else, preview every history change with dry_run before apply_plan, keep structural work below behavioral work, and triage, verify_stack, and publish_plan before you ship.'
    '- This task worktree is your own jj workspace; the task id is in $LUVUS_TASK_ID and the branch is luvus/$LUVUS_TASK_ID. Make every edit here, never in the main checkout.'
    $"- End every change description with a `Fixes #($issue.number)` line, or `Refs #($issue.number)` for a change that only prepares the fix, so delivery closes the issue."
    '- Ship with `luvus-ship --task $LUVUS_TASK_ID` once the stack is ready; it runs prek, the gate, and the merge. Never push yourself.'
    $"- When the issue is unclear, needs a decision only the owner can make, or turns out not to be worth doing, say why with `gh issue comment ($issue.number) --repo ($repo)` and stop, leaving the task in review."
  ] | where {|l| $l != null } | str join "\n" | str replace --all --regex '\n{3,}' "\n\n"
}

# ── Side effects ─────────────────────────────────────────────────────────

# A substituted setting, or null when the build left it unset.
def configured [v: string]: nothing -> any {
  if ($v | str starts-with '@') or ($v | str trim) == '' { null } else { $v }
}

def --wrapped luvus-json [...args: string] {
  let r = (^$LUVUS ...$args | complete)
  let reply = (try { $r.stdout | from json } catch { null })
  if $reply == null {
    error make { msg: $"luvus ($args | str join ' ') failed: ($r.stderr | str trim)" }
  }
  if ($reply.error? != null) {
    error make { msg: $"luvus ($args | str join ' '): ($reply.error.code? | default ''): ($reply.error.message? | default '')" }
  }
  $reply.result
}

def --wrapped gh-ok [...args: string] {
  let r = (^gh ...$args | complete)
  if $r.exit_code != 0 {
    error make { msg: $"gh ($args | first 2 | str join ' ') failed: ($r.stderr | str trim)" }
  }
  $r.stdout
}

# This checkout's GitHub repository, as OWNER/NAME.
def current-repo [] {
  gh-ok repo view --json nameWithOwner | from json | get nameWithOwner
}

# The luvus workspace whose directory is this repository's main checkout,
# as luvus-task-start finds it: with several projects open, luvus needs it
# for a task made outside a Luvus pane.
def workspace-for-repo [] {
  let common = (^git rev-parse --path-format=absolute --git-common-dir | complete)
  if $common.exit_code != 0 { error make { msg: 'not in a Git checkout; pass --workspace-id' } }
  let root = ($common.stdout | str trim | path dirname)
  let matches = (luvus-json workspace list | get workspaces | where cwd == $root)
  if ($matches | is-empty) {
    error make { msg: $"no luvus workspace is open at ($root); pass --workspace-id" }
  }
  $matches | first | get workspace_id
}

def read-issue [repo: string, n: int] {
  gh-ok issue view ($n | into string) --repo $repo --json number,title,body,url,state,labels,assignees | from json
}

# Create the two labels, or bring their colour and description up to date.
def ensure-labels [repo: string] {
  for l in $LABELS {
    ^gh label create $l.name --repo $repo --color $l.color --description $l.description --force | complete | ignore
  }
}

def claim-on-github [repo: string, n: int, task: string] {
  ensure-labels $repo
  gh-ok issue edit ($n | into string) --repo $repo --add-assignee '@me' --add-label $CLAIMED | ignore
  # Absent labels are fine to remove; gh only complains.
  ^gh issue edit ($n | into string) --repo $repo --remove-label $READY | complete | ignore
  gh-ok issue comment ($n | into string) --repo $repo --body $"Picked up as luvus task ($task) on branch `luvus/($task)`." | ignore
}

def claim [n: int, repo: string, agent: string, workspace: string, --task: string, --new, --auto, --no-start] {
  let issue = (read-issue $repo $n)
  if ($issue.state | str upcase) != 'OPEN' {
    error make { msg: $"issue #($n) is ($issue.state | str downcase)" }
  }
  let tasks = (luvus-json task list | get tasks)
  let existing = (task-for $tasks $n)
  if $existing != null {
    error make { msg: $"issue #($n) is already ($existing.id) \(($existing.status)\): ($existing.title)" }
  }
  let id = if $task != null {
    # Attach the issue to a queued task: the briefing goes in front of
    # what the task already said.
    let t = ($tasks | where id == $task | get --optional 0)
    if $t == null { error make { msg: $"no task ($task) on the board" } }
    if $t.status != 'queued' { error make { msg: $"($task) is ($t.status); only a queued task takes an issue" } }
    luvus-json task update $task --prompt (attached-prompt (briefing $issue $repo) $t.prompt?) | ignore
    $task
  } else {
    let overlaps = (overlapping-tasks $tasks $issue.title)
    if ($overlaps | is-not-empty) and not $new {
      let list = ($overlaps | each {|o| $"($o.id) \(($o.title)\)" } | str join ', ')
      error make { msg: $"issue #($n) looks like queued work already on the board: ($list). Attach it with `luvus-issue ($n) --task ($overlaps | first | get id)`, or pass --new for a task of its own." }
    }
    (luvus-json task add $"($issue.title) \(#($n)\)" --prompt (briefing $issue $repo) --gate $GATE --workspace-id $workspace).task.id
  }
  luvus-json task update $id --note (issue-note $n) | ignore
  luvus-json task update $id --note $"agent ($agent)" | ignore
  if $auto { luvus-json task update $id --note auto | ignore }
  claim-on-github $repo $n $id
  let started = if $auto or $no_start {
    if $auto { 'left to luvus-autopilot' } else { 'not started' }
  } else {
    ^$TASK_START $id --agent $agent --workspace-id $workspace
    $"started with ($agent)"
  }
  { issue: $n, task: $id, branch: $"luvus/($id)", worker: $started, url: $issue.url }
}

# ── Commands ─────────────────────────────────────────────────────────────

# Claim issue N and start a worker on it.
def main [
  number: int               # the issue
  --agent: string           # worker agent; defaults to the configured one
  --auto                    # leave the start to luvus-autopilot
  --no-start                # make the task and claim the issue only
  --task: string            # attach the issue to this queued task instead
  --new                     # a task of its own even when queued work overlaps
  --repo: string            # OWNER/NAME; defaults to this checkout's
  --workspace-id: string    # luvus workspace; defaults to this checkout's
] {
  let repo = ($repo | default (current-repo))
  let agent = ($agent | default (configured $AGENT) | default opencode)
  let workspace = ($workspace_id | default (workspace-for-repo))
  claim $number $repo $agent $workspace --task=$task --new=$new --auto=$auto --no-start=$no_start
}

# Claim every READY issue nothing has claimed, while the board has room.
def "main sync" [
  --repo: string
  --agent: string
  --workspace-id: string
  --dry-run                 # print the decision only
] {
  let repo = ($repo | default (current-repo))
  let agent = ($agent | default (configured $AGENT) | default opencode)
  let issues = (gh-ok issue list --repo $repo --state open --label $READY --limit 100 --json number,title,state,labels,assignees | from json)
  let p = (plan-sync $issues (luvus-json task list | get tasks) --cap $CAP)
  if $dry_run { return $p }
  let workspace = ($workspace_id | default (workspace-for-repo))
  let claimed = ($p.claims | each {|n|
    try { claim $n $repo $agent $workspace --auto } catch {|e| { issue: $n, error: $e.msg } }
  })
  $p | insert claimed $claimed
}

# Print the task prompt issue N would get.
def "main briefing" [number: int, --repo: string] {
  let repo = ($repo | default (current-repo))
  briefing (read-issue $repo $number) $repo
}

# Print sync's decision for an `issue list --json` reply and a `luvus task
# list` reply, as JSON.
def "main plan-sync" [issues: path, tasks: path, --cap: int = 6] {
  let t = (open $tasks)
  let t = if ($t | describe) =~ '^(list|table)' { $t } else { $t.result?.tasks? | default ($t.tasks? | default []) }
  plan-sync (open $issues) $t --cap $cap | to json
}
