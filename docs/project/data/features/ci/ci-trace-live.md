---
type: feature
description: The ci-trace command shows every job that writes OSC 7501 status reports as a live trace timeline in the browser, an http-nu Datastar app.
stage: implemented
generated:
  by: claude-code/opus-5.5
  at: 2026-12-05T21:15:00Z
sources:
- id: ci-trace
  resource: modules/tooling/ai/scripts/ci-trace/README.md
  title: ci-trace's README, keys, and design
- id: common
  resource: modules/tooling/ai/shared/common.nix
  title: installs ci-trace beside watch-job and runs its check
---

# Live trace timeline of jobs

## Purpose

`watch-job` gives a running job one line per report in a narrow panel, and
[Traces of ci landings](ci-traces.md) sends a `ci` run to the OpenTelemetry
viewer once it ends. Neither shows a job's phases side by side while it runs,
nor covers luvus-ship, luvus-deliver, or system-switch. `ci-trace` does, from
the same `LOG.status.jsonl` reports.

## Behaviour

- `ci-trace` serves <http://127.0.0.1:7501>: a job list, and per job a page with
  one row per phase id, nested by `/`, whose bars run from the first `working`
  report to `done` or `error`. A retry adds a bar to its row; a report with no
  `working` before it is a point.
- The page updates every second while it is open, from a server that owns all
  the state; the browser keeps only the mode, the selected row, zoom, follow,
  and the log toggle.
- Its status line always shows the mode (NORMAL, TRACE, DETAIL) and the keys
  that work in it; `esc` returns to NORMAL from any mode.
- It serves only status files under its roots, by default `~/.local/state`, and
  nixos-switch-main's staged-switch log.

## Scenario

### Scenario: Watch a delivery's phases as they run

- **WHEN** `luvus-ship --deliver` runs as a `job-log` job under `~/.local/state`
- **THEN** `ci-trace` lists it as running, and its page shows prek, sync, gate,
  merge, and deliver as bars, with nixbot's eval and build nested under a
  `nixbot` group as their reports arrive
