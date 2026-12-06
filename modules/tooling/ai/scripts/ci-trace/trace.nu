# ci-trace: discover jobs that write OSC 7501 reports, fold a job's
# `LOG.status.jsonl` into a trace of phases, and render it as HTML for
# Datastar to morph. All state lives here; the page holds only the
# interaction signals (mode, selected row, zoom, follow, log).
use http-nu/html *
# A job's record, whether its owner still runs, and its outcome, as watch-job
# reads them, so the timeline and the Monitor agree.
use ../watch-job/job-files.nu [job-record owner-state job-result]

# nixos-switch-main's staged-switch log; CI_TRACE_DEPLOY names another, and
# an empty one leaves it out.
def deploy-log []: nothing -> string {
  $env.CI_TRACE_DEPLOY? | default '/var/lib/nixos-switch-main/status.jsonl'
}

def is-deploy [status: string]: nothing -> bool {
  let d = (deploy-log)
  $d != '' and $status == $d
}

export def now-ms []: nothing -> int { (date now | into int) // 1_000_000 }

def ms [t: any]: nothing -> any {
  try { ($t | into datetime | into int) // 1_000_000 } catch { null }
}

# Where to look for jobs: CI_TRACE_ROOTS (colon-separated), else ~/.local/state.
export def roots []: nothing -> list<string> {
  $env.CI_TRACE_ROOTS? | default ($env.HOME | path join .local/state) | split row ':' | where $it != ''
}

# ---- jobs ----------------------------------------------------------------

# A stale job with no owner or outcome on record: done when every phase it
# reported closed, failed when any phase's last report failed.
def inferred [status: string]: nothing -> string {
  if (is-deploy $status) { return 'unknown' }
  let last = (reports $status | where id? != null | where state != clear | group-by id | values | each { last | get state })
  if ($last | is-empty) or ($last | any { $in in [working blocked] }) { 'unknown' } else if ($last | any { $in in [error failed] }) { 'failed' } else { 'done' }
}

# What a job's files say about it: what it runs, where, and how it stands.
# A `job-log` job is read as watch-job reads it (job-files.nu); an earlier ci
# MCP job (`DIR/log` beside `meta.json` and `exit`) and the staged-switch log
# are read here.
export def job-info [status: string]: nothing -> record {
  let log = ($status | str replace --regex '\.status\.jsonl$' '')
  let file = (ls $status | first)
  let meta_file = ($log | path dirname | path join meta.json)
  let exit_file = ($log | path dirname | path join exit)
  let ci = ($log | path basename) == log and ($meta_file | path exists)
  let job = if $ci {
    let m = (open $meta_file)
    { task: ($m.args? | default [] | prepend ci | str join ' '), cwd: $m.workspace?, started: $m.started?, pid: $m.pid?, topic: $m.topic?, rex: null }
  } else if (is-deploy $status) {
    { task: 'nixos-switch-main (staged switches)', cwd: null, started: null, pid: null, topic: null, rex: null }
  } else {
    job-record $log
  }
  let outcome = if $ci {
    if ($exit_file | path exists) { { exit_code: (open --raw $exit_file | str trim | into int) } } else { null }
  } else {
    try { job-result $log } catch { {} }
  }
  let mtime = (ms $file.modified)
  # Only a job that names its owner can be asked whether it still runs; one
  # with no record is judged by how recently it reported, then its phases.
  let owned = $job.pid != null or $job.rex?.block? != null
  let state = if $outcome != null {
    if $outcome.exit_code? == 0 { 'done' } else { 'failed' }
  } else if $owned {
    if (owner-state $job).alive { 'running' } else { 'lost' }
  } else if ((now-ms) - $mtime) < 600_000 { 'running' } else { inferred $status }
  let name = if $ci { $log | path dirname | path basename } else if (is-deploy $status) { 'nixos-switch-main' } else { $log | path basename }
  $job | merge {
    id: $status, log: $log, name: $name, state: $state, mtime: $mtime
    exit: $outcome.exit_code?, error: $outcome.error?
  }
}

export def discover [--limit: int = 60]: nothing -> list<record> {
  roots
  | each {|root|
    if ($root | str ends-with .status.jsonl) { [$root] } else if ($root | path exists) {
      glob $"($root)/**/*.status.jsonl" --depth 6
    } else { [] }
  }
  | flatten
  | append (deploy-log | if $in != '' and ($in | path exists) { [$in] } else { [] })
  | uniq
  | if ($in | is-empty) { [] } else { ls ...$in | sort-by modified --reverse | first $limit | get name }
  | each {|f| try { job-info $f } catch { null } }
  | compact
}

# Whether `status` is a status file this server may read: under a root, or
# the deploy log.
export def allowed [status: string]: nothing -> bool {
  if not ($status | path exists) { return false }
  let real = ($status | path expand)
  if (deploy-log) != '' and $real == (deploy-log | path expand) { return true }
  if not ($real | str ends-with .status.jsonl) { return false }
  (roots | any {|r| $real == ($r | path expand) or ($real | str starts-with $"($r | path expand)/") })
}

# ---- reports and the trace ------------------------------------------------

def tail-text [file: string, bytes: int]: nothing -> string {
  if not ($file | path exists) { return '' }
  let size = (ls $file | get 0.size | into int)
  if $size <= $bytes { return (open --raw $file | into string) }
  open --raw $file | into binary | bytes at (($size - $bytes)..) | decode utf-8 | lines | skip 1 | str join "\n"
}

export def reports [status: string]: nothing -> list<record> {
  tail-text $status 262_144
  | lines
  | each {|l| try { $l | from json } catch { null } }
  | where {|r| $r != null and ($r | describe) starts-with record and $r.state? != null }
}

def parent-of [id: string]: nothing -> any {
  if ($id | str contains '/') { $id | str replace --regex '/[^/]*$' '' } else { null }
}

# Add a row for `id` unless there is one, placing a child after its
# parent's last descendant.
def ensure-row [tr: record, id: string, synthetic: bool]: nothing -> record {
  if $id in $tr.rows { return $tr }
  let parent = (parent-of $id)
  let tr = if $parent != null { ensure-row $tr $parent true } else { $tr }
  let order = if $parent == null { $tr.order | append $id } else {
    let after = ($tr.order | enumerate | where {|e| $e.item == $parent or ($e.item | str starts-with $"($parent)/") } | get index | math max)
    $tr.order | insert ($after + 1) $id
  }
  let row = { id: $id, depth: (($id | split row '/' | length) - 1), segs: [], reports: [], synthetic: $synthetic }
  $tr | merge { order: $order, rows: ($tr.rows | insert $id $row) }
}

# Fold one report: a phase runs from its first `working` report to `done`
# or `error`; another `working` after that starts a retry.
def fold-one [tr: record, r: record]: nothing -> record {
  let t = (ms $r.time?)
  if $t == null or $r.state == clear { return $tr }
  let tr = $tr | merge {
    t0: (if $tr.t0 == null or $t < $tr.t0 { $t } else { $tr.t0 })
    last: (if $tr.last == null or $t > $tr.last { $t } else { $tr.last })
  }
  if $r.id? == null { return ($tr | update events { append { t: $t, r: $r } }) }
  let tr = (ensure-row $tr $r.id false)
  let row = ($tr.rows | get $r.id)
  let segs = $row.segs
  let n = ($segs | length)
  let open = $n > 0 and ($segs | last | get end) == null
  let segs = if $r.state in [working blocked] {
    if $open {
      $segs | update ($n - 1) {|s| $s | merge { state: $r.state, msg: ($r.msg? | default $s.msg), progress: ($r.progress? | default $s.progress) } | update updates { $in + 1 } }
    } else {
      $segs | append { start: $t, end: null, state: $r.state, first: $r.msg?, msg: $r.msg?, progress: $r.progress?, updates: 1, instant: false }
    }
  } else {
    let end = if $r.state == done { 'done' } else if $r.state in [error failed] { 'error' } else { $r.state }
    if $open {
      $segs | update ($n - 1) {|s| $s | merge { end: $t, state: $end, msg: (if ($r.msg? | default '') == '' { $s.msg } else { $r.msg }) } | update updates { $in + 1 } }
    } else {
      $segs | append { start: $t, end: $t, state: $end, first: $r.msg?, msg: $r.msg?, progress: null, updates: 1, instant: true }
    }
  }
  let row = ($row | merge { segs: $segs, synthetic: false } | update reports { append $r })
  $tr | update rows { update $r.id $row }
}

export def fold [reports: list<record>]: nothing -> record {
  $reports | reduce --fold { order: [], rows: {}, events: [], t0: null, last: null } {|r, tr| fold-one $tr $r }
}

# A job's trace, timed from when the job started when it says so.
export def trace-of [job: record]: nothing -> record {
  let tr = (fold (reports $job.id))
  let started = (ms $job.started)
  if $tr.t0 != null and $started != null and $started < $tr.t0 { $tr | update t0 $started } else { $tr }
}

# ---- rendering -------------------------------------------------------------

export def fmt-dur [ms: any]: nothing -> string {
  if $ms == null { return '' }
  let s = ([$ms 0] | math max) / 1000
  if $s < 10 { return $"($s | math round --precision 1 | into string --decimals 1)s" }
  if $s < 60 { return $"($s | math round)s" }
  let m = ($s // 60 | into int)
  let r = ($s mod 60 | math round | into int)
  if $m < 60 { $"($m)m($r | fill --alignment right --character '0' --width 2)s" } else { $"($m // 60)h($m mod 60 | fill --alignment right --character '0' --width 2)m" }
}

const GLYPH = { working: '▶', blocked: '⏸', done: '✓', error: '✗', failed: '✗', group: '▸', 'open-ended': '?' }

def nice-step [span: int]: nothing -> int {
  [1 2 5 10 15 30 60 120 300 600 900 1800 3600 7200 14400] | each { $in * 1000 } | where {|s| $span / $s <= 8 } | append 14_400_000 | first
}

def pct [t: int, w: record]: nothing -> string {
  $"((($t - $w.t0) * 100 / $w.span) | math round --precision 3)%"
}

def row-extent [tr: record, id: string, end_open: int]: nothing -> list<int> {
  let segs = ($tr.order | where {|o| $o == $id or ($o | str starts-with $"($id)/") } | each {|o| $tr.rows | get $o | get segs } | flatten)
  if ($segs | is-empty) { return [$tr.t0 $tr.t0] }
  [($segs | get start | math min) ($segs | each {|s| $s.end | default $end_open } | math max)]
}

def row-state [row: record, running: bool]: nothing -> string {
  if ($row.segs | is-empty) { return 'group' }
  let s = ($row.segs | last)
  if $s.end == null { if $running { $s.state } else { 'open-ended' } } else { $s.state }
}

def seg-title [id: string, s: record, k: int, n: int, w: record, end: int]: nothing -> string {
  [
    $"($id)(if $n > 1 { $' · attempt ($k + 1)/($n)' } else { '' })"
    (if $s.instant { $"($s.state) at +(fmt-dur ($s.start - $w.t0))" } else { $"($s.state) · (fmt-dur ($end - $s.start)) from +(fmt-dur ($s.start - $w.t0))" })
    (if $s.first != null and $s.first != $s.msg { $s.first })
    $s.msg
  ] | compact | where $it != '' | str join "\n"
}

export def render-head [job: record, tr: record, now: int]: nothing -> record {
  let t0 = $tr.t0
  let end = if $t0 == null { null } else { [($tr.last | default $t0) (if $job.state == running { $now } else { 0 }) ($t0 + 1000)] | math max }
  (HEADER {id: head}
    (SPAN {class: [badge $"b-($job.state)"]} $"($job.state)(if $job.exit != null { $' · exit ($job.exit)' } else { '' })")
    (SPAN {class: task} $job.task)
    (SPAN {class: meta} ($job.cwd | default ''))
    (SPAN {class: meta} (if $t0 == null { '' } else { $"($t0 * 1_000_000 | into datetime | date to-timezone local | format date '%b %d %H:%M:%S') · (fmt-dur ($end - $t0))" }))
    (if $job.error != null { SPAN {class: [meta st-error]} $job.error } else { '' })
  )
}

# The timeline: a ruler, one row per phase, and grid lines. Positions are
# percentages of the window, so zoom is only the canvas's CSS width.
export def render-canvas [job: record, tr: record, now: int]: nothing -> record {
  if $tr.t0 == null { return (DIV {id: canvas} (DIV {class: empty} 'Waiting for the first report…')) }
  let running = $job.state == running
  let t0 = $tr.t0
  let end = ([($tr.last | default $t0) (if $running { $now } else { 0 }) ($t0 + 1000)] | math max)
  let w = { t0: $t0, span: ($end - $t0) }
  let open_end = if $running { $now } else { $tr.last }
  let step = (nice-step $w.span)
  let ticks = (seq 0 $step $w.span | each {|t| $t0 + $t })
  let has_events = ($tr.events | is-not-empty)
  let ids = if $has_events { $tr.order | prepend '' } else { $tr.order }
  let rows = ($ids | enumerate | each {|e|
    let i = $e.index
    let attrs = {
      class: row
      'data-class:sel': $"$mode !== 'NORMAL' && $row === ($i)"
      'data-on:click': $"$row = ($i); $mode = $mode === 'NORMAL' ? 'TRACE' : $mode"
    }
    if $e.item == '' {
      (DIV $attrs
        (DIV {class: lab} (SPAN '◆') (SPAN {class: id} events) (SPAN {class: dur} ($tr.events | length | into string)))
        (DIV {class: track} ($tr.events | each {|ev|
          let st = if $ev.r.state in [done error failed blocked working] { $ev.r.state } else { 'other' }
          DIV {class: [diamond $st], style: $"left: (pct $ev.t $w)", title: $"($ev.r.msg? | default $ev.r.state)\n($ev.r.state) at +(fmt-dur ($ev.t - $t0))"}
        }))
      )
    } else {
      let row = ($tr.rows | get $e.item)
      let st = (row-state $row $running)
      let ext = (row-extent $tr $e.item $open_end)
      let n = ($row.segs | length)
      let all_instant = $n > 0 and ($row.segs | all { $in.instant })
      let bars = ($row.segs | enumerate | each {|sk|
        let s = $sk.item
        let send = ($s.end | default $open_end)
        let title = (seg-title $e.item $s $sk.index $n $w $send)
        if $s.instant {
          DIV {class: [diamond $s.state], style: $"left: (pct $s.start $w)", title: $title}
        } else {
          let cls = if $s.end == null and not $running { 'open-ended' } else { $s.state }
          (DIV {class: [bar $cls], style: $"left: (pct $s.start $w); width: (pct ($t0 + $send - $s.start) $w)", title: $title}
            (SPAN ($s.msg | default ''))
            (if $s.progress != null and $s.end == null { DIV {class: prog, style: $"width: ([$s.progress 100] | math min)%"} } else { '' }))
        }
      })
      let group = if $row.synthetic { [(DIV {class: [bar group], style: $"left: (pct $ext.0 $w); width: (pct ($t0 + $ext.1 - $ext.0) $w)"})] } else { [] }
      (DIV ($attrs | insert 'data-effect' $"$row === ($i) && $mode !== 'NORMAL' && el.scrollIntoView\({block: 'nearest'}\)")
        (DIV {class: lab, style: $"padding-left: (8 + $row.depth * 16)px"}
          (SPAN {class: $"st-($st)"} ($GLYPH | get -o $st | default '•'))
          (SPAN {class: id, title: $e.item} ($e.item | split row '/' | last))
          (if $n > 1 { SPAN {class: tries} $"×($n)" } else { '' })
          (SPAN {class: dur} (if $all_instant { $"+(fmt-dur ($ext.0 - $t0))" } else { fmt-dur ($ext.1 - $ext.0) })))
        (DIV {class: track} ($group | append $bars)))
    }
  })
  (DIV {id: canvas}
    (DIV {class: ruler} (DIV {class: lab}) (DIV {class: track} ($ticks | each {|t| DIV {class: tick, style: $"left: (pct $t $w)"} $"+(fmt-dur ($t - $t0))" })))
    $rows
    (if ($ids | is-empty) { DIV {class: empty} 'No phases reported yet' } else { '' })
    (DIV {class: gridwrap}
      ($ticks | skip 1 | each {|t| DIV {class: grid, style: $"left: (pct $t $w)"} })
      (if $running { DIV {class: nowline, style: 'left: 100%'} } else { '' })))
}

# Every phase's reports, each shown only while its row is selected in DETAIL.
export def render-details [tr: record]: nothing -> record {
  let t0 = ($tr.t0 | default 0)
  let ids = if ($tr.events | is-not-empty) { $tr.order | prepend '' } else { $tr.order }
  (DIV {id: details, 'data-show': "$mode === 'DETAIL' && !$log"}
    ($ids | enumerate | each {|e|
      let list = if $e.item == '' { $tr.events | get r } else { $tr.rows | get $e.item | get reports }
      (TABLE {'data-show': $"$row === ($e.index)"}
        ($list | each {|r|
          (TR
            (TD {class: o} $"+(fmt-dur ((ms $r.time) - $t0))")
            (TD {class: [o $"st-($r.state)"]} $"($r.state)(if $r.progress? != null { $' ($r.progress)%' } else { '' })")
            (TD (linkify ($r.msg? | default ''))))
        }))
    }))
}

def linkify [text: string]: nothing -> any {
  if $text !~ 'https?://' { return $text }
  $text | split row ' ' | each {|word|
    if ($word | str starts-with http) { [(A {href: $word, target: _blank, rel: noreferrer} $word) ' '] } else { [$word ' '] }
  } | flatten
}

export def render-log [log: string]: nothing -> record {
  let lines = (tail-text $log 65_536 | ansi strip | lines | where {|l| ($l | str trim) != '' } | last 400)
  (PRE {id: logpane, 'data-show': '$log', 'data-effect': '$log && $tick >= 0 && (el.scrollTop = el.scrollHeight)'}
    (if ($lines | is-empty) { '(log is empty)' } else { $lines | str join "\n" }))
}

export def render-jobs [jobs: list<record>, current: string]: nothing -> record {
  (DIV {id: joblist}
    (if ($jobs | is-empty) { DIV {class: empty} 'No *.status.jsonl found' } else { '' })
    ($jobs | enumerate | each {|e|
      let j = $e.item
      (A {
          id: $"job-($e.index)"
          href: $"/?job=($j.id | url encode)"
          class: [job (if $j.id == $current { 'cur' } else { '' })]
          'data-class:sel': $"$mode === 'NORMAL' && $jobi === ($e.index)"
          'data-effect': $"$mode === 'NORMAL' && $jobi === ($e.index) && el.scrollIntoView\({block: 'nearest'}\)"
        }
        (DIV {class: t} (SPAN {class: [dot $"s-($j.state)"]}) $j.task)
        (DIV {class: m} (SPAN $j.name) (SPAN ($j.mtime * 1_000_000 | into datetime | date to-timezone local | format date '%b %d %H:%M'))))
    }))
}
