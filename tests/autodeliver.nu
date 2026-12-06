# autodeliver's decisions, and a whole pass and delivery on throwaway jj
# repositories with stubbed systemctl, luvus-deliver, and notify-send.
# Usage: nu autodeliver.nu <autodeliver script>

def report [ok: bool, name: string, detail: string = ''] {
  print $"(if $ok { 'ok  ' } else { 'FAIL' }) ($name)"
  if not $ok and $detail != '' { print $"     ($detail)" }
  if $ok { 0 } else { 1 }
}

# deliver-plan's cases: the state it reads and what it should decide.
def deliver-cases [] {
  let now = '2026-11-24T12:00:00+00:00'
  let base = { head: 'b', main: 'a', seen: null, failed: null, running: false, now: $now, quiet: '10min' }
  [
    [name state expect];
    ['nothing to deliver without a ready change' ($base | merge { head: null }) { action: idle }]
    ['nothing to deliver when main is current' ($base | merge { head: 'a' }) { action: idle }]
    ['a new head starts the quiet period' $base { action: wait, seen_sha: b, seen_since: $now }]
    ['waits out the quiet period' ($base | merge { seen: { sha: b, since: '2026-11-24T11:55:00+00:00' } }) { action: wait, seen_since: '2026-11-24T11:55:00+00:00' }]
    ['delivers once the change has been quiet long enough' ($base | merge { seen: { sha: b, since: '2026-11-24T11:49:00+00:00' } }) { action: deliver }]
    ['a moved change restarts the quiet period' ($base | merge { seen: { sha: x, since: '2026-11-24T10:00:00+00:00' } }) { action: wait, seen_sha: b, seen_since: $now }]
    ['a running delivery is not started again' ($base | merge { running: true, seen: { sha: b, since: '2026-11-24T10:00:00+00:00' } }) { action: busy }]
    ['a head that failed is not retried' ($base | merge { failed: b, seen: { sha: b, since: '2026-11-24T10:00:00+00:00' } }) { action: stalled }]
    ['a new head after a failure is delivered as usual' ($base | merge { failed: x, seen: { sha: b, since: '2026-11-24T10:00:00+00:00' } }) { action: deliver }]
  ]
}

def main [script: string] {
  let script = ($script | path expand)
  let dir = (mktemp --directory)
  mut failures = 0

  for c in (deliver-cases | enumerate) {
    let f = ($dir | path join $"deliver-($c.index).json")
    $c.item.state | to json | save $f
    let r = (^nu --no-config-file $script plan-deliver $f | complete)
    let got = (try { $r.stdout | from json } catch { null })
    let view = if $got == null { null } else {
      { action: $got.action, seen_sha: $got.seen.sha?, seen_since: (try { $got.seen.since | into datetime | format date '%+' } catch { null }) }
    }
    let bad = if $view == null { ['no decision'] } else {
      $c.item.expect | transpose key want | where {|e|
        let have = ($view | get $e.key)
        if $e.key == 'seen_since' { ($have | into datetime) != ($e.want | into datetime) } else { $have != $e.want }
      } | each {|e| $"($e.key): want ($e.want | to nuon) got ($view | get $e.key | to nuon)" }
    }
    $failures += (report ($r.exit_code == 0 and ($bad | is-empty)) $"autodeliver plan: ($c.item.name)" $"($bad | str join '; ') stderr: ($r.stderr | str trim)")
  }

  let change = {|id: string, at: int| { change: $id, sha: $"sha-($id)", bookmark: $"push-($id)", committed: $at } }
  let three = [(do $change bbbb 300) (do $change cccc 100) (do $change dddd 200)]
  let ready_cases = [
    [name changes skip expect];
    ['no ready change picks nothing' [] null null]
    ['the oldest ready change goes first' $three null cccc]
    ['a failed change does not hold back newer ones' $three sha-cccc dddd]
    ['a failed change alone leaves nothing to pick' [(do $change cccc 100)] sha-cccc null]
  ]
  for c in ($ready_cases | enumerate) {
    let f = ($dir | path join $"ready-($c.index).json")
    $c.item.changes | to json | save $f
    let skip = if $c.item.skip == null { [] } else { [--skip $c.item.skip] }
    let r = (^nu --no-config-file $script plan-ready $f ...$skip | complete)
    let got = (try { $r.stdout | from json | get -o change } catch { 'unparsable' })
    $failures += (report ($r.exit_code == 0 and $got == $c.item.expect) $"autodeliver ready: ($c.item.name)" $"got ($got | to nuon) stderr: ($r.stderr | str trim)")
  }

  # A whole pass and delivery. An author's clone pushes two changes with
  # `jj git push --change`; only the one whose description says
  # `Deliver: auto` is picked. The delivery checkout is another clone.
  let origin = ($dir | path join origin.git)
  let author = ($dir | path join author)
  let checkout = ($dir | path join checkout)
  let jj_config = ($dir | path join jj.toml)
  "[user]\nname = \"check\"\nemail = \"check@localhost\"\n" | save $jj_config
  ^git init --quiet --bare $origin
  ^git init --quiet -b main $author
  "# proj\n" | save ($author | path join README.md)
  ^git -C $author add --all
  ^git -C $author -c user.name=check -c user.email=check@localhost commit --quiet -m base
  ^git -C $author remote add origin $origin
  ^git -C $author push --quiet --set-upstream origin main
  let bin = ($dir | path join bin)
  mkdir $bin
  let calls = ($dir | path join calls.log)
  let stub = {|name: string, body: list<string>|
    (["#!/bin/sh" $"echo \"($name) $*\" >> '($calls)'"] | append $body) | str join "\n" | save ($bin | path join $name)
    ^chmod +x ($bin | path join $name)
  }
  do $stub systemctl ['[ "$2" = is-active ] && { echo inactive; exit 3; }' 'exit 0']
  do $stub luvus-deliver ['exit ${DELIVER_EXIT:-0}']
  do $stub notify-send []
  let state = ($dir | path join state)
  let env_for = {
    PATH: ($env.PATH | each {|p| $p | split row (char esep) } | flatten | prepend $bin)
    JJ_CONFIG: $jj_config
    XDG_STATE_HOME: $state
    AUTODELIVER_REPO: $checkout
    AUTODELIVER_UNIT: autodeliver-run.service
    AUTODELIVER_QUIET: '0sec'
  }
  let jj_in = {|repo: string, args: list| with-env $env_for { ^jj -R $repo ...$args | complete } }
  with-env $env_for {
    do { cd $author; ^jj --quiet git init --colocate } | complete | ignore
    ^jj --quiet git clone --colocate $origin $checkout | complete | ignore
  }
  # A change for review only, then one that opts in on top of trunk.
  do $jj_in $author [new 'trunk()' -m 'review only'] | ignore
  "review\n" | save ($author | path join review.md)
  do $jj_in $author [git push --change @] | ignore
  do $jj_in $author [new 'trunk()' -m "ship it\n\nDeliver: auto"] | ignore
  "ship\n" | save ($author | path join ship.md)
  let pushed = (do $jj_in $author [git push --change @])
  let ready = (do $jj_in $author [log --no-graph -r @ -T change_id] | get stdout)
  let run = {|args: list| with-env $env_for { ^nu --no-config-file $script ...$args | complete } }
  let state_now = {|| open ($state | path join autodeliver state.nuon) }

  let first = (do $run [once --locked])
  $failures += (report ($pushed.exit_code == 0 and $first.exit_code == 0 and (do $state_now | get -o next.change) == $ready) 'autodeliver pass: picks the pushed change that says Deliver: auto' $"push: ($pushed.stderr | str trim) pass: ($first.stdout | str trim) ($first.stderr | str trim) state: (do $state_now | to nuon)")
  let started = (open --raw $calls | lines | where $it =~ '^systemctl --user start')
  $failures += (report ($started == ['systemctl --user start --no-block autodeliver-run.service']) 'autodeliver pass: starts the delivery unit' ($started | to nuon))

  let delivered = (do $run [deliver])
  let asked = (open --raw $calls | lines | where $it =~ '^luvus-deliver')
  $failures += (report ($delivered.exit_code == 0 and $asked == [$"luvus-deliver --repo ($checkout) --rev ($ready)"]) 'autodeliver deliver: runs luvus-deliver --rev for the picked change' $"($asked | to nuon) ($delivered.stderr | str trim)")
  $failures += (report ((do $state_now | get -o next) == null and ((do $run [log]).stdout | str contains 'delivered')) 'autodeliver deliver: clears the pick and logs the delivery')
  # The bookmark is tracked first, so luvus-deliver may rebase its commits.
  let tracked = (do $jj_in $checkout [bookmark list --tracked -T 'name ++ "\n"'] | get stdout | lines)
  $failures += (report ($tracked | any {|b| $b starts-with 'push-' }) 'autodeliver deliver: tracks the change bookmark first' ($tracked | to nuon))

  # A failed delivery is remembered by its commit and not retried.
  let pick_again = (do $run [once --locked])
  let failed = (with-env { DELIVER_EXIT: '1' } { do $run [deliver] })
  let after = (do $run [once --locked])
  $failures += (report ($failed.exit_code != 0 and (do $state_now | get -o failed.sha) != null and ($after.stdout | str contains 'idle:') and (do $state_now | get -o next) == null) 'autodeliver: a failed change is not retried until it moves' $"failed: ($failed.exit_code) state: (do $state_now | to nuon) after: ($after.stdout | str trim)")

  # A newer change that opts in is delivered past the failed one.
  do $jj_in $author [new 'trunk()' -m "ship more\n\nDeliver: auto"] | ignore
  "more\n" | save ($author | path join more.md)
  do $jj_in $author [git push --change @] | ignore
  let newer = (do $jj_in $author [log --no-graph -r @ -T change_id] | get stdout)
  let past = (do $run [once --locked])
  $failures += (report ((do $state_now | get -o next.change) == $newer) 'autodeliver: a failed change does not stall newer ones' $"($past.stdout | str trim) state: (do $state_now | to nuon)")

  # `retry` forgets the failure, and the failed change, the oldest, goes first again.
  do $run [retry] | ignore
  let retried = (do $run [once --locked])
  $failures += (report ((do $state_now | get -o failed) == null and (do $state_now | get -o next.change) == $ready) 'autodeliver retry: the failed change is picked again' $"($retried.stdout | str trim) state: (do $state_now | to nuon)")

  # Paused, a pass picks nothing to start.
  do $run [pause] | ignore
  rm --force ($state | path join autodeliver state.nuon)
  let before = (open --raw $calls | lines | where $it =~ '^systemctl --user start' | length)
  let paused = (do $run [once --locked])
  let starts = (open --raw $calls | lines | where $it =~ '^systemctl --user start' | length)
  $failures += (report (($paused.stdout | str contains 'paused:') and $starts == $before) 'autodeliver: a paused pass starts nothing' $"($paused.stdout | str trim); starts: ($before) -> ($starts)")

  rm --recursive $dir
  if $failures > 0 { exit 1 }
}
