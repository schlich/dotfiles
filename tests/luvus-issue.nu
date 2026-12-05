# luvus-issue's decisions against fixture Tangled records and boards,
# without a knot or a luvus server.
# Usage: nu luvus-issue.nu <luvus-issue script>

const REPO = 'did:plc:repoxyz'

# An issue's record key: tickets have no numbers, so the fixtures name them
# by `n` and order them by the creation time `n` gives.
def rk [n: int] { $"3issue($n | fill --alignment right --character '0' --width 3)" }

# A listRecords entry for an org.tangled.track.ticket. Labels are
# definition keys, as tangledLabels holds them.
def ticket [n: int, --labels: list<string> = [ready], --assignees: list<string> = [], --state: string = 'open', --title: string = '', --body: string = '', --pull] {
  let value = {
    '$type': 'org.tangled.track.ticket'
    title: { text: (if $title == '' { $"issue ($n)" } else { $title }) }
    body: { text: $body }
    state: $state
    tangledLabels: ($labels | each {|l| { '$type': 'org.tangled.label.defs#labelToken', key: $l } })
    assignees: $assignees
    createdAt: $"2026-12-01T00:($n | fill --alignment right --character '0' --width 2):00Z"
  }
  {
    uri: $"at://($REPO)/org.tangled.track.ticket/(rk $n)"
    cid: 'bafyfixture'
    value: (if $pull { $value | insert targetBranch main } else { $value })
  }
}

# The repository's label catalogue: record key to name.
const LABEL_DEFS = [[key name]; [ready agent-ready] [wip in-progress] [bug bug]]
def labels-reply [] {
  { records: ($LABEL_DEFS | each {|l| { uri: $"at://($REPO)/org.tangled.label.definition/($l.key)", cid: 'bafylabel', value: { name: $l.name, color: '#0e8a16', createdAt: '2026-12-01T00:00:00Z' } } }) }
}

def task [id: string, status: string, --notes: list<string> = [], --title: string = ''] {
  { id: $id, title: (if $title == '' { $"task ($id)" } else { $title }), status: $status, notes: $notes }
}

def main [script: string] {
  let dir = (mktemp --directory)
  let labels = ($dir | path join labels.json)
  labels-reply | to json | save $labels
  let full = (1..6 | each {|i| task $"t($i)" queued })
  let cases = [
    [name tickets tasks claimed expect];
    ["claims the ready issues, oldest first"
      [(ticket 12) (ticket 10) (ticket 11 --labels [bug])] [] []
      { claims: [(rk 10) (rk 12)], waiting: [], room: 6 }]
    ["pull requests are not issues"
      [(ticket 1 --pull) (ticket 2)] [] []
      { claims: [(rk 2)] }]
    ["skips issues already claimed, assigned, or on the board"
      [(ticket 1 --labels [ready wip]) (ticket 2 --assignees [did:plc:someone]) (ticket 3) (ticket 4)]
      [(task t9 running --notes [$"issue (rk 3)"])] []
      { claims: [(rk 4)] }]
    ["an issue in the ledger is never claimed again"
      [(ticket 3) (ticket 4)] [(task t9 merged --notes [$"issue (rk 3)"])] [(rk 3)]
      { claims: [(rk 4)] }]
    ["an issue whose task merged, not in the ledger, can be claimed again"
      [(ticket 3)] [(task t9 merged --notes [$"issue (rk 3)"])] []
      { claims: [(rk 3)] }]
    ["claims only as many as the board has room for"
      [(ticket 1) (ticket 2) (ticket 3)] ($full | first 4) []
      { room: 2, claims: [(rk 1) (rk 2)], waiting: [(rk 3)] }]
    ["a full board claims nothing"
      [(ticket 1)] $full []
      { room: 0, claims: [], waiting: [(rk 1)] }]
    ["merged tasks leave room"
      [(ticket 1)] ($full | each {|t| $t | update status merged }) []
      { room: 6, claims: [(rk 1)] }]
    ["closed and completed issues are never claimed"
      [(ticket 1 --state closed) (ticket 2 --state completed)] [] []
      { claims: [] }]
    # On 2026-12-05 the nixpkgs-watch timer had queued t108 for the work
    # issue #254 asked for.
    ["an issue queued work already covers is listed, not claimed"
      [(ticket 54 --title 'Drop the local nushell build: nixpkgs ships nushell 0.117.0') (ticket 55 --title 'Local flake evaluation fails unpacking the nix-effects .zip input')]
      [(task t108 queued --title "nushell: use nixpkgs' 0.117.0, drop the overlay")] []
      { claims: [(rk 55)], overlapping: [{ issue: (rk 54), tasks: [t108] }] }]
    ["a title sharing one word is no overlap"
      [(ticket 7 --title 'nushell: completions are slow')]
      [(task t1 queued --title 'nushell: drop the overlay')] []
      { claims: [(rk 7)], overlapping: [] }]
    ["running tasks and tasks another issue claims are no overlap"
      [(ticket 8 --title 'Drop the nushell overlay now')]
      [(task t1 running --title 'nushell: drop the overlay') (task t2 queued --title 'nushell: drop the overlay' --notes [$"issue (rk 3)"])] []
      { claims: [(rk 8)], overlapping: [] }]
  ]
  mut failures = 0
  for c in ($cases | enumerate) {
    let i = ($dir | path join $"tickets-($c.index).json")
    let t = ($dir | path join $"tasks-($c.index).json")
    { records: $c.item.tickets, cursor: null } | to json | save $i
    { result: { tasks: $c.item.tasks } } | to json | save $t
    let r = (^nu --no-config-file $script plan-sync $i $t --labels $labels --claimed ($c.item.claimed | str join ',') | complete)
    let got = (try { $r.stdout | from json } catch { null })
    let bad = if $got == null { ['no decision'] } else {
      $c.item.expect | transpose key want | where {|e| ($got | get $e.key) != $e.want } | each {|e| $"($e.key): want ($e.want | to nuon) got ($got | get $e.key | to nuon)" }
    }
    let ok = ($r.exit_code == 0 and ($bad | is-empty))
    print $"(if $ok { 'ok  ' } else { 'FAIL' }) luvus-issue: ($c.item.name)"
    if not $ok {
      print $"     ($bad | str join '; ') stderr: ($r.stderr | str trim)"
      $failures += 1
    }
  }

  # The briefing, read from fixture records as `luvus-issue briefing`
  # reads the knot: it names the issue, links it, and points at the
  # workflow. LUVUS_ISSUE_TICKETS and LUVUS_ISSUE_LABELS keep it offline.
  let tickets = ($dir | path join briefing-tickets.json)
  { records: [(ticket 7 --title 'Fix it' --body 'It is broken.' --labels [bug ready]) (ticket 8 --pull)] } | to json | save $tickets
  let text = (with-env { LUVUS_ISSUE_TICKETS: $tickets, LUVUS_ISSUE_LABELS: $labels } {
    ^nu --no-config-file $script briefing $"https://tangled.example/alice/proj/issues/(rk 7)" --repo $REPO | complete
  })
  let checks = [
    ['names the issue' $"Work Tangled issue (rk 7) of ($REPO): Fix it"]
    ['carries its text' 'It is broken.']
    ['refers to it in each change' 'Refs: ']
    ['says delivery does not close it' 'Tangled does not close issues']
    ['points at the workflow skill' 'jj-graph-workflow skill']
    ['ships with luvus-ship' 'luvus-ship --task $LUVUS_TASK_ID']
    ['keeps its own labels, by name' 'Labels: bug']
  ]
  for check in $checks {
    let ok = ($text.exit_code == 0 and ($text.stdout | str contains $check.1))
    print $"(if $ok { 'ok  ' } else { 'FAIL' }) luvus-issue briefing: ($check.0)"
    if not $ok {
      print $"     stdout: ($text.stdout | str trim) stderr: ($text.stderr | str trim)"
      $failures += 1
    }
  }
  if ($text.stdout | str contains 'agent-ready') {
    print 'FAIL luvus-issue briefing: drops the workflow labels'
    $failures += 1
  } else {
    print 'ok   luvus-issue briefing: drops the workflow labels'
  }
  # A pull request is no issue to brief.
  let pull = (with-env { LUVUS_ISSUE_TICKETS: $tickets, LUVUS_ISSUE_LABELS: $labels } {
    ^nu --no-config-file $script briefing (rk 8) --repo $REPO | complete
  })
  let ok = ($pull.exit_code != 0)
  print $"(if $ok { 'ok  ' } else { 'FAIL' }) luvus-issue briefing: a pull request is not an issue"
  if not $ok { $failures += 1 }
  # An attached task keeps what it said, after the briefing.
  let attached = (^nu --no-config-file -c $"use ($script) attached-prompt; attached-prompt 'BRIEF' 'OLD STEPS'" | complete)
  let ok = ($attached.exit_code == 0 and ($attached.stdout | str trim) == "BRIEF\n\n## Steps already worked out\n\nOLD STEPS")
  print $"(if $ok { 'ok  ' } else { 'FAIL' }) luvus-issue attach: the briefing goes before the task's own prompt"
  if not $ok { print $"     stdout: ($attached.stdout | str trim) stderr: ($attached.stderr | str trim)"; $failures += 1 }
  if $failures > 0 { exit 1 }
}
