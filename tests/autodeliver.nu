# autodeliver's decisions, and whole passes and trains on throwaway jj
# repositories with stubbed systemctl, luvus-deliver, and notify-send.
# Usage: nu autodeliver.nu <autodeliver script>

def report [ok: bool, name: string, detail: string = ''] {
  print $"(if $ok { 'ok  ' } else { 'FAIL' }) ($name)"
  if not $ok and $detail != '' { print $"     ($detail)" }
  if $ok { 0 } else { 1 }
}

# train-plan's cases: the state it reads and what it should decide.
def train-cases [] {
  let now = '2026-11-24T12:00:00+00:00'
  let long_ago = '2026-11-24T10:00:00+00:00'
  let change = {|id: string, at: int| { change: $id, sha: $"sha-($id)", bookmark: $"push-($id)", committed: $at } }
  let a = (do $change aaaa 100)
  let b = (do $change bbbb 200)
  let c = (do $change cccc 300)
  let quiet_seen = { aaaa: { sha: sha-aaaa, since: $long_ago }, bbbb: { sha: sha-bbbb, since: $long_ago }, cccc: { sha: sha-cccc, since: $long_ago } }
  let base = { ready: [$b $a $c], seen: $quiet_seen, failed: [], expedite: [], limit: null, running: false, now: $now, quiet: '10min' }
  [
    [name state expect];
    ['nothing to deliver without a queued change' ($base | merge { ready: [] }) { action: idle, members: [] }]
    ['a new change starts its quiet period' ($base | merge { seen: {} }) { action: wait, members: [] }]
    ['every quiet change goes in one train, oldest first' $base { action: deliver, members: [aaaa bbbb cccc] }]
    ['a change still settling waits for the next train' ($base | merge { seen: ($quiet_seen | upsert cccc { sha: sha-cccc, since: '2026-11-24T11:58:00+00:00' }) }) { action: deliver, members: [aaaa bbbb] }]
    ['a moved change restarts its quiet period' ($base | merge { ready: [$a], seen: { aaaa: { sha: sha-old, since: $long_ago } } }) { action: wait, members: [] }]
    ['a submitted change goes without waiting' ($base | merge { ready: [$a], seen: {}, expedite: [aaa] }) { action: deliver, members: [aaaa] }]
    ['a failed change stays out, and the rest go' ($base | merge { failed: [{ change: aaaa, sha: sha-aaaa }] }) { action: deliver, members: [bbbb cccc] }]
    ['only failed changes leave nothing to do' ($base | merge { ready: [$a], failed: [{ change: aaaa, sha: sha-aaaa }] }) { action: idle, members: [] }]
    ['after a failed train, one change at a time' ($base | merge { limit: 1 }) { action: deliver, members: [aaaa] }]
    ['a running train is not started again' ($base | merge { running: true }) { action: busy, members: [] }]
  ]
}

def main [script: string] {
  # Trains report progress to PST_FILE; one inherited from a job-log job
  # would put these in that job's status.
  if 'PST_FILE' in $env { hide-env PST_FILE }
  let script = ($script | path expand)
  let dir = (mktemp --directory)
  mut failures = 0

  for c in (train-cases | enumerate) {
    let f = ($dir | path join $"train-($c.index).json")
    $c.item.state | to json | save $f
    let r = (^nu --no-config-file $script plan-train $f | complete)
    let got = (try { $r.stdout | from json } catch { null })
    let view = if $got == null { null } else { { action: $got.action, members: ($got.members | get -o change | default []) } }
    $failures += (report ($r.exit_code == 0 and $view == $c.item.expect) $"autodeliver plan: ($c.item.name)" $"got ($view | to nuon) stderr: ($r.stderr | str trim)")
  }

  # Whole passes and trains. An author's clone pushes changes with
  # `jj git push --change`; only those whose description says
  # `Deliver: auto` are queued. The delivery checkout is another clone.
  let origin = ($dir | path join origin.git)
  let author = ($dir | path join author)
  let checkout = ($dir | path join checkout)
  let jj_config = ($dir | path join jj.toml)
  "[user]\nname = \"check\"\nemail = \"check@localhost\"\n" | save $jj_config
  ^git init --quiet --bare $origin
  ^git init --quiet -b main $author
  "# proj\n" | save ($author | path join README.md)
  "shared\n" | save ($author | path join shared.txt)
  ^git -C $author add --all
  ^git -C $author -c user.name=check -c user.email=check@localhost commit --quiet -m base
  ^git -C $author remote add origin $origin
  ^git -C $author push --quiet --set-upstream origin main
  let bin = ($dir | path join bin)
  mkdir $bin
  let calls = ($dir | path join calls.log)
  let stub = {|name: string, body: list<string>|
    (["#!/bin/sh" $"echo \"($name) $*\" >> '($calls)'"] | append $body) | str join "\n" | save --force ($bin | path join $name)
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
  # A change on trunk() that writes `file`, pushed; its change ID.
  let push = {|message: string, file: string, text: string|
    do $jj_in $author [new 'trunk()' -m $message] | ignore
    $text | save --force ($author | path join $file)
    do $jj_in $author [git push --change @] | ignore
    do $jj_in $author [log --no-graph -r @ -T change_id] | get stdout
  }
  let run = {|args: list| with-env $env_for { ^nu --no-config-file $script ...$args | complete } }
  let state_now = {|| open ($state | path join autodeliver state.nuon) }
  let delivered_with = {|| open --raw $calls | lines | where $it =~ '^luvus-deliver land' | last | parse -r '--rev (?<sha>[0-9a-f]+)' | get -o 0.sha }
  let files_at = {|sha: string| ^git -C $checkout ls-tree -r --name-only $sha | lines }
  let on_origin = {|ref: string| (^git -C $origin rev-parse --verify --quiet $"refs/heads/($ref)" | complete | get exit_code) == 0 }
  let bookmark = {|change: string| $"push-($change | str substring 0..11)" }

  # Review only, then two that opt in: one train carries both.
  do $push "review only" review.md "review\n" | ignore
  let one = (do $push "ship one\n\nDeliver: auto" one.md "one\n")
  let two = (do $push "ship two\n\nDeliver: auto" two.md "two\n")
  let first = (do $run [once --locked])
  $failures += (report ($first.exit_code == 0 and (do $state_now | get next | get change | sort) == ([$one $two] | sort)) 'autodeliver pass: queues the changes that say Deliver: auto, in one train' $"($first.stdout | str trim) ($first.stderr | str trim) state: (do $state_now | to nuon)")
  let started = (open --raw $calls | lines | where $it =~ '^systemctl --user start')
  $failures += (report ($started == ['systemctl --user start --no-block autodeliver-run.service']) 'autodeliver pass: starts the delivery unit' ($started | to nuon))

  let delivered = (do $run [deliver])
  let top = (do $delivered_with)
  let top_files = if $top == null { [] } else { do $files_at $top }
  $failures += (report ($delivered.exit_code == 0 and ('one.md' in $top_files) and ('two.md' in $top_files) and not ('review.md' in $top_files)) 'autodeliver deliver: stacks the train and lands its top with luvus-deliver' $"top ($top) holds ($top_files | to nuon); ($delivered.stdout | str trim) ($delivered.stderr | str trim)")
  $failures += (report (not (do $on_origin (do $bookmark $one)) and not (do $on_origin (do $bookmark $two)) and ((do $state_now | get -o next) == [])) 'autodeliver deliver: drops the delivered changes push bookmarks and clears the pick')

  # A train of two that fails is split: the next carries one change, the
  # train's first.
  let pushed_three = (do $push "ship three\n\nDeliver: auto" three.md "three\n")
  let pushed_four = (do $push "ship four\n\nDeliver: auto" four.md "four\n")
  do $run [once --locked] | ignore
  let train = (do $state_now | get next | get change)
  let three = ($train | first)
  let four = ($train | last)
  let failed_train = (with-env { DELIVER_EXIT: '1' } { do $run [deliver] })
  let after_train = (do $run [once --locked])
  $failures += (report (($train | sort) == ([$pushed_three $pushed_four] | sort) and $failed_train.exit_code != 0 and (do $state_now | get failed) == [] and (do $state_now | get limit) == 1 and (do $state_now | get next | get change) == [$three]) 'autodeliver: a failed train blames no change and goes one at a time' $"state: (do $state_now | to nuon) after: ($after_train.stdout | str trim)")
  $failures += (report ((do $on_origin (do $bookmark $three)) and (do $on_origin (do $bookmark $four))) 'autodeliver: a failed train leaves its changes on the knot as pushed')

  # That single change fails too: it is marked failed, and the next goes.
  let failed_one = (with-env { DELIVER_EXIT: '1' } { do $run [deliver] })
  let past = (do $run [once --locked])
  $failures += (report ($failed_one.exit_code != 0 and (do $state_now | get failed | get change) == [$three] and (do $state_now | get next | get change) == [$four]) 'autodeliver: a failed change is not retried, and the changes behind it go' $"($past.stdout | str trim) state: (do $state_now | to nuon)")
  do $run [deliver] | ignore

  # `retry` forgets the failure, and the change goes again.
  do $run [retry] | ignore
  let retried = (do $run [once --locked])
  $failures += (report ((do $state_now | get failed) == [] and (do $state_now | get next | get change) == [$three]) 'autodeliver retry: the failed change is picked again' $"($retried.stdout | str trim) state: (do $state_now | to nuon)")
  do $run [deliver] | ignore

  # Two changes to the same line: the second conflicts with the first and is
  # left out of the train, which delivers the first alone.
  let left = (do $push "ship left\n\nDeliver: auto" shared.txt "left\n")
  let right = (do $push "ship right\n\nDeliver: auto" shared.txt "right\n")
  do $run [once --locked] | ignore
  # Pushed in the same second, they go in change ID order.
  let order = (do $state_now | get next | get change)
  let conflicted = (do $run [deliver])
  let alone = (do $delivered_with)
  let second = ($order | last)
  let first_text = if ($order | first) == $left { 'left' } else { 'right' }
  let failed_second = (do $state_now | get failed | where change == $second | get -o 0)
  $failures += (report ($order == ([$left $right] | sort) and $failed_second != null and ($failed_second.error | str contains 'conflicts') and (^git -C $checkout show $"($alone):shared.txt" | str trim) == $first_text) 'autodeliver: a change that conflicts with the train is left out and marked failed' $"order: ($order | to nuon) failed: ($failed_second | to nuon) top: ($alone) ($conflicted.stdout | str trim)")

  # `submit` lets a change go without its quiet period.
  let run_slow = {|args: list| with-env ($env_for | merge { AUTODELIVER_QUIET: '1hr' }) { ^nu --no-config-file $script ...$args | complete } }
  let urgent = (do $push "ship urgent\n\nDeliver: auto" urgent.md "urgent\n")
  let waiting = (do $run_slow [once --locked])
  let submitted = (do $run_slow [submit $urgent])
  $failures += (report (($waiting.stdout | str contains 'wait:') and (do $state_now | get next | get change) == [$urgent]) 'autodeliver submit: the change goes without waiting for quiet' $"waiting: ($waiting.stdout | str trim) submitted: ($submitted.stdout | str trim) ($submitted.stderr | str trim) state: (do $state_now | to nuon)")
  do $run [deliver] | ignore

  # Paused, a pass starts nothing.
  do $push "ship paused\n\nDeliver: auto" paused.md "paused\n" | ignore
  do $run [pause] | ignore
  let before = (open --raw $calls | lines | where $it =~ '^systemctl --user start --no-block autodeliver-run' | length)
  let paused = (do $run [once --locked])
  let starts = (open --raw $calls | lines | where $it =~ '^systemctl --user start --no-block autodeliver-run' | length)
  $failures += (report (($paused.stdout | str contains 'paused:') and $starts == $before) 'autodeliver: a paused pass starts nothing' $"($paused.stdout | str trim); starts: ($before) -> ($starts)")
  let status = (do $run [status --json])
  $failures += (report ($status.exit_code == 0 and (try { $status.stdout | from json | get paused } catch { null }) == true) 'autodeliver status --json: reads as JSON' ($status.stdout | str substring 0..200))

  rm --recursive $dir
  if $failures > 0 { exit 1 }
}
