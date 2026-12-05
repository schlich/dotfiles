# luvus-issue: work a Tangled issue as a luvus task.
#
# The repository's issues are `org.tangled.track.ticket` records (a ticket
# without `targetBranch`) in the repository DID's account on its knot, read
# with the knot's public `com.atproto.repo.listRecords`. A ticket's labels
# are `tangledLabels: [{key}]`, each key the record key of an
# `org.tangled.label.definition {name, color}` in the same account. Tickets
# have no sequential numbers: an issue is named by its record key (a TID),
# as its web URL is (WEB/issues/RKEY).
#
# `luvus-issue RKEY` claims that issue and starts a worker on it:
#   1. reads the issue;
#   2. refuses when a task on the board already works it (its `issue RKEY`
#      note), or when the issue is not open; and when a queued task no issue
#      claims shares most of its title's words, as the nixpkgs-watch timer's
#      tasks do, names it: `--task ID` attaches the issue to that task,
#      putting the briefing in front of its prompt, and `--new` makes a task
#      anyway;
#   3. adds a task titled `TITLE (issue RKEY)`, gated like every task, whose
#      prompt carries the issue and the jj-graph workflow (the
#      jj-graph-workflow skill), with the notes `issue RKEY` and
#      `agent AGENT`;
#   4. records the claim in a local ledger, so `sync` never claims it again;
#   5. starts the worker with luvus-task-start, or with --auto leaves the
#      task to luvus-autopilot, which starts it with the agent its note names.
#
# Nothing is written back to Tangled: assigning, labelling, and commenting
# are record writes through the knot, which need an authenticated AT
# Protocol session this tool does not hold. The ledger stands in for the
# `in-progress` label, and Tangled does not close an issue from a commit
# message, so the owner closes it once its changes are delivered.
#
# `luvus-issue sync` does the same with --auto for every open issue labelled
# READY that nothing claimed yet, while the board has room under its limit of
# six open tasks (github:schlich/honeycomb). The luvus-issue-sync timer runs
# it on the host that delivers.
#
# Usage:
#   luvus-issue RKEY [--agent A] [--auto] [--no-start] [--task ID | --new]
#                                                     claim RKEY and start on it
# RKEY may also be the issue's web URL. The task goes to the luvus workspace
# open at this checkout, or the one --workspace-id names.
#   luvus-issue sync [--dry-run]                      claim the READY issues
#   luvus-issue briefing RKEY                         print RKEY's task prompt
#   luvus-issue plan-sync TICKETS.json TASKS.json [--labels LABELS.json]
#                                                     sync's decision, no actions
#
# LUVUS_ISSUE_TICKETS and LUVUS_ISSUE_LABELS name files holding listRecords
# replies to read instead of the knot, and LUVUS_ISSUE_LEDGER the ledger.

# Substituted at build time.
const LUVUS = '@luvus@'
const TASK_START = '@taskStart@'
const GATE = '@gate@'
const AGENT = '@agent@'
const KNOT = '@knot@'
const REPO_DID = '@repoDid@'
const WEB = '@web@'
const CAP = 6
const READY = 'agent-ready'
const CLAIMED = 'in-progress'
const TICKET = 'org.tangled.track.ticket'
const LABEL = 'org.tangled.label.definition'
# Board states that count as open work.
const OPEN = [queued running review blocked failed done]

# ── Pure: the tests run these against fixtures ───────────────────────────

def issue-note [id: string]: nothing -> string { $"issue ($id)" }

# The record key at the end of an AT URI or web URL.
def rkey-of [ref: string]: nothing -> string { $ref | str trim | str trim --right --char '/' | split row '/' | last }

# The text of a markup union (`{text}`), or the value itself.
def markup-text [v: any]: nothing -> string {
  if $v == null { '' } else if ($v | describe) =~ '^record' { $v.text? | default '' } else { $v | into string }
}

# Issues from a listRecords reply of tickets and one of label definitions:
# pull requests (tickets with targetBranch) dropped, label keys named.
export def issues-from-records [tickets: any, labels: any = null, --web: string = '']: nothing -> list<any> {
  let records = {|reply| if $reply == null { [] } else if ($reply | describe) =~ '^(list|table)' { $reply } else { $reply.records? | default [] } }
  let names = (do $records $labels | each {|r| { key: (rkey-of $r.uri), name: ($r.value.name? | default (rkey-of $r.uri)) } })
  do $records $tickets
  | where {|r| ($r.value.targetBranch? | default '') == '' }
  | each {|r|
      let id = (rkey-of $r.uri)
      let v = $r.value
      {
        id: $id
        uri: $r.uri
        title: (markup-text $v.title?)
        body: (markup-text $v.body?)
        state: ($v.state? | default open)
        labels: ($v.tangledLabels? | default [] | each {|l|
          let key = ($l.key? | default '')
          $names | where key == $key | get --optional 0.name | default $key
        })
        assignees: ($v.assignees? | default [])
        createdAt: ($v.createdAt? | default '')
        url: (if $web == '' { $r.uri } else { $"($web)/issues/($id)" })
      }
    }
}

# Issue keys that open tasks on the board are working.
export def claimed-ids [tasks: list<any>]: nothing -> list<string> {
  $tasks
  | where {|t| ($t.status? | default '') in $OPEN }
  | each {|t| $t.notes? | default [] | each {|n| $n | into string | str trim } }
  | flatten
  | parse --regex '^issue (?<id>\S+)$'
  | get id
  | uniq
}

# The open task working issue ID, or null.
export def task-for [tasks: list<any>, id: string]: nothing -> any {
  $tasks
  | where {|t| ($t.status? | default '') in $OPEN }
  | where {|t| $t.notes? | default [] | any {|x| ($x | into string | str trim) == (issue-note $id) } }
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
  | where {|t| not ($t.notes? | default [] | any {|n| ($n | into string | str trim) =~ '^issue \S+$' }) }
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
# assigned, not already on the board or in the ledger (`claimed`), oldest
# first, up to the room left under CAP open tasks. An issue a queued task
# already covers is not claimed but listed under `overlapping`, for a
# person to attach with `luvus-issue RKEY --task ID`.
export def plan-sync [issues: list<any>, tasks: list<any>, --cap: int = 6, --claimed: list<string> = []]: nothing -> record {
  let open_tasks = ($tasks | where {|t| ($t.status? | default '') in $OPEN } | length)
  let room = ([($cap - $open_tasks) 0] | math max)
  let taken = (claimed-ids $tasks | append $claimed | uniq)
  let candidates = ($issues
    | where {|i| ($i.state? | default open | str downcase) == 'open' }
    | where {|i| $READY in ($i.labels? | default []) and $CLAIMED not-in ($i.labels? | default []) }
    | where {|i| ($i.assignees? | default [] | is-empty) }
    | where {|i| $i.id not-in $taken }
    | sort-by createdAt id
    | insert overlaps {|i| overlapping-tasks $tasks ($i.title? | default '') | get id })
  let fresh = ($candidates | where {|i| $i.overlaps | is-empty })
  {
    room: $room
    claims: ($fresh | first $room | get id)
    waiting: ($fresh | skip $room | get id)
    overlapping: ($candidates | where {|i| $i.overlaps | is-not-empty } | each {|i| { issue: $i.id, tasks: $i.overlaps } })
  }
}

# The task prompt: the issue, then how to work it.
export def briefing [issue: record, repo: string]: nothing -> string {
  let body = ($issue.body? | default '' | str trim)
  let labels = ($issue.labels? | default [] | where $it not-in [$READY $CLAIMED])
  [
    $"Work Tangled issue ($issue.id) of ($repo): ($issue.title)"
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
    $"- End every change description with a `Refs: ($issue.url)` line. Tangled does not close issues from commit messages; the owner closes it once the change is delivered."
    '- Ship with `luvus-ship --task $LUVUS_TASK_ID` once the stack is ready; it runs prek, the gate, and the merge. Never push yourself.'
    '- When the issue is unclear, needs a decision only the owner can make, or turns out not to be worth doing, say why in a task note (`luvus task update $LUVUS_TASK_ID --note ...`) and stop, leaving the task in review; the owner answers on the issue.'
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

def repo-did [repo: any]: nothing -> string {
  let did = ($repo | default (configured $REPO_DID))
  if $did == null { error make { msg: 'no repository DID configured; pass --repo DID' } }
  $did
}

def web-base [repo: string]: nothing -> string {
  if $repo == (configured $REPO_DID) { configured $WEB | default '' } else { '' }
}

# How the briefing names the repository: its web page, or its DID.
def repo-name [repo: string]: nothing -> string {
  let web = (web-base $repo)
  if $web == '' { $repo } else { $web }
}

# Every record of a collection in the repository's account on its knot,
# page by page; or the listRecords reply in the file `fixture` names.
def list-records [repo: string, collection: string, fixture: any]: nothing -> list<any> {
  if $fixture != null { return (open $fixture | get --optional records | default []) }
  let knot = (configured $KNOT)
  if $knot == null { error make { msg: 'no knot configured' } }
  mut records = []
  mut cursor = ''
  loop {
    let params = { repo: $repo, collection: $collection, limit: 100 }
    let query = (if $cursor == '' { $params } else { $params | insert cursor $cursor } | url build-query)
    let reply = (http get $"https://($knot)/xrpc/com.atproto.repo.listRecords?($query)")
    $records = ($records | append ($reply.records? | default []))
    $cursor = ($reply.cursor? | default '')
    if $cursor == '' or ($reply.records? | default [] | is-empty) { break }
  }
  $records
}

def read-issues [repo: string] {
  let tickets = (list-records $repo $TICKET $env.LUVUS_ISSUE_TICKETS?)
  let labels = (list-records $repo $LABEL $env.LUVUS_ISSUE_LABELS?)
  issues-from-records $tickets $labels --web (web-base $repo)
}

def read-issue [repo: string, id: string] {
  let issue = (read-issues $repo | where id == $id | get --optional 0)
  if $issue == null { error make { msg: $"no issue ($id) in ($repo)" } }
  $issue
}

# Issues claimed before, which sync leaves alone even once their tasks are
# gone from the board.
def ledger-path [] {
  $env.LUVUS_ISSUE_LEDGER? | default ($env.XDG_STATE_HOME? | default ($env.HOME | path join .local state) | path join luvus-issue claimed.jsonl)
}

def ledger-ids [] {
  let p = (ledger-path)
  if not ($p | path exists) { return [] }
  open --raw $p | lines | where {|l| $l | str trim | is-not-empty } | each {|l| try { $l | from json | get issue } catch { null } } | compact
}

def record-claim [id: string, task: string] {
  let p = (ledger-path)
  mkdir ($p | path dirname)
  $"({ issue: $id, task: $task, at: (date now | format date '%+') } | to json --raw)\n" | save --append $p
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

def claim [id: string, repo: string, agent: string, workspace: string, --task: string, --new, --auto, --no-start] {
  let issue = (read-issue $repo $id)
  if ($issue.state | str downcase) != 'open' {
    error make { msg: $"issue ($id) is ($issue.state)" }
  }
  let tasks = (luvus-json task list | get tasks)
  let existing = (task-for $tasks $id)
  if $existing != null {
    error make { msg: $"issue ($id) is already ($existing.id) \(($existing.status)\): ($existing.title)" }
  }
  let tid = if $task != null {
    # Attach the issue to a queued task: the briefing goes in front of
    # what the task already said.
    let t = ($tasks | where id == $task | get --optional 0)
    if $t == null { error make { msg: $"no task ($task) on the board" } }
    if $t.status != 'queued' { error make { msg: $"($task) is ($t.status); only a queued task takes an issue" } }
    luvus-json task update $task --prompt (attached-prompt (briefing $issue (repo-name $repo)) $t.prompt?) | ignore
    $task
  } else {
    let overlaps = (overlapping-tasks $tasks $issue.title)
    if ($overlaps | is-not-empty) and not $new {
      let list = ($overlaps | each {|o| $"($o.id) \(($o.title)\)" } | str join ', ')
      error make { msg: $"issue ($id) looks like queued work already on the board: ($list). Attach it with `luvus-issue ($id) --task ($overlaps | first | get id)`, or pass --new for a task of its own." }
    }
    (luvus-json task add $"($issue.title) \(issue ($id)\)" --prompt (briefing $issue (repo-name $repo)) --gate $GATE --workspace-id $workspace).task.id
  }
  luvus-json task update $tid --note (issue-note $id) | ignore
  luvus-json task update $tid --note $"agent ($agent)" | ignore
  if $auto { luvus-json task update $tid --note auto | ignore }
  record-claim $id $tid
  let started = if $auto or $no_start {
    if $auto { 'left to luvus-autopilot' } else { 'not started' }
  } else {
    ^$TASK_START $tid --agent $agent --workspace-id $workspace
    $"started with ($agent)"
  }
  { issue: $id, task: $tid, branch: $"luvus/($tid)", worker: $started, url: $issue.url }
}

# ── Commands ─────────────────────────────────────────────────────────────

# Claim an issue and start a worker on it.
def main [
  issue: string             # the issue's record key, or its web URL
  --agent: string           # worker agent; defaults to the configured one
  --auto                    # leave the start to luvus-autopilot
  --no-start                # make the task and claim the issue only
  --task: string            # attach the issue to this queued task instead
  --new                     # a task of its own even when queued work overlaps
  --repo: string            # repository DID; defaults to the configured one
  --workspace-id: string    # luvus workspace; defaults to this checkout's
] {
  let repo = (repo-did $repo)
  let agent = ($agent | default (configured $AGENT) | default opencode)
  let workspace = ($workspace_id | default (workspace-for-repo))
  claim (rkey-of $issue) $repo $agent $workspace --task=$task --new=$new --auto=$auto --no-start=$no_start
}

# Claim every READY issue nothing has claimed, while the board has room.
def "main sync" [
  --repo: string
  --agent: string
  --workspace-id: string
  --dry-run                 # print the decision only
] {
  let repo = (repo-did $repo)
  let agent = ($agent | default (configured $AGENT) | default opencode)
  let p = (plan-sync (read-issues $repo) (luvus-json task list | get tasks) --cap $CAP --claimed (ledger-ids))
  if $dry_run { return $p }
  let workspace = ($workspace_id | default (workspace-for-repo))
  let claimed = ($p.claims | each {|id|
    try { claim $id $repo $agent $workspace --auto } catch {|e| { issue: $id, error: $e.msg } }
  })
  $p | insert claimed $claimed
}

# Print the task prompt an issue would get.
def "main briefing" [issue: string, --repo: string] {
  let repo = (repo-did $repo)
  briefing (read-issue $repo (rkey-of $issue)) (repo-name $repo)
}

# Print sync's decision for listRecords replies of tickets (and label
# definitions) and a `luvus task list` reply, as JSON.
def "main plan-sync" [
  tickets: path, tasks: path
  --labels: path
  --cap: int = 6
  --claimed: string = ''    # comma-separated keys of issues in the ledger
] {
  let t = (open $tasks)
  let t = if ($t | describe) =~ '^(list|table)' { $t } else { $t.result?.tasks? | default ($t.tasks? | default []) }
  let l = if $labels == null { null } else { open $labels }
  let ledger = ($claimed | split row ',' | each {|s| $s | str trim } | where $it != '')
  plan-sync (issues-from-records (open $tickets) $l) $t --cap $cap --claimed $ledger | to json
}
