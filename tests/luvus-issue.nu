# luvus-issue's decisions against fixture Tangled records, without a knot,
# a jj repository, or a Rex server.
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

def report [ok: bool, name: string, detail: string = ''] {
  print $"(if $ok { 'ok  ' } else { 'FAIL' }) ($name)"
  if not $ok and $detail != '' { print $"     ($detail)" }
  if $ok { 0 } else { 1 }
}

def main [script: string] {
  let dir = (mktemp --directory)
  let labels = ($dir | path join labels.json)
  labels-reply | to json | save $labels
  let cases = [
    [name tickets open claimed expect];
    ["claims the ready issues, oldest first"
      [(ticket 12) (ticket 10) (ticket 11 --labels [bug])] 0 []
      { claims: [(rk 10) (rk 12)], waiting: [], room: 6 }]
    ["pull requests are not issues"
      [(ticket 1 --pull) (ticket 2)] 0 []
      { claims: [(rk 2)] }]
    ["skips issues labelled in progress or assigned"
      [(ticket 1 --labels [ready wip]) (ticket 2 --assignees [did:plc:someone]) (ticket 4)] 0 []
      { claims: [(rk 4)] }]
    ["an issue in the ledger is never claimed again"
      [(ticket 3) (ticket 4)] 0 [(rk 3)]
      { claims: [(rk 4)] }]
    ["claims only as many as open workspaces leave room for"
      [(ticket 1) (ticket 2) (ticket 3)] 4 []
      { room: 2, claims: [(rk 1) (rk 2)], waiting: [(rk 3)] }]
    ["six open workspaces claim nothing"
      [(ticket 1)] 6 []
      { room: 0, claims: [], waiting: [(rk 1)] }]
    ["closed and completed issues are never claimed"
      [(ticket 1 --state closed) (ticket 2 --state completed)] 0 []
      { claims: [] }]
  ]
  mut failures = 0
  for c in ($cases | enumerate) {
    let i = ($dir | path join $"tickets-($c.index).json")
    { records: $c.item.tickets, cursor: null } | to json | save $i
    let r = (^nu --no-config-file $script plan-sync $i --labels $labels --open $c.item.open --claimed ($c.item.claimed | str join ',') | complete)
    let got = (try { $r.stdout | from json } catch { null })
    let bad = if $got == null { ['no decision'] } else {
      $c.item.expect | transpose key want | where {|e| ($got | get $e.key) != $e.want } | each {|e| $"($e.key): want ($e.want | to nuon) got ($got | get $e.key | to nuon)" }
    }
    $failures += (report ($r.exit_code == 0 and ($bad | is-empty)) $"luvus-issue: ($c.item.name)" $"($bad | str join '; ') stderr: ($r.stderr | str trim)")
  }

  # The briefing, read from fixture records as `luvus-issue briefing`
  # reads the knot: it names the issue, links it, and points at the
  # workflow. LUVUS_ISSUE_TICKETS and LUVUS_ISSUE_LABELS keep it offline.
  let tickets = ($dir | path join briefing-tickets.json)
  { records: [(ticket 7 --title 'Fix it' --body 'It is broken.' --labels [bug ready]) (ticket 8 --pull)] } | to json | save $tickets
  let text = (with-env { LUVUS_ISSUE_TICKETS: $tickets, LUVUS_ISSUE_LABELS: $labels } {
    ^nu --no-config-file $script briefing $"https://tangled.example/alice/proj/issues/(rk 7)" --repo $REPO --workspace /work/issue-x | complete
  })
  let checks = [
    ['names the issue' $"Work Tangled issue (rk 7) of ($REPO): Fix it"]
    ['carries its text' 'It is broken.']
    ['names its workspace' '/work/issue-x is your own jj workspace']
    ['refers to it in each change' 'Refs: ']
    ['says delivery does not close it' 'Tangled does not close issues']
    ['points at the workflow skill' 'jj-graph-workflow skill']
    ['ships with the Deliver trailer and a change push' 'Deliver: auto']
    ['pushes with jj' 'jj git push --change TOP']
    ['keeps its own labels, by name' 'Labels: bug']
  ]
  for check in $checks {
    $failures += (report ($text.exit_code == 0 and ($text.stdout | str contains $check.1)) $"luvus-issue briefing: ($check.0)" $"stdout: ($text.stdout | str trim) stderr: ($text.stderr | str trim)")
  }
  $failures += (report (not ($text.stdout | str contains 'agent-ready')) 'luvus-issue briefing: drops the workflow labels')
  $failures += (report (not ($text.stdout | str contains 'luvus')) 'luvus-issue briefing: mentions no luvus task or tool')
  # A pull request is no issue to brief.
  let pull = (with-env { LUVUS_ISSUE_TICKETS: $tickets, LUVUS_ISSUE_LABELS: $labels } {
    ^nu --no-config-file $script briefing (rk 8) --repo $REPO | complete
  })
  $failures += (report ($pull.exit_code != 0) 'luvus-issue briefing: a pull request is not an issue')

  # Each agent gets its prompt the way its CLI takes a first message.
  let command = {|agent: string|
    ^nu --no-config-file -c $"use ($script) agent-command; agent-command ($agent) 'PROMPT' | to json --raw" | complete | get stdout | str trim
  }
  $failures += (report ((do $command opencode) == '["opencode","--prompt","PROMPT"]') 'luvus-issue agent: OpenCode takes --prompt' (do $command opencode))
  $failures += (report ((do $command claude) == '["claude","PROMPT"]') 'luvus-issue agent: Claude takes the prompt as its argument' (do $command claude))
  $failures += (report ((do $command codex) == '["codex","PROMPT"]') 'luvus-issue agent: Codex takes the prompt as its argument' (do $command codex))
  let name = (^nu --no-config-file -c $"use ($script) workspace-name; workspace-name (rk 7)" | complete | get stdout | str trim)
  $failures += (report ($name == $"issue-(rk 7)") 'luvus-issue: an issue works in the workspace issue-RKEY' $name)

  # Claiming, on a throwaway colocated jj repository with a bare origin and
  # a Rex stub that logs what it was asked to start: the workspace is made
  # on trunk() beside the checkout, the claim is recorded, and the agent
  # starts in a Rex session named after the workspace. A second claim of
  # the same issue is refused.
  let origin = ($dir | path join origin.git)
  let checkout = ($dir | path join repos proj)
  ^git init --quiet --bare $origin
  ^git init --quiet -b main $checkout
  "# proj\n" | save ($checkout | path join README.md)
  ^git -C $checkout add --all
  ^git -C $checkout -c user.name=check -c user.email=check@localhost commit --quiet -m base
  ^git -C $checkout remote add origin $origin
  ^git -C $checkout push --quiet --set-upstream origin main
  let base = (^git -C $checkout rev-parse HEAD | str trim)
  let jj_config = ($dir | path join jj.toml)
  "[user]\nname = \"check\"\nemail = \"check@localhost\"\n" | save $jj_config
  let bin = ($dir | path join bin)
  mkdir $bin
  let rex_log = ($dir | path join rex.log)
  ["#!/bin/sh" $"printf '%s\\n' \"$@\" > '($rex_log)'" "echo '{\"session_id\":\"session:stub\"}'"] | str join "\n" | save ($bin | path join rex)
  ^chmod +x ($bin | path join rex)
  let claim_env = {
    PATH: ($env.PATH | each {|p| $p | split row (char esep) } | flatten | prepend $bin)
    JJ_CONFIG: $jj_config
    LUVUS_ISSUE_TICKETS: $tickets
    LUVUS_ISSUE_LABELS: $labels
    LUVUS_ISSUE_LEDGER: ($dir | path join claimed.jsonl)
  }
  with-env $claim_env { do { cd $checkout; ^jj --quiet git init --colocate } | complete | ignore }
  let claimed = (with-env $claim_env { ^nu --no-config-file $script (rk 7) --repo $REPO --checkout $checkout --agent claude | complete })
  let ws = ($dir | path join repos .workspaces proj $"issue-(rk 7)")
  let ws_parent = (with-env $claim_env { ^jj -R $ws --ignore-working-copy log --no-graph -r '@-' -T commit_id | complete | get stdout })
  let rex_args = (if ($rex_log | path exists) { open --raw $rex_log | lines } else { [] })
  $failures += (report ($claimed.exit_code == 0 and ($claimed.stdout | str contains 'session:stub')) 'luvus-issue claim: starts the agent in Rex' $"stdout: ($claimed.stdout | str trim) stderr: ($claimed.stderr | str trim)")
  $failures += (report (($ws | path join .git | path exists) and $ws_parent == $base) 'luvus-issue claim: a colocated jj workspace on trunk(), beside the checkout' $"parent ($ws_parent), base ($base)")
  $failures += (report (($rex_args | first 7) == [new $"issue-(rk 7)" --cwd $ws --window $"issue-(rk 7)" --json] and ($rex_args | skip 7 | first 2) == ['--' claude]) 'luvus-issue claim: the Rex session is named for the workspace and runs the agent there' ($rex_args | first 8 | to nuon))
  let ledger = ($dir | path join claimed.jsonl)
  $failures += (report ((if ($ledger | path exists) { open --raw $ledger | lines | each { from json } | get issue } else { [] }) == [(rk 7)]) 'luvus-issue claim: the ledger records the claim')
  let again = (with-env $claim_env { ^nu --no-config-file $script (rk 7) --repo $REPO --checkout $checkout --agent claude | complete })
  $failures += (report ($again.exit_code != 0 and ($again.stderr | str replace --all --regex '\s*\n\s*\|?\s*' ' ' | str contains 'already has the workspace')) 'luvus-issue claim: an issue with a workspace is not claimed twice' ($again.stderr | str trim))
  if $failures > 0 { exit 1 }
}
