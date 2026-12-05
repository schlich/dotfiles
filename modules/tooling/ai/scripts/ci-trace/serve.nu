# ci-trace: a live trace timeline of OSC 7501 job reports, Datastar-style.
#
#   CI_TRACE_ROOTS=DIR:DIR http-nu --datastar 127.0.0.1:7501 serve.nu
#
# The `ci-trace` command (ci-trace.nu) runs it that way.
#
# The backend owns the trace: one long-lived @get per page streams the whole
# view (header, timeline, details, log, job list) every second it changes,
# and Datastar morphs it in. Each job is its own page, /?job=STATUS-FILE.
# The page keeps only interaction signals: mode, selected row and job, zoom,
# follow, and the log toggle.
use http-nu/html *
use http-nu/datastar *

const HERE = path self .
const TRACE = path self trace.nu
use $TRACE *

# One keymap, its hints on the status line. Esc returns to NORMAL from any
# mode; ⏎ toggles DETAIL and pressing it again returns to TRACE.
const KEYS = "evt.ctrlKey || evt.metaKey || evt.altKey || (
  evt.key === 'Escape' ? ($mode = 'NORMAL', $log = false) :
  evt.key === 'L' ? ($log = !$log) :
  $mode === 'NORMAL' ? (
    ['j', 'ArrowDown'].includes(evt.key) ? (evt.preventDefault(), $jobi = Math.min($njobs - 1, $jobi + 1)) :
    ['k', 'ArrowUp'].includes(evt.key) ? (evt.preventDefault(), $jobi = Math.max(0, $jobi - 1)) :
    evt.key === 'g' ? ($jobi = 0) :
    evt.key === 'G' ? ($jobi = $njobs - 1) :
    evt.key === 'Enter' ? ($jobi === $cur ? ($mode = 'TRACE') : document.getElementById('job-' + $jobi).click()) : 0
  ) : (
    ['j', 'ArrowDown'].includes(evt.key) ? (evt.preventDefault(), $row = Math.min($nrows - 1, $row + 1)) :
    ['k', 'ArrowUp'].includes(evt.key) ? (evt.preventDefault(), $row = Math.max(0, $row - 1)) :
    evt.key === 'Enter' ? ($mode = $mode === 'DETAIL' ? 'TRACE' : 'DETAIL') :
    ['+', '='].includes(evt.key) ? ($zoom = Math.min(64, $zoom * 2), $follow = false) :
    evt.key === '-' ? ($zoom = Math.max(1, $zoom / 2)) :
    evt.key === '0' ? ($zoom = 1, $follow = true) :
    evt.key === 'f' ? ($follow = !$follow) : 0
  ))"

const HINTS = {
  NORMAL: [[j/k job] [⏎ 'open trace'] [g/G top/bottom] [L log]]
  TRACE: [[j/k phase] [⏎ details] [+/- zoom] ['0' fit] [f follow] [L log] [esc normal]]
  DETAIL: [[j/k phase] [⏎ 'close details'] [+/- zoom] [L log] [esc normal]]
}

def respond [status: int, body: string, headers: record = {}] {
  $body | metadata set { merge { 'http.response': { status: $status, headers: $headers } } }
}

def known [status: string]: nothing -> bool { allowed $status }

# Each part of the view that changes, by the id Datastar morphs it into.
def view [job: record, jobs: list<record>, now: int]: nothing -> record {
  let tr = (trace-of $job)
  let parts = {
    head: (render-head $job $tr $now)
    canvas: (render-canvas $job $tr $now)
    details: (render-details $tr)
    logpane: (render-log $job.log)
    joblist: (render-jobs $jobs $job.id)
  }
  {
    parts: $parts
    html: ($parts | values | get __html | str join "\n")
    nrows: (($tr.order | length) + (if ($tr.events | is-empty) { 0 } else { 1 }))
  }
}

def page-empty [] {
  (HTML (HEAD (TITLE ci-trace) (LINK {rel: stylesheet, href: '/trace.css'}))
    (BODY (DIV {class: empty} $"No *.status.jsonl under (roots | str join ', ')")))
  | get __html
}

def page [status: string] {
  let jobs = (discover)
  let job = (job-info $status)
  let v = (view $job $jobs (now-ms))
  let cur = ($jobs | enumerate | where {|e| $e.item.id == $status } | get -o 0.index | default 0)
  let signals = { mode: TRACE, row: 0, jobi: $cur, cur: $cur, zoom: 1, follow: true, log: false, njobs: ($jobs | length), nrows: $v.nrows, tick: 0, running: ($job.state == running) }
  let hints = ($HINTS | items {|mode, keys|
    SPAN {class: hints, 'data-show': $"$mode === '($mode)'"} ($keys | each {|k| [(KBD $k.0) (SPAN {class: k} $k.1)] } | flatten)
  })
  (HTML
    (HEAD
      (META {charset: utf-8})
      (META {name: viewport, content: 'width=device-width, initial-scale=1'})
      (META {name: color-scheme, content: 'dark light'})
      (TITLE $"ci-trace · ($job.task)")
      (LINK {rel: stylesheet, href: '/trace.css'})
      (SCRIPT {type: module, src: $DATASTAR_JS_PATH}))
    (BODY {
        'data-signals': ($signals | to json --raw)
        'data-on:keydown__window': $KEYS
        'data-init': $"@get\('/stream?job=($status | url encode)'\)"
      }
      (ASIDE {id: jobs} (H2 Jobs) $v.parts.joblist)
      (SECTION {id: main}
        $v.parts.head
        (DIV {
            id: scroller
            'data-attr:style': "'--zoom: ' + $zoom"
            'data-effect': '$tick >= 0 && $follow && $running && $zoom > 1 && (el.scrollLeft = el.scrollWidth)'
            'data-on:wheel__passive': 'evt.deltaX && ($follow = false)'
          }
          $v.parts.canvas)
        $v.parts.details
        $v.parts.logpane)
      (FOOTER {id: status}
        (SPAN {id: mode, 'data-text': '$mode', 'data-attr:class': '$mode'} TRACE)
        $hints
        (SPAN {class: r, 'data-text': "[$log ? 'log on' : '', $mode !== 'NORMAL' ? 'zoom ' + $zoom + '×' : '', $running ? ($follow ? 'following' : 'paused') : ''].filter(Boolean).join(' · ')"}))))
  | get __html
}

# The whole view, resent each second it changes; the job list is rescanned
# every fifth second. Datastar morphs each top-level element by its id.
def stream [status: string] {
  generate {|st|
    if not $st.first { sleep 1sec }
    let jobs = if $st.n mod 5 == 0 { discover } else { $st.jobs }
    let job = (job-info $status)
    let v = (view $job $jobs (now-ms))
    let cur = ($jobs | enumerate | where {|e| $e.item.id == $status } | get -o 0.index | default (-1))
    # The signals go out every tick: besides driving follow, writing them is
    # how the server notices a client that left, which ends this loop.
    let signals = ({ tick: $st.n, running: ($job.state == running), njobs: ($jobs | length), nrows: $v.nrows, cur: $cur } | to datastar-patch-signals)
    let out = if $v.html == $st.last { [$signals] } else { [($v.html | to datastar-patch-elements) $signals] }
    { out: $out, next: { first: false, n: ($st.n + 1), jobs: $jobs, last: $v.html } }
  } { first: true, n: 0, jobs: [], last: '' }
  # `flatten` would collect the endless stream; format each tick as it comes.
  | each {|events| $events | to sse }
  | metadata set { merge { 'http.response': { headers: { content-type: 'text/event-stream', cache-control: 'no-cache', connection: 'keep-alive' } } } }
}

def home [] {
  let jobs = (discover)
  if ($jobs | is-empty) { page-empty } else {
    let pick = ($jobs | where state == running | append $jobs | first)
    respond 302 '' { Location: $"/?job=($pick.id | url encode)" }
  }
}

{|req|
  let status = $req.query.job?
  match $req.path {
    '/trace.css' => (.static $HERE '/trace.css')
    '/stream' => (if (known ($status | default '')) { stream $status } else { respond 404 'unknown job' })
    '/' => (if $status == null { home } else if (known $status) { page $status } else { respond 404 'unknown job' })
    _ => (respond 404 'not found')
  }
}
