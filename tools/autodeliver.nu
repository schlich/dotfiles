# autodeliver: the delivery queue, on the one host that delivers.
#
# Every delivery to main goes through here. A change is in the queue when it
# is pushed to the knot as a push-* bookmark (`jj git push --change`) and its
# description has the trailer `Deliver: auto`. `luvus-deliver --rev` puts a
# change in the queue that way, tells the queue with `autodeliver submit`,
# and waits until main holds it; an agent nobody waits on just pushes.
#
# Each pass, which the timer runs every few minutes and `submit` runs at once,
# fetches and lists the queued changes. A change is ready once it has stayed
# at one commit for QUIET, or at once when it was submitted. The ready
# changes, oldest first, become one train, and DELIVER_UNIT delivers it:
# `autodeliver deliver` stacks each change on the one before it, starting
# from trunk(), in the delivery checkout, and runs `luvus-deliver land` for
# the top: the risk verdict and mitigations, the spindle's gate on that one
# commit, and the move of main. So one gate judges every change in the
# train, each gate judges exactly what main becomes, and no two deliveries
# race for main.
#
# A change that conflicts with the ones ahead of it, is undescribed, or sits
# on another branch's commits is left out of the train and marked failed. A
# train of several that fails is not blamed on any one change: the next
# trains carry one change each until one passes, which finds the cause. A
# single change that fails is marked failed. A failed change waits until its
# author pushes it again (its bookmark moves); `autodeliver retry` forgets the
# failure sooner. Changes behind a failure still go.
#
# The rebases happen in the delivery checkout only: each change's push-*
# bookmark is tracked, so jj does not count its commits immutable, and a
# failed train is undone with `jj op restore`, so the next pass starts from
# what the knot holds. Change IDs are kept, so an author sees their change in
# main under its own ID. It never resolves a conflict, pushes main itself, or
# switches a host: the canary's own timer deploys what lands. Every action
# goes to events.jsonl in its state directory (`autodeliver log`), and each
# train's output to logs/, which `watch-job LOG` follows.
#
# Usage:
#   autodeliver once                 one pass now (what the timer runs)
#   autodeliver submit CHANGE        deliver CHANGE without waiting for QUIET
#   autodeliver deliver [--force]    what DELIVER_UNIT runs
#   autodeliver pause | resume
#   autodeliver status [--json]      the queue, the train, and the failures
#   autodeliver retry [CHANGE]       forget failures, to try them again
#   autodeliver log [--last N]       the actions it took
#   autodeliver plan-train STATE.json   the decision a pass would make

# Substituted at build time; unsubstituted, as in the tests, from PATH.
const JJ = '@jj@'
const DELIVER = '@deliver@'
const NOTIFY_SEND = '@notifySend@'
const FLOCK = '@flock@'
const SYSTEMCTL = '@systemctl@'
const GIT = '@git@'
# Configuration, substituted at build time.
const REPO = '@repo@'
const DELIVER_UNIT = '@deliverUnit@'
const PASS_UNIT = '@passUnit@'
const QUIET = '@quiet@'
const SELF = path self

# ── Pure: the tests run these against fixtures ───────────────────────────

# What a pass does, from a record of:
#   ready      the queued changes: change, sha, bookmark, committed (seconds)
#   seen       change -> { sha, since }: when each was first seen at its sha
#   failed     [{ change, sha }]: deliveries that failed, by the commit
#   expedite   [change]: changes submitted to go without waiting for quiet
#   limit      the most changes a train may carry, or null for all
#   running    whether a train is being delivered now
#   now, quiet a datetime and how long a change must stay put
# It returns the action (idle, busy, wait, deliver), why, the `seen` to keep,
# and the train's members, oldest first.
export def train-plan [s: record]: nothing -> record {
  let now = ($s.now | into datetime)
  let quiet = ($s.quiet | into duration)
  let failed = ($s.failed? | default [] | get -o sha | default [])
  let expedite = ($s.expedite? | default [])
  let candidates = ($s.ready? | default [] | where {|c| $c.sha not-in $failed } | sort-by committed change)
  let stalled = ($s.ready? | default [] | where {|c| $c.sha in $failed } | length)
  let seen = ($candidates | reduce --fold {} {|c, acc|
    let old = ($s.seen? | default {} | get -o $c.change)
    let since = if $old != null and $old.sha? == $c.sha { $old.since | into datetime } else { $now }
    $acc | insert $c.change { sha: $c.sha, since: $since }
  })
  let out = {|action: string, why: string, members: list| { action: $action, why: $why, seen: $seen, members: $members } }
  if ($candidates | is-empty) {
    let why = if $stalled > 0 { $"no change is ready; ($stalled) failed and wait to move" } else { 'no change is ready' }
    return (do $out idle $why [])
  }
  if $s.running { return (do $out busy 'a train is being delivered' []) }
  let expedited = {|c| $expedite | any {|e| $c.change | str starts-with $e } }
  let ready = ($candidates | where {|c| (do $expedited $c) or ($now - ($seen | get $c.change | get since)) >= $quiet })
  if ($ready | is-empty) {
    let soonest = ($candidates | each {|c| $quiet - ($now - ($seen | get $c.change | get since)) } | math min)
    return (do $out wait $"settling: ($soonest | format duration min | str replace --regex '\.\d+' '') to go" [])
  }
  let members = if $s.limit? == null { $ready } else { $ready | first $s.limit }
  let names = ($members | each {|m| $m.change | str substring 0..7 } | str join ', ')
  do $out deliver $"a train of ($members | length): ($names)" $members
}

# ── State ────────────────────────────────────────────────────────────────

# A substituted setting, or null when the build left it unset.
def configured [v: string]: nothing -> any {
  if ($v | str starts-with '@') or ($v | str trim) == '' { null } else { $v }
}

# The repository, units, and quiet period: AUTODELIVER_REPO,
# AUTODELIVER_UNIT, AUTODELIVER_PASS_UNIT, and AUTODELIVER_QUIET override
# what the build set, as the tests do.
def setting [name: string, v: string]: nothing -> any {
  $env | get -o $"AUTODELIVER_($name)" | default (configured $v)
}

def tool [v: string, name: string] { configured $v | default $name }

def state-dir [] {
  let base = ($env.XDG_STATE_HOME? | default ($env.HOME | path join .local state))
  let dir = ($base | path join autodeliver)
  mkdir $dir
  $dir
}

def paused-file [] { state-dir | path join paused }
def is-paused [] { paused-file | path exists }

def log [msg: string] { print $"autodeliver: ($msg)" }

# Append one action to events.jsonl. A log that cannot be written never
# stops the action.
def record-event [action: string, fields: record = {}] {
  try {
    let entry = ({ at: (date now | format date '%+'), action: $action } | merge $fields)
    $"($entry | to json --raw)\n" | save --append (state-dir | path join events.jsonl)
  }
}

# Report a phase to PST_FILE, as osc7501.nu's `pst report` would, so
# `watch-job LOG` follows a train.
def report [state: string, id: string, msg: string = ''] {
  if ($env.PST_FILE? | is-empty) { return }
  try {
    $"({ time: (date now | format date '%+'), state: $state, id: $id, app: autodeliver, msg: $msg } | to json --raw)\n" | save --append $env.PST_FILE
  }
}

def state-file [] { state-dir | path join state.nuon }

# The state, with what an older autodeliver wrote brought up to date: one
# failed record became a list, and `seen` is kept per change.
def read-state [] {
  let s = (try { open (state-file) } catch { {} })
  let failed = ($s.failed? | default [])
  let failed = if ($failed | describe | str starts-with 'record') { [$failed] } else { $failed }
  let seen = ($s.seen? | default {})
  let seen = if ($seen | columns | any {|c| $c in [sha since] }) { {} } else { $seen }
  $s | upsert failed $failed | upsert seen $seen | upsert expedite ($s.expedite? | default [])
}
def save-state [s: record] { $s | to nuon | save --force (state-file) }

def notify [summary: string, body: string, --urgency: string = 'normal'] {
  log $"($summary): ($body)"
  ^(tool $NOTIFY_SEND notify-send) --app-name autodeliver --urgency $urgency $summary $body | complete | ignore
}

def delivery-running [] {
  let unit = (setting UNIT $DELIVER_UNIT)
  if $unit == null { return false }
  (^(tool $SYSTEMCTL systemctl) --user is-active $unit | complete | get stdout | str trim) in [active activating reloading]
}

# ── The repository ───────────────────────────────────────────────────────

def repo [] {
  let r = (setting REPO $REPO)
  if $r == null { error make { msg: 'autodeliver: no repository is configured' } }
  $r
}

# jj in the delivery checkout without snapshotting its working copy, which
# may be someone's work in progress.
def --wrapped jj-quiet [repo: string, ...args: string] {
  ^(tool $JJ jj) -R $repo --ignore-working-copy ...$args | complete
}

# jj-quiet, stopping with jj's error when it fails.
def --wrapped jj-ok [repo: string, ...args: string] {
  let r = (jj-quiet $repo ...$args)
  if $r.exit_code != 0 { error make --unspanned { msg: $"jj ($args | str join ' ') failed: ($r.stderr | str trim)" } }
  $r.stdout
}

def jj-lines [repo: string, revset: string, template: string] {
  jj-ok $repo log --no-graph -r $revset -T $"($template) ++ \"\\n\"" | lines | where $it != ''
}

def current-op [repo: string] { jj-ok $repo op log --no-graph -n 1 -T 'id.short(32)' | str trim }

# The queued changes on the knot: heads among the push-* bookmarks whose
# description says `Deliver: auto`, that trunk() does not hold yet.
def ready-changes [repo: string] {
  if not ($repo | path join .jj | path exists) {
    log $"($repo) is not a jj repository"
    return []
  }
  jj-quiet $repo git fetch --remote origin | ignore
  let bookmark = (jj-quiet $repo config get templates.git_push_bookmark | get stdout | str trim)
  let template = $"change_id ++ \"\\t\" ++ commit_id ++ \"\\t\" ++ \(($bookmark)\) ++ \"\\t\" ++ committer.timestamp\(\).format\(\"%s\"\) ++ \"\\n\""
  let revset = 'heads(remote_bookmarks(glob:"push-*", remote=exact:"origin") & description(regex:"(?m)^Deliver: auto$") ~ ::trunk())'
  let r = (jj-quiet $repo log --no-graph -r $revset -T $template)
  if $r.exit_code != 0 {
    log $"could not list ready changes: ($r.stderr | str trim)"
    return []
  }
  $r.stdout | lines | where $it != '' | parse "{change}\t{sha}\t{bookmark}\t{committed}" | update committed { into int }
}

# Delete `refs` on the knot, those it has; a failure only says so.
def delete-remote-refs [repo: string, refs: list<string>] {
  for ref in $refs {
    let there = (^(tool $GIT git) -C $repo ls-remote origin $"refs/heads/($ref)" | complete | get stdout | str trim)
    if $there == '' { continue }
    let r = (^(tool $GIT git) -C $repo push --quiet origin $":refs/heads/($ref)" | complete)
    if $r.exit_code != 0 { log $"could not delete ($ref) on the knot: ($r.stderr | str trim)" }
  }
}

# ── The train ────────────────────────────────────────────────────────────

# Stack each of `members` on the one before it, starting from trunk(), in the
# delivery checkout. Returns the members that made it, in order, and those
# left out with why.
def build-train [repo: string, members: list<any>] {
  # Tracked, a push-* bookmark is not immutable and follows its rebase.
  for m in $members {
    jj-quiet $repo bookmark track $"($m.bookmark)@origin" | ignore
  }
  let others = '(bookmarks() | remote_bookmarks(remote=exact:"origin")) ~ (bookmarks(glob:"push-*") | remote_bookmarks(glob:"push-*") | bookmarks(glob:"gate/*") | remote_bookmarks(glob:"gate/*"))'
  mut base = 'trunk()'
  mut included = []
  mut left_out = []
  for m in $members {
    let mark = (current-op $repo)
    let stack = $"\(trunk\(\)..($m.bookmark)\) ~ ::\(($base)\)"
    let why = (try {
      let held = (jj-lines $repo $"\(($stack)\) & ::\(($others)\)" 'change_id.short()')
      if ($held | is-not-empty) { error make --unspanned { msg: $"other branches hold ($held | str join ', ') beneath it" } }
      let undescribed = (jj-lines $repo $"\(($stack)\) & description\(exact:\"\"\)" 'change_id.short()')
      if ($undescribed | is-not-empty) { error make --unspanned { msg: $"($undescribed | str join ', ') has no description" } }
      # Already on what goes before it: nothing to move.
      if (jj-lines $repo $"\(($base)\) & ::($m.bookmark)" 'commit_id' | is-empty) {
        jj-ok $repo rebase -s $"roots\(($stack)\)" -d $base | ignore
      }
      let conflicted = (jj-lines $repo $"\(($base)..($m.bookmark)\) & conflicts\(\)" 'change_id.short()')
      if ($conflicted | is-not-empty) {
        jj-ok $repo op restore $mark | ignore
        let ahead = if ($included | is-empty) { 'main' } else { $"main and ($included | each {|i| $i.change | str substring 0..7 } | str join ', ')" }
        error make --unspanned { msg: $"it conflicts with ($ahead) in ($conflicted | str join ', ')" }
      }
      null
    } catch {|err| $err.msg })
    if $why == null {
      $included = ($included | append $m)
      $base = $m.bookmark
    } else {
      $left_out = ($left_out | append { member: $m, why: $why })
    }
  }
  { included: $included, left_out: $left_out }
}

# Remember a failed delivery of `member`, by the commit the knot names for
# it, so it waits until its author pushes it again.
def fail-member [member: record, why: string, logfile: string] {
  let s = (read-state)
  let failed = ($s.failed | where change != $member.change | append { change: $member.change, sha: $member.sha, at: (date now | format date '%+'), error: $why })
  save-state ($s | upsert failed $failed | upsert expedite ($s.expedite | where {|e| not ($member.change | str starts-with $e) }))
  record-event deliver-failed { change: $member.change, head: $member.sha, log: $logfile, error: $why }
  notify --urgency critical $"Delivery of ($member.change | str substring 0..7) failed" $"($why). It waits until it is pushed again; `autodeliver retry` tries it sooner. Log: ($logfile)"
}

# Deliver the train the last pass picked.
def --env deliver-train [repo: string, members: list<any>] {
  let names = ($members | each {|m| $m.change | str substring 0..7 } | str join '-')
  let logs = (state-dir | path join logs)
  mkdir $logs
  let logfile = ($logs | path join $"train-(date now | format date '%Y%m%dT%H%M%S')-($names | str substring 0..40).log")
  $env.PST_FILE = $"($logfile).status.jsonl"
  record-event train-started { changes: ($members | get change), heads: ($members | get sha), log: $logfile }
  log $"stacking ($members | length) changes; log: ($logfile)"
  report working train $"stacking ($members | length) changes"
  let start = (current-op $repo)
  let built = (build-train $repo $members)
  for out in $built.left_out {
    $"left out ($out.member.change | str substring 0..7): ($out.why)\n" | save --append $logfile
    fail-member $out.member $out.why $logfile
  }
  if ($built.included | is-empty) {
    report failed train 'no change could be stacked'
    { exit_code: 1, changes: ($members | get change), error: 'no change could be stacked' } | to nuon | save --force $"($logfile).done.nuon"
    return
  }
  let top = ($built.included | last)
  let top_sha = (jj-lines $repo $top.bookmark 'commit_id' | first)
  save-state (read-state | upsert train { changes: ($built.included | get change), top: $top_sha, log: $logfile, started: (date now | format date '%+') })
  report working deliver $"luvus-deliver land ($top_sha | str substring 0..11), ($built.included | length) changes"
  let r = (try { ^(tool $DELIVER luvus-deliver) land --repo $repo --rev $top_sha o+e>| tee { save --append $logfile } | complete } catch {|e| { exit_code: 1, stdout: $e.msg } })
  print $r.stdout
  let why = if $r.exit_code == 0 { null } else { $r.stdout | str trim | lines | last 3 | str join ' ' }
  { exit_code: $r.exit_code, changes: ($built.included | get change), head: $top_sha, error: $why } | to nuon | save --force $"($logfile).done.nuon"
  let delivered = ($built.included | get change)
  if $r.exit_code == 0 {
    # luvus-deliver drops the top's refs; the others' push-* go too.
    delete-remote-refs $repo ($built.included | get bookmark)
    jj-quiet $repo git fetch --remote origin | ignore
    let s = (read-state)
    save-state ($s | upsert train null | upsert limit null | upsert expedite ($s.expedite | where {|e| not ($delivered | any {|c| $c | str starts-with $e }) }))
    report done deliver
    record-event delivered { changes: $delivered, head: $top_sha, log: $logfile }
    notify $"Delivered ($delivered | length) change(if ($delivered | length) == 1 { '' } else { 's' }) to main" $"($delivered | each {|c| $c | str substring 0..7 } | str join ', '). The canary deploys it next. Log: ($logfile)"
    return
  }
  # Undo the train's rebases, and drop the gate ref luvus-deliver pushed, so
  # the next pass starts from what the knot holds.
  jj-quiet $repo op restore $start | ignore
  delete-remote-refs $repo [$"gate/($top.change | str substring 0..11)"]
  report failed deliver $why
  if ($built.included | length) > 1 {
    save-state (read-state | upsert train null | upsert limit 1)
    record-event train-failed { changes: $delivered, head: $top_sha, log: $logfile, error: $why }
    notify --urgency critical $"A train of ($delivered | length) changes failed" $"($why) The next trains carry one change each until one passes. Log: ($logfile)"
  } else {
    save-state (read-state | upsert train null | upsert limit null)
    fail-member $top $why $logfile
  }
  exit 1
}

# ── Actions ──────────────────────────────────────────────────────────────

# One pass: find the ready changes, and start DELIVER_UNIT for them as one
# train. Returns the decision.
def pass [] {
  let repo = (repo)
  let state = (read-state)
  let d = (train-plan {
    ready: (ready-changes $repo), seen: $state.seen, failed: $state.failed, expedite: $state.expedite
    limit: ($state.limit? | default null), running: (delivery-running), now: (date now)
    quiet: (setting QUIET $QUIET | default '10min')
  })
  save-state ($state | upsert seen $d.seen)
  if $d.action != 'deliver' { return $d }
  if (is-paused) { return ($d | update action paused) }
  save-state (read-state | upsert next $d.members)
  let unit = (setting UNIT $DELIVER_UNIT)
  let r = (^(tool $SYSTEMCTL systemctl) --user start --no-block $unit | complete)
  record-event deliver-triggered { changes: ($d.members | get change), heads: ($d.members | get sha), why: $d.why, ok: ($r.exit_code == 0), detail: ($r.stderr | str trim) }
  if $r.exit_code != 0 { log $"could not start ($unit): ($r.stderr | str trim)" }
  $d | update action delivering
}

# ── Commands ─────────────────────────────────────────────────────────────

def main [] {
  print 'usage: autodeliver once|submit|deliver|pause|resume|retry|status|log|plan-train (see the header of this script)'
}

# One pass now, under the lock so two never overlap.
def "main once" [--locked] {
  if not $locked {
    ^(tool $FLOCK flock) --wait 600 (state-dir | path join lock) $nu.current-exe --no-config-file $SELF once --locked
    return
  }
  let d = (pass)
  log $"($d.action): ($d.why)"
}

# Deliver CHANGE (a change ID, or a prefix of one) without waiting for it to
# stay put for the quiet period, then run a pass. luvus-deliver --rev runs
# this once it has pushed the change.
def "main submit" [change: string] {
  let s = (read-state)
  let failed = ($s.failed | where {|f| $f.change | str starts-with $change })
  save-state ($s | upsert expedite ($s.expedite | append $change | uniq) | upsert failed ($s.failed | where {|f| not ($f.change | str starts-with $change) }))
  record-event submitted { change: $change, forgot_failure: ($failed | is-not-empty) }
  let unit = (setting PASS_UNIT $PASS_UNIT)
  let started = if $unit == null { false } else { (^(tool $SYSTEMCTL systemctl) --user start --no-block $unit | complete).exit_code == 0 }
  if not $started { main once }
  log $"submitted ($change | str substring 0..7)"
}

# Deliver the train the last pass picked: what DELIVER_UNIT runs.
def "main deliver" [
  --force # deliver even while paused
] {
  if (is-paused) and not $force {
    log 'paused; not delivering'
    record-event deliver-skipped { why: paused }
    return
  }
  let next = (read-state | get -o next | default [])
  if ($next | is-empty) {
    log 'nothing picked to deliver'
    return
  }
  save-state (read-state | upsert next [])
  deliver-train (repo) $next
}

def "main pause" [] { touch (paused-file); log 'paused' }
def "main resume" [] { rm --force (paused-file); log 'resumed' }

# Forget failed deliveries, all of them or those of CHANGE (a prefix), so
# their changes are picked again as they are.
def "main retry" [change?: string] {
  let s = (read-state)
  let forget = ($s.failed | where {|f| $change == null or ($f.change | str starts-with $change) })
  if ($forget | is-empty) { log 'no failed delivery to retry'; return }
  save-state ($s | upsert failed ($s.failed | where {|f| $f not-in $forget }))
  for f in $forget { record-event retry { change: $f.change, head: $f.sha } }
  log $"forgot ($forget | length) failed deliver(if ($forget | length) == 1 { 'y' } else { 'ies' }): ($forget | get change | each { str substring 0..7 } | str join ', ')"
}

# The queue: what the next pass starts from, the train being delivered, and
# the failures.
def "main status" [
  --json # print it as JSON, for luvus-deliver to read over ssh
] {
  let s = ({ paused: (is-paused), running: (delivery-running), repository: (setting REPO $REPO) } | merge (read-state))
  if $json { $s | to json --raw } else { $s }
}

# The actions it took, newest last.
def "main log" [--last: int = 20] {
  let file = (state-dir | path join events.jsonl)
  if not ($file | path exists) { return [] }
  open --raw $file | lines | where $it != '' | each {|l| try { $l | from json } catch { null } } | compact | last $last
}

# Print train-plan's decision for the state in a JSON file, as JSON.
def "main plan-train" [state: path] {
  train-plan (open $state) | to json
}
