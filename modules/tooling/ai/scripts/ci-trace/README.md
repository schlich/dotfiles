# ci-trace

A live trace timeline, in the browser, of the jobs that report their progress
as OSC 7501 program status: `ci` jobs, `job-log` jobs such as `luvus-deliver`
and autodeliver's deliveries, `system-switch`, and nixos-switch-main's staged switches. It
reads the same `LOG.status.jsonl` that `watch-job` follows, and shows each
phase as a bar from its first `working` report to `done` or `error`.

It complements the OpenTelemetry traces that `ci dispatch` and `ci land` send
the local viewer when they end (`docs/project/data/features/ci/ci-traces.md`):
ci-trace is live, covers every job that reports status, and needs no viewer.

```nu
ci-trace                       # http://127.0.0.1:7501, jobs under ~/.local/state
ci-trace ~/some/logs --port 7600
```

## What it shows

- One row per phase id. An id with a `/`, such as `clearance/build` or
  `nixbot/nix-eval`, nests under its parent; a parent that never reported
  itself is a group outlined across its children.
- Bars: running (blue, striped, growing against the now line), done (green),
  failed (red), blocked (amber). A retry adds a bar to the same row, counted
  `×N`. A phase that only reported `done` is a diamond at that moment, and
  reports without an id go on the `events` row.
- A running phase's progress as a thin line along its bar; hover for its
  duration and messages, and DETAIL for every report, with links.
- The job list: each job's state, from `LOG.done.nuon` or a ci job's `exit`,
  whether its owner still runs, or, for a job with no record, its phases.

## Keys and modes

The status line always shows the mode and the keys that work in it.

| Mode   | Enter with          | Leave with   | Keys                                                                   |
| ------ | ------------------- | ------------ | ---------------------------------------------------------------------- |
| NORMAL | `esc` from any mode |              | `j`/`k` job, `g`/`G` top/bottom, `⏎` open its trace, `L` log           |
| TRACE  | opening a job       | `esc`        | `j`/`k` phase, `⏎` details, `+`/`-` zoom, `0` fit, `f` follow, `L` log |
| DETAIL | `⏎`                 | `⏎` or `esc` | `j`/`k` phase, `+`/`-` zoom, `L` log                                   |

## How it works

An [http-nu](https://github.com/cablehead/http-nu) app in the Datastar way:
the backend owns the state and the page holds only interaction signals.

- `trace.nu` discovers jobs, reads their records, folds a job's reports into
  phases, and renders HTML with http-nu's HTML DSL. It reads a `job-log`
  job's record, owner, and outcome with `../watch-job/job-files.nu`, the
  module `watch-job` uses, so the timeline and the Monitor agree on whether a
  job runs, finished, or was lost (asking Rex about a job in a Rex terminal).
- `serve.nu` routes. Each job is a page, `/?job=STATUS-FILE`; `/` redirects
  to the running job or the newest. One long-lived `@get('/stream')` per page
  resends the whole view each second it changes, and Datastar morphs it in.
  A signal patch goes out every second regardless, which is how the server
  notices a client that left.
- Bars sit at percentages of the window, so zoom is only the canvas's CSS
  width, and a one-second CSS transition glides them between updates.
- It serves only status files under its roots, and the staged-switch log.

`CI_TRACE_ROOTS` (colon-separated) sets the roots, and `CI_TRACE_DEPLOY` the
staged-switch log (empty leaves it out). The `ci-trace` command sets the
roots from its arguments.

It wakes on a timer rather than on cross.stream's `job.*` frames: http-nu
0.17 cannot open a store the xs daemon holds, nor reach it through its
socket.

## Development

```nu
http-nu eval tests/test.nu
CI_TRACE_ROOTS=tests/fixtures http-nu --datastar --watch 127.0.0.1:7501 serve.nu
```

The `ci-trace` flake check runs the tests.
