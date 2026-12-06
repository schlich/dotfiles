# luvus-issue: work a Tangled issue in a jj workspace, with an agent in Rex.
#
# The repository's issues are `org.tangled.track.ticket` records (a ticket
# without `targetBranch`) in the repository DID's account on its knot, read
# with the knot's public `com.atproto.repo.listRecords`. A ticket's labels
# are `tangledLabels: [{key}]`, each key the record key of an
# `org.tangled.label.definition {name, color}` in the same account. Tickets
# have no sequential numbers: an issue is named by its record key (a TID),
# as its web URL is (WEB/issues/RKEY).
#
# `luvus-issue RKEY` claims that issue and starts an agent on it:
#   1. reads the issue, and refuses when it is not open or its workspace
#      already exists;
#   2. makes the colocated jj workspace `issue-RKEY` on trunk(), beside the
#      checkout under `.workspaces/` rather than inside it, so `path:.` in
#      the checkout never copies a workspace;
#   3. records the claim in a local ledger, so `sync` never claims it again;
#   4. starts AGENT there in a Rex session of the same name, with a prompt
#      that carries the issue and the jj-graph workflow (the
#      jj-graph-workflow skill). The agent ships by pushing its top change
#      with the `Deliver: auto` trailer, which homelab's autopilot delivers.
#
# Nothing is written back to Tangled: assigning, labelling, and commenting
# are record writes through the knot, which need an authenticated AT
# Protocol session this tool does not hold. The ledger stands in for the
# `in-progress` label, and Tangled does not close an issue from a commit
# message, so the owner closes it once its changes are delivered.
#
# `luvus-issue sync` does the same for every open issue labelled READY that
# nothing claimed yet, while fewer than six `issue-*` workspaces are open
# (github:schlich/honeycomb). The luvus-issue-sync timer runs it on the host
# that delivers. Removing a finished workspace (`jj workspace forget NAME`
# and its directory) makes room.
#
# Usage:
#   luvus-issue RKEY [--agent A] [--no-start]  claim RKEY and start on it
# RKEY may also be the issue's web URL. The workspace is made in the
# repository of this checkout, or of the one --checkout names.
#   luvus-issue sync [--dry-run]                      claim the READY issues
#   luvus-issue briefing RKEY                         print RKEY's prompt
#   luvus-issue plan-sync TICKETS.json [--labels LABELS.json] [--open N]
#                                                     sync's decision, no actions
#
# LUVUS_ISSUE_TICKETS and LUVUS_ISSUE_LABELS name files holding listRecords
# replies to read instead of the knot, and LUVUS_ISSUE_LEDGER the ledger.

# Substituted at build time; unsubstituted, as in the tests, jj and rex come
# from PATH.
const JJ = '@jj@'
const REX = '@rex@'
const AGENT = '@agent@'
const KNOT = '@knot@'
const REPO_DID = '@repoDid@'
const WEB = '@web@'
const CAP = 6
const READY = 'agent-ready'
const CLAIMED = 'in-progress'
const TICKET = 'org.tangled.track.ticket'
const LABEL = 'org.tangled.label.definition'
# The prefix of the jj workspaces this tool makes, one per claimed issue.
const PREFIX = 'issue-'

# ── Pure: the tests run these against fixtures ───────────────────────────

# The jj workspace, and Rex session, that works issue `id`.
export def workspace-name [id: string]: nothing -> string { $"($PREFIX)($id)" }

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

# Which READY issues `sync` claims: open, labelled READY, not CLAIMED, not
# assigned, not in the ledger (`claimed`), oldest first, up to the room
# `open` issue workspaces leave under CAP.
export def plan-sync [issues: list<any>, --cap: int = 6, --open: int = 0, --claimed: list<string> = []]: nothing -> record {
  let room = ([($cap - $open) 0] | math max)
  let fresh = ($issues
    | where {|i| ($i.state? | default open | str lowercase) == 'open' }
    | where {|i| $READY in ($i.labels? | default []) and $CLAIMED not-in ($i.labels? | default []) }
    | where {|i| ($i.assignees? | default [] | is-empty) }
    | where {|i| $i.id not-in $claimed }
    | sort-by createdAt id)
  {
    room: $room
    claims: ($fresh | first $room | get id)
    waiting: ($fresh | skip $room | get id)
  }
}

# The agent's prompt: the issue, then how to work it in `workspace`.
export def briefing [issue: record, repo: string, workspace: string]: nothing -> string {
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
    $"- ($workspace) is your own jj workspace, started on trunk\(\). Make every edit there, never in the main checkout."
    $"- End every change description with a `Refs: ($issue.url)` line. Tangled does not close issues from commit messages; the owner closes it once the change is delivered."
    "- Ship once publish_plan says the stack is ready: add the trailer line `Deliver: auto` after `Refs:` in the top change's description, then push it with `jj git push --change TOP`, TOP being that change. The spindle gates it, and homelab's autopilot delivers it to main. Push nothing else, and never main."
    '- When the issue is unclear, needs a decision only the owner can make, or turns out not to be worth doing, push nothing, say why in your last message, and stop; the owner reads this session and answers on the issue.'
  ] | where {|l| $l != null } | str join "\n" | str replace --all --regex '\n{3,}' "\n\n"
}

# The command that starts `agent` with `prompt` as its first message.
export def agent-command [agent: string, prompt: string]: nothing -> list<string> {
  match $agent {
    opencode => [opencode --prompt $prompt]
    _ => [$agent $prompt]
  }
}

# ── Side effects ─────────────────────────────────────────────────────────

# A substituted setting, or null when the build left it unset.
def configured [v: string]: nothing -> any {
  if ($v | str starts-with '@') or ($v | str trim) == '' { null } else { $v }
}

# An external tool and its output; a failure stops with its stderr.
def --wrapped call [exe: string, ...args: string] {
  let r = (^$exe ...$args | complete)
  if $r.exit_code != 0 {
    error make { msg: $"($exe | path basename) ($args | str join ' ') failed: ($r.stderr | str trim)" }
  }
  $r.stdout
}

def --wrapped jj-in [checkout: string, ...args: string] {
  call (configured $JJ | default jj) -R $checkout ...$args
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

# Issues claimed before, which sync leaves alone even once their workspaces
# are gone.
def ledger-path [] {
  $env.LUVUS_ISSUE_LEDGER? | default ($env.XDG_STATE_HOME? | default ($env.HOME | path join .local state) | path join luvus-issue claimed.jsonl)
}

def ledger-ids [] {
  let p = (ledger-path)
  if not ($p | path exists) { return [] }
  open --raw $p | lines | where {|l| $l | str trim | is-not-empty } | each {|l| try { $l | from json | get issue } catch { null } } | compact
}

def record-claim [claim: record] {
  let p = (ledger-path)
  mkdir ($p | path dirname)
  $"($claim | insert at (date now | format date '%+') | to json --raw)\n" | save --append $p
}

# The repository's main checkout: the parent of the shared .git directory of
# `dir`, which may be any of its workspaces.
def main-checkout [dir: string] {
  let common = (do { cd $dir; ^git rev-parse --path-format=absolute --git-common-dir } | complete)
  if $common.exit_code != 0 { error make { msg: $"($dir) is not in a Git checkout; pass --checkout" } }
  $common.stdout | str trim | path dirname
}

# The issue workspaces of the repository, by name.
def issue-workspaces [checkout: string] {
  jj-in $checkout --ignore-working-copy workspace list -T 'name ++ "\n"' | lines | where {|n| $n | str starts-with $PREFIX }
}

# Where issue workspace `name` goes: beside the checkout, never inside it.
def workspace-dir [checkout: string, name: string] {
  $checkout | path dirname | path join .workspaces ($checkout | path basename) $name
}

# Start `agent` in `dir` in a Rex session named `name`; return its ID.
def start-agent [agent: string, dir: string, name: string, prompt: string] {
  let reply = (call (configured $REX | default rex) new $name --cwd $dir --window $name --json -- ...(agent-command $agent $prompt))
  $reply | from json | get session_id
}

def claim [id: string, repo: string, checkout: string, agent: string, --no-start] {
  let issue = (read-issue $repo $id)
  if ($issue.state | str lowercase) != 'open' {
    error make { msg: $"issue ($id) is ($issue.state)" }
  }
  let name = (workspace-name $id)
  if $name in (issue-workspaces $checkout) {
    error make { msg: $"issue ($id) already has the workspace ($name)" }
  }
  let dir = (workspace-dir $checkout $name)
  if ($dir | path exists) { error make { msg: $"($dir) already exists" } }
  mkdir ($dir | path dirname)
  jj-in $checkout git fetch --remote origin | ignore
  jj-in $checkout workspace add --colocate --name $name --revision 'trunk()' $dir | ignore
  record-claim { issue: $id, workspace: $name, dir: $dir }
  let started = if $no_start { 'not started' } else {
    try {
      let session = (start-agent $agent $dir $name (briefing $issue (repo-name $repo) $dir))
      $"started ($agent) in Rex session ($session)"
    } catch {|e| $"not started: ($e.msg)" }
  }
  { issue: $id, workspace: $name, dir: $dir, agent: $started, url: $issue.url }
}

# ── Commands ─────────────────────────────────────────────────────────────

# Claim an issue and start an agent on it.
def main [
  issue: string             # the issue's record key, or its web URL
  --agent: string           # the agent to start; defaults to the configured one
  --no-start                # make the workspace and claim the issue only
  --repo: string            # repository DID; defaults to the configured one
  --checkout: string        # a checkout of the repository; defaults to this one
] {
  let repo = (repo-did $repo)
  let agent = ($agent | default (configured $AGENT) | default opencode)
  claim (rkey-of $issue) $repo (main-checkout ($checkout | default (pwd))) $agent --no-start=$no_start
}

# Claim every READY issue nothing has claimed, while issue workspaces have
# room.
def "main sync" [
  --repo: string
  --agent: string
  --checkout: string
  --dry-run                 # print the decision only
] {
  let repo = (repo-did $repo)
  let agent = ($agent | default (configured $AGENT) | default opencode)
  let checkout = (main-checkout ($checkout | default (pwd)))
  let p = (plan-sync (read-issues $repo) --cap $CAP --open (issue-workspaces $checkout | length) --claimed (ledger-ids))
  if $dry_run { return $p }
  let claimed = ($p.claims | each {|id|
    try { claim $id $repo $checkout $agent } catch {|e| { issue: $id, error: $e.msg } }
  })
  $p | insert claimed $claimed
}

# Print the prompt an issue's agent would get.
def "main briefing" [issue: string, --repo: string, --workspace: string = 'WORKSPACE'] {
  let repo = (repo-did $repo)
  briefing (read-issue $repo (rkey-of $issue)) (repo-name $repo) $workspace
}

# Print sync's decision for a listRecords reply of tickets (and one of label
# definitions), as JSON.
def "main plan-sync" [
  tickets: path
  --labels: path
  --cap: int = 6
  --open: int = 0           # issue workspaces already open
  --claimed: string = ''    # comma-separated keys of issues in the ledger
] {
  let l = if $labels == null { null } else { open $labels }
  let ledger = ($claimed | split row ',' | each {|s| $s | str trim } | where $it != '')
  plan-sync (issues-from-records (open $tickets) $l) --cap $cap --open $open --claimed $ledger | to json
}
