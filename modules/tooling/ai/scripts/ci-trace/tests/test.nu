# ci-trace's tests, run with `http-nu eval tests/test.nu` (its embedded
# html and datastar modules are not in plain nu). They copy the fixtures to a
# scratch root, age them so no job reads as live, and check the fold, the
# rendering, the path guard, and the handler's routes.
use std/assert

const HERE = path self .
const TRACE = path self ../trace.nu
const SERVE = path self ../serve.nu
use $TRACE *

let root = (^mktemp -d | str trim)
cp ...(glob ($HERE | path join 'fixtures/*')) $root
for f in (glob $"($root)/*") { ^touch -d '2020-01-01' $f }
$env.CI_TRACE_ROOTS = $root
$env.CI_TRACE_DEPLOY = ''
let land = ($root | path join land.log.status.jsonl)
let ship = ($root | path join ship.status.jsonl)

# Discovery finds both, newest first.
let jobs = (discover)
assert equal ($jobs | get id | sort) ([$land $ship] | sort)

# A ci land: nesting, a retry, a blocked phase, instants, an outcome on record.
let job = (job-info $land)
assert equal $job.state done
assert equal $job.task 'ci land --clearance local'
let tr = (trace-of $job)
assert equal $tr.order [agent rebase preflight clearance clearance/eval clearance/build land mirror]
assert equal ($tr.rows | get clearance/build | get segs | get state) [error done]
assert equal ($tr.rows | get clearance/eval | get segs.0.progress) 95
assert equal ($tr.rows | get land | get segs | get state) [done]
assert equal ($tr.rows | get mirror | get segs.0.instant) true
assert equal ($tr.events | length) 1
# Timed from when the job started, a second before its first report.
assert equal ((($tr.rows | get agent | get segs.0.start) - $tr.t0)) 1000

# A luvus-ship with no record: nixbot/* nests under a synthetic group, a
# stray line is skipped, and the job reads as done from its closed phases.
let sjob = (job-info $ship)
assert equal $sjob.state done
let str = (trace-of $sjob)
assert equal $str.order [prek gate deliver nixbot nixbot/nix-eval nixbot/nix-build]
assert equal ($str.rows | get nixbot | get synthetic) true

# A job that names its owner is judged as watch-job judges it (job-files.nu):
# lost once its owner is gone without a result, running while it lives.
let report = '{"time":"2026-12-05T12:00:00-06:00","state":"working","id":"build","msg":"building"}'
# PID 1 always runs, even in the build sandbox; http-nu has no $nu.pid.
for job in [[name pid]; [lost 999999999] [live 1]] {
  $"($report)\n" | save ($root | path join $"($job.name).log.status.jsonl")
  { pid: $job.pid, task: $job.name } | to nuon | save ($root | path join $"($job.name).log.job.nuon")
}
assert equal (job-info ($root | path join lost.log.status.jsonl)).state lost
assert equal (job-info ($root | path join live.log.status.jsonl)).state running
assert equal (job-info ($root | path join live.log.status.jsonl)).task live

assert equal (fmt-dur 3500) '3.5s'
assert equal (fmt-dur 62_000) '1m02s'
assert equal (fmt-dur 3_720_000) '1h02m'

# Rendering: the canvas holds a row per phase plus the events row, the
# details hold every report, and a link in a message is a link.
let now = (now-ms)
let canvas = (render-canvas $job $tr $now | get __html)
assert equal ($canvas | split row 'class="row' | length | $in - 1) 9
assert ($canvas | str contains 'bar error')
let details = (render-details $tr | get __html)
assert ($details | str contains 'href="https://example.invalid/commit/194d4c93"')
let log = (render-log $job.log | get __html)
assert ($log | str contains 'Rebased 1 commits')

# Only status files under a root are served.
assert (allowed $land)
assert not (allowed '/etc/passwd')
assert not (allowed ($root | path join ../x.status.jsonl))

# The handler: / redirects to a job's page, a page carries the keymap and
# the stream, and unknown paths and jobs are refused.
let handler = (source $SERVE)
let req = {|path, query| { method: GET, path: $path, query: $query, headers: {} } }
# The status rides on the pipeline's metadata, which `let` would drop.
let status = {|path, query| do $handler (do $req $path $query) | metadata | get -o 'http.response'.status | default 200 }
assert equal (do $status '/' {}) 302
let page = (do $handler (do $req '/' { job: $land }))
assert ($page | str contains "data-on:keydown__window")
assert ($page | str contains '/stream?job=')
assert ($page | str contains 'id="canvas"')
assert equal (do $status '/' { job: '/etc/passwd' }) 404
assert equal (do $status '/stream' { job: '/etc/passwd' }) 404
assert equal (do $status '/nope' {}) 404

rm -r $root
print 'ci-trace: all tests passed'
