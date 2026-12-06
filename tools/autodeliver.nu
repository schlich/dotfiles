# autodeliver: deliver jj changes that opt in, from the host that delivers.
#
# A change is ready when it is pushed to the knot as a push-* bookmark
# (`jj git push --change`) and its description has the trailer
# `Deliver: auto`. Each pass, which the autodeliver timer runs every few
# minutes, fetches, picks the oldest ready head that trunk() does not hold,
# and once it has stayed at the same commit for QUIET records it as `next`
# and starts DELIVER_UNIT. That unit runs `autodeliver deliver`, which runs
# `luvus-deliver --rev` for it: the risk verdict, its mitigations, a rebase
# onto trunk() when needed, the spindle's gate, and the move of main.
#
# One delivery runs at a time, as systemd never runs a unit twice at once. A
# change whose delivery failed waits until it moves; the failure is kept by
# the commit its bookmark names afterwards, which a rebase may have moved.
# Newer ready changes are delivered past it meanwhile, so one failure never
# stalls the rest; `autodeliver retry` forgets the failure to try it again.
#
# Before delivering, the change's push-* bookmark is tracked in the
# delivery checkout. jj counts an untracked remote bookmark's commits as
# immutable, so luvus-deliver could not rebase a change that trunk() has
# moved past.
# It never resolves a conflict, pushes main itself, or switches a host: the
# canary's own timer deploys what lands. Every action goes to events.jsonl
# in its state directory (`autodeliver log`), and each delivery's output to
# logs/, which `watch-job LOG` follows.
#
# Usage:
#   autodeliver once                 one pass now (what the timer runs)
#   autodeliver deliver [--force]    what DELIVER_UNIT runs
#   autodeliver pause | resume | status
#   autodeliver retry                forget the last failure, to try it again
#   autodeliver log [--last N]       the actions it took
#   autodeliver plan-ready CHANGES.json   the change it would pick
#   autodeliver plan-deliver STATE.json   the delivery decision

# Substituted at build time; unsubstituted, as in the tests, from PATH.
const JJ = '@jj@'
const DELIVER = '@deliver@'
const NOTIFY_SEND = '@notifySend@'
const FLOCK = '@flock@'
const SYSTEMCTL = '@systemctl@'
# Configuration, substituted at build time.
const REPO = '@repo@'
const DELIVER_UNIT = '@deliverUnit@'
const QUIET = '@quiet@'
const SELF = path self

# ── Pure: the tests run these against fixtures ───────────────────────────

# Whether to deliver `head` now, from a record of:
#   head                the commit of the change to deliver, or null
#   main                main's commit
#   seen                { sha, since }: when head was first seen at sha
#   failed              the commit whose delivery last failed, or null
#   running             whether a delivery is running now
#   now, quiet          a datetime and how long head must stay put
# It returns the action (idle, wait, busy, stalled, deliver), why, and the
# `seen` to keep for the next pass.
export def deliver-plan [s: record]: nothing -> record {
  let now = ($s.now | into datetime)
  let quiet = ($s.quiet | into duration)
  let seen = if $s.seen?.sha? == $s.head and $s.head != null {
    { sha: $s.seen.sha, since: ($s.seen.since | into datetime) }
  } else {
    { sha: $s.head, since: $now }
  }
  let out = {|action: string, why: string| { action: $action, why: $why, seen: $seen } }
  if $s.head == null { return (do $out idle 'no change is ready') }
  if $s.head == $s.main { return (do $out idle 'main is current') }
  if $s.running { return (do $out busy 'a delivery is running') }
  if $s.failed? == $s.head {
    return (do $out stalled $"delivering ($s.head | str substring 0..11) failed; waiting for it to move")
  }
  let settled = $now - $seen.since
  if $settled < $quiet {
    return (do $out wait $"settling: ($quiet - $settled | format duration min | str replace --regex '\.\d+' '') to go")
  }
  do $out deliver $"($s.head | str substring 0..11) has been quiet for ($settled | format duration min | str replace --regex '\.\d+' '')"
}

# The change to deliver among `changes`, each a record of change, sha,
# bookmark, and committed (Unix seconds): the oldest, so a change is not
# starved by newer ones, leaving out the commit `skip` names (the last
# failed delivery), so a failure does not hold back the rest; null when
# there is none.
export def pick-ready [changes: list<any>, --skip: any]: nothing -> any {
  let left = ($changes | where {|c| $skip == null or $c.sha != $skip })
  if ($left | is-empty) { null } else { $left | sort-by committed change | first }
}

# ── State ────────────────────────────────────────────────────────────────

# A substituted setting, or null when the build left it unset.
def configured [v: string]: nothing -> any {
  if ($v | str starts-with '@') or ($v | str trim) == '' { null } else { $v }
}

# The repository, delivery unit, and quiet period: AUTODELIVER_REPO,
# AUTODELIVER_UNIT, and AUTODELIVER_QUIET override what the build set, as
# the tests do.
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
# `watch-job LOG` follows a delivery.
def report [state: string, id: string, msg: string = ''] {
  if ($env.PST_FILE? | is-empty) { return }
  try {
    $"({ time: (date now | format date '%+'), state: $state, id: $id, app: autodeliver, msg: $msg } | to json --raw)\n" | save --append $env.PST_FILE
  }
}

def state-file [] { state-dir | path join state.nuon }
def read-state [] { try { open (state-file) } catch { {} } }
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

def main-commit [repo: string] {
  jj-quiet $repo log --no-graph -r 'trunk()' -T commit_id | get stdout | str trim
}

# The ready changes on the knot: heads among the push-* bookmarks whose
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

# ── Actions ──────────────────────────────────────────────────────────────

# One pass: pick the oldest ready change, and start DELIVER_UNIT for it once
# it has been quiet. Returns the decision.
def pass [] {
  let repo = (repo)
  let state = (read-state)
  let target = (pick-ready (ready-changes $repo) --skip $state.failed?.sha?)
  let d = (deliver-plan {
    head: $target.sha?, main: (main-commit $repo), seen: $state.seen?, failed: $state.failed?.sha?
    running: (delivery-running), now: (date now), quiet: (setting QUIET $QUIET | default '10min')
  })
  let d = if $target == null { $d } else { $d | update why {|r| $"($target.change | str substring 0..7): ($r.why)" } }
  save-state ($state | upsert seen $d.seen)
  if $d.action != 'deliver' { return $d }
  if (is-paused) { return ($d | update action paused) }
  save-state (read-state | upsert next $target)
  let unit = (setting UNIT $DELIVER_UNIT)
  let r = (^(tool $SYSTEMCTL systemctl) --user start --no-block $unit | complete)
  record-event deliver-triggered { change: $target.change, head: $target.sha, why: $d.why, ok: ($r.exit_code == 0), detail: ($r.stderr | str trim) }
  if $r.exit_code != 0 { log $"could not start ($unit): ($r.stderr | str trim)" }
  $d | update action delivering
}

# Deliver the change `next` names with `luvus-deliver --rev`.
def --env deliver-change [repo: string, next: record] {
  let short = ($next.change | str substring 0..7)
  let logs = (state-dir | path join logs)
  mkdir $logs
  let logfile = ($logs | path join $"deliver-(date now | format date '%Y%m%dT%H%M%S')-($short).log")
  $env.PST_FILE = $"($logfile).status.jsonl"
  record-event deliver-started { change: $next.change, head: $next.sha, log: $logfile }
  log $"delivering ($short) at ($next.sha | str substring 0..11); log: ($logfile)"
  report working deliver $"luvus-deliver --rev ($short)"
  # Track the bookmark, so its commits are not immutable and luvus-deliver
  # can rebase them onto trunk(). Tracking an already tracked bookmark only
  # warns.
  let tracked = (jj-quiet $repo bookmark track $"($next.bookmark)@origin")
  if $tracked.exit_code != 0 {
    $"autodeliver: could not track ($next.bookmark)@origin: ($tracked.stderr | str trim)\n" | save --append $logfile
  }
  let r = (try { ^(tool $DELIVER luvus-deliver) --repo $repo --rev $next.change o+e>| tee { save --append $logfile } | complete } catch {|e| { exit_code: 1, stdout: $e.msg } })
  print $r.stdout
  let why = if $r.exit_code == 0 { null } else { $r.stdout | str trim | lines | last 3 | str join ' ' }
  { exit_code: $r.exit_code, change: $next.change, head: $next.sha, error: $why } | to nuon | save --force $"($logfile).done.nuon"
  if $r.exit_code == 0 {
    report done deliver
    save-state (read-state | upsert failed null)
    record-event delivered { change: $next.change, head: $next.sha, log: $logfile }
    notify $"Delivered ($short) to main" $"The canary deploys it next. Log: ($logfile)"
    return
  }
  report failed deliver $why
  jj-quiet $repo git fetch --remote origin | ignore
  let moved = (jj-quiet $repo log --no-graph -r $"present\(($next.bookmark)@origin\)" -T commit_id | get stdout | str trim)
  let sha = if ($moved | is-empty) { $next.sha } else { $moved }
  save-state (read-state | upsert failed { sha: $sha, change: $next.change, at: (date now | format date '%+'), error: $why })
  record-event deliver-failed { change: $next.change, head: $sha, log: $logfile, error: $why }
  notify --urgency critical $"Delivery of ($short) failed" $"($why) autodeliver waits for the change to move before trying again. Log: ($logfile)"
  exit 1
}

# ── Commands ─────────────────────────────────────────────────────────────

def main [] {
  print 'usage: autodeliver once|deliver|pause|resume|retry|status|log|plan-ready|plan-deliver (see the header of this script)'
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

# Deliver the change the last pass picked: what DELIVER_UNIT runs.
def "main deliver" [
  --force # deliver even while paused
] {
  if (is-paused) and not $force {
    log 'paused; not delivering'
    record-event deliver-skipped { why: paused }
    return
  }
  let next = (read-state | get -o next)
  if $next == null {
    log 'nothing picked to deliver'
    return
  }
  save-state (read-state | upsert next null)
  deliver-change (repo) $next
}

def "main pause" [] { touch (paused-file); log 'paused' }

# Forget the last failed delivery, so its change is picked again as it is.
def "main retry" [] {
  let failed = (read-state | get -o failed)
  if $failed == null { log 'no failed delivery to retry'; return }
  save-state (read-state | upsert failed null)
  record-event retry { change: $failed.change?, head: $failed.sha? }
  log $"forgot the failed delivery of ($failed.change? | default '' | str substring 0..7); the next pass may pick it again"
}
def "main resume" [] { rm --force (paused-file); log 'resumed' }

# The state the next pass starts from.
def "main status" [] {
  { paused: (is-paused), running: (delivery-running), repository: (setting REPO $REPO) } | merge (read-state)
}

# The actions it took, newest last.
def "main log" [--last: int = 20] {
  let file = (state-dir | path join events.jsonl)
  if not ($file | path exists) { return [] }
  open --raw $file | lines | where $it != '' | each {|l| try { $l | from json } catch { null } } | compact | last $last
}

# Print the change pick-ready takes from a JSON list, as JSON.
def "main plan-ready" [
  changes: path
  --skip: string # the commit of the last failed delivery
] {
  pick-ready (open $changes) --skip $skip | to json
}

# Print deliver-plan's decision for the state in a JSON file, as JSON.
def "main plan-deliver" [state: path] {
  deliver-plan (open $state) | to json
}
