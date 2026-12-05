# luvus-issue's decisions against fixture issues and boards, without gh or a
# luvus server.
# Usage: nu luvus-issue.nu <luvus-issue script>

def issue [n: int, --labels: list<string> = [agent-ready], --assignees: list<string> = [], --state: string = 'OPEN'] {
  {
    number: $n, title: $"issue ($n)", state: $state
    labels: ($labels | each {|l| { name: $l } })
    assignees: ($assignees | each {|a| { login: $a } })
  }
}

def task [id: string, status: string, --notes: list<string> = []] {
  { id: $id, title: $"task ($id)", status: $status, notes: $notes }
}

def main [script: string] {
  let dir = (mktemp --directory)
  let full = (1..6 | each {|i| task $"t($i)" queued })
  let cases = [
    [name issues tasks expect];
    ["claims the ready issues, oldest first"
      [(issue 12) (issue 10) (issue 11 --labels [bug])] []
      { claims: [10 12], waiting: [], room: 6 }]
    ["skips issues already claimed, assigned, or on the board"
      [(issue 1 --labels [agent-ready in-progress]) (issue 2 --assignees [someone]) (issue 3) (issue 4)]
      [(task t9 running --notes ['issue #3'])]
      { claims: [4] }]
    ["an issue whose task merged can be claimed again"
      [(issue 3)] [(task t9 merged --notes ['issue #3'])]
      { claims: [3] }]
    ["claims only as many as the board has room for"
      [(issue 1) (issue 2) (issue 3)] ($full | first 4)
      { room: 2, claims: [1 2], waiting: [3] }]
    ["a full board claims nothing"
      [(issue 1)] $full
      { room: 0, claims: [], waiting: [1] }]
    ["merged tasks leave room"
      [(issue 1)] ($full | each {|t| $t | update status merged })
      { room: 6, claims: [1] }]
    ["closed issues are never claimed"
      [(issue 1 --state CLOSED)] []
      { claims: [] }]
  ]
  mut failures = 0
  for c in ($cases | enumerate) {
    let i = ($dir | path join $"issues-($c.index).json")
    let t = ($dir | path join $"tasks-($c.index).json")
    $c.item.issues | to json | save $i
    { result: { tasks: $c.item.tasks } } | to json | save $t
    let r = (^nu --no-config-file $script plan-sync $i $t | complete)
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

  # The briefing names the issue, closes it, and points at the workflow.
  let text = (^nu --no-config-file -c $"use ($script) briefing; briefing {number: 7, title: 'Fix it', body: 'It is broken.', url: 'https://example.test/7', labels: [{name: bug} {name: agent-ready}]} owner/repo" | complete)
  let checks = [
    ['names the issue' 'Work GitHub issue #7 of owner/repo: Fix it']
    ['carries its text' 'It is broken.']
    ['closes it on delivery' '`Fixes #7`']
    ['points at the workflow skill' 'jj-graph-workflow skill']
    ['ships with luvus-ship' 'luvus-ship --task $LUVUS_TASK_ID']
    ['keeps its own labels' 'Labels: bug']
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
  if $failures > 0 { exit 1 }
}
