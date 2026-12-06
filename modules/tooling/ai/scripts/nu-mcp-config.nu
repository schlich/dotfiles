# Session config for the Nushell MCP server.

# Past the ~10kb default, a result is replaced by a bare "output truncated"
# note. The limit must be a filesize on the session stack; nu --mcp ignores it
# as a process environment string.
$env.NU_MCP_OUTPUT_LIMIT = 50kb

# Agents that T3 Code starts (modules/tooling/ai/clients/t3code/t3code-server.nix sets
# T3_FLEET_DIRENV) inherit no shell's direnv hook, so load the environment of
# the directory this server starts in, the agent's project, as the hook
# would. direnv's allow list still decides, and a dev shell that takes longer
# than 20s to build loads nothing rather than stall the server's start.
# T3CODE_DIRENV_HOOK keeps the unit's bash hook out of direnv's own shells.
if ($env.T3_FLEET_DIRENV? == "1") {
  let loaded = (try { with-env { T3CODE_DIRENV_HOOK: "1" } { ^timeout 20 direnv export json | complete } } catch { null })
  if $loaded != null and $loaded.exit_code == 0 and ($loaded.stdout | str trim | is-not-empty) {
    let exports = ($loaded.stdout | from json)
    let unset = ($exports | transpose name value | where value == null | get name)
    let set = ($exports | reject ...$unset)
    load-env (if 'PATH' in $set { $set | update PATH { split row (char esep) } } else { $set })
    if ($unset | is-not-empty) { hide-env --ignore-errors ...$unset }
  }
}

# The runner a Rex job's terminal runs, shipped beside this file.
const job_runner = path self job-runner.nu

# Run a closure as a background job the harness can follow: both output
# streams of its external commands go to LOG, the outcome to `LOG.done.nuon`,
# its OSC 7501 reports (osc7501.nu's PST_FILE) to `LOG.status.jsonl`, and
# the owner's pid, the job's cross.stream topic, and what it runs where
# since when to `LOG.job.nuon`, so a watcher can name the job, tell a lost
# job from a slow one, and wake the moment it ends.
# Follow it with a Monitor running `watch-job LOG`. A job an agent in T3 Code
# starts also names its thread (T3CODE_THREAD_ID), so t3code-jobs opens a
# terminal in that thread's drawer that streams the log.
#
# Where the Rex server answers, the job runs in a Rex terminal by default,
# labelled `job:LOG-NAME` in the Rex session `jobs`. Rex is a systemd user
# service, so the job survives a restart of Claude Code, OpenCode, or this
# server: the terminal runs job-runner.nu, which writes every file above
# itself and records the terminal in `LOG.job.nuon`. The terminal stays open
# after the job exits, so its screen, exit code, and OSC 7501 records stay
# readable with `rex capture -s jobs -b job:LOG-NAME`, `rex wait`, and
# `nurx status`, until later jobs crowd it out: Rex allows 64 windows a
# session, so job-log closes the oldest finished job terminals once `jobs`
# holds 48. Only the closure's source travels, to a fresh `nu -n` with
# this session's PATH: it sees no captured variables and none of this
# session's commands. A closure that uses either runs here instead, as a
# Nushell job that dies with this server; so does any closure with --here,
# or when Rex is down. The result's `mode` says which it got. --rex insists
# on Rex, failing rather than falling back, and --memory-max SIZE caps the
# job's memory in a systemd scope of its own inside the terminal, so a gate
# build cannot push the host out of memory.
#
# The log takes only text, written as the commands produce it, so the closure
# must end in an external command or text: a record, a list, or null cannot
# be written there, and the job fails after its work is done. Report anything
# typed with `pst report` instead, which reaches the watcher as a record.
# Capturing the closure's value would cost the streaming log and the exit
# code of its last external command.
def job-log [
  log: path # Log file, usually in the session scratchpad
  task: closure # Work to run, ending in an external command or text; redirect nothing inside it
  --cwd: path # Directory to run in (default: the current one)
  --rex # Run in Rex, or fail: no fallback to a job in this session
  --here # Run as a Nushell job in this session, which dies with it
  --memory-max: string # Cap the job's memory, such as 8G (Rex only)
]: nothing -> record {
  let cwd = ($cwd | default $env.PWD | path expand)
  if $here and ($rex or $memory_max != null) {
    error make { msg: "job-log: --here runs in this session; --rex and --memory-max need Rex" }
  }
  let insist = $rex or $memory_max != null
  # --rex may start a Rex server that is down; the default only uses one.
  let why_not = if $here { 'asked for --here' } else if not $insist and not (rex-up) { 'the Rex server does not answer' } else { session-only $task }
  if $why_not == null {
    return (job-log-rex $log $task $cwd $memory_max)
  }
  if $insist {
    error make { msg: $"job-log: cannot run in Rex: ($why_not)" }
  }
  job-log-here $log $task $cwd | insert mode here | insert note (if $here { null } else { $"in this session, which a restart ends: ($why_not)" }) | compact note
}

# job-log in this session: a Nushell job writes the files.
def job-log-here [log: path, task: closure, cwd: path]: nothing -> record {
  let log = ($log | path expand)
  mkdir ($log | path dirname)
  # A reused log path must not hand a watcher the previous run's state.
  for suffix in [done.nuon status.jsonl seen] { rm --force $"($log).($suffix)" }
  "" | save --force $log
  let topic = $"job.(random uuid)"
  # The closure's source, on one line, is what the watcher's JOB line runs.
  let label = (view source $task | str trim --char '{' | str trim --char '}' | str replace --all --regex '\s+' ' ' | str trim | str substring 0..<120)
  { pid: $nu.pid, topic: $topic, task: $label, cwd: $cwd, started: (date now), thread: $env.T3CODE_THREAD_ID? } | save --force $"($log).job.nuon"
  job-event $"($topic).start" ({ log: $log, cwd: $cwd, pid: $nu.pid } | merge (job-thread))
  let id = (job spawn --description ($log | path basename) {
    let outcome = try {
      cd $cwd
      with-env { PST_FILE: $"($log).status.jsonl" } { do $task o+e>> $log }
      { exit_code: 0 }
    } catch {|err|
      { exit_code: ($env.LAST_EXIT_CODE? | default 1), error: $err.msg }
    }
    $outcome | save --force $"($log).done.nuon"
    job-event $"($topic).done" { outcome: $outcome }
  })
  { job: $id, log: $log }
}

# Whether the local Rex server answers, without starting one.
def rex-up []: nothing -> bool {
  if (which rex | where type == external | is-empty) { return false }
  try { (^rex ls --json --autostart=false --timeout 3s | complete).exit_code == 0 } catch { false }
}

# The closure's body: its source without the braces and an empty `||`.
def closure-body [task: closure]: nothing -> string {
  view source $task | str trim | str replace --regex '^\{\s*(\|\s*\|)?' '' | str replace --regex '\}$' '' | str trim
}

# Why a closure cannot run in a fresh `nu -n`, or null when it can: a
# fresh parser reads a variable it never saw as garbage, and a command only
# this session defines, such as `pst report` or a `def` made here, as an
# external program that is not there.
def session-only [task: closure]: nothing -> any {
  let parsed = (^$nu.current-exe -n -c $"ast --flatten --json ((closure-body $task) | to nuon)" | complete)
  if $parsed.exit_code != 0 { return $"a fresh nu cannot parse it: ($parsed.stderr | str trim)" }
  let tokens = ($parsed.stdout | from json)
  let unknown = ($tokens | where shape == shape_garbage | get content)
  if ($unknown | is-not-empty) { return $"it uses ($unknown | uniq | str join ', ') from this session" }
  let defined = ($tokens | where shape == shape_external | get content | uniq | where {|name|
    let found = (which $name)
    ($found | is-not-empty) and ($found | where type in [external built-in] | is-empty)
  })
  if ($defined | is-not-empty) { return $"it calls ($defined | str join ', '), which only this session defines" }
  null
}

# Rex refuses a window past 64 in one session, and every job's terminal stays
# open after it ends, so finished jobs would fill `jobs` and refuse the next
# one. Past this many windows (JOB_LOG_REX_KEEP, default 48), job-log closes
# finished job terminals, oldest first, keeping the newest finished screens
# and every running job.
const rex_jobs_keep = 48

# Close finished `job:*` terminals in the Rex session `jobs`, oldest first,
# until it holds fewer than the cap of windows. A terminal whose program
# still runs is never closed: `rex wait` answers with its exit code only once
# the program has ended.
def prune-rex-jobs []: nothing -> nothing {
  let keep = ($env.JOB_LOG_REX_KEEP? | default $rex_jobs_keep | into int)
  let blocks = (^rex block ls -s jobs --json | from json | get blocks)
  mut excess = ($blocks | get window_id | uniq | length) - $keep + 1
  if $excess <= 0 { return }
  # Block IDs are time-ordered, so sorting by ID puts the oldest first.
  for b in ($blocks | where {|b| ($b.label? | default '') starts-with 'job:' } | sort-by block_id) {
    if $excess <= 0 { break }
    let waited = (^rex wait -s jobs $b.block_id --for 200ms --json | complete)
    let ended = (try { 'exit_code' in ($waited.stdout | from json) } catch { false })
    if $ended and (^rex block close -s jobs $b.block_id | complete).exit_code == 0 {
      $excess -= 1
    }
  }
}

# job-log in a Rex terminal that runs job-runner.nu, which writes the files
# job-log writes, so the job and its record outlive this server. This waits
# until the runner has recorded itself, so a watcher started next finds the
# job's pid, topic, and terminal.
def job-log-rex [log: path, task: closure, cwd: path, memory_max: any]: nothing -> record {
  let log = ($log | path expand)
  mkdir ($log | path dirname)
  for suffix in [job.nuon done.nuon status.jsonl seen] { rm --force $"($log).($suffix)" }
  "" | save --force $log
  let source = (closure-body $task)
  let name = $"job:($log | path basename)"
  let options = {
    task: $"rex ($name): ($source)"
    label: $name
    thread: $env.T3CODE_THREAD_ID?
    memory_max: $memory_max
  } | to nuon --raw

  # One Rex session holds every job's terminal; create it, empty, if needed.
  let sessions = (^rex ls --json | from json | get sessions)
  if ($sessions | where label == jobs | is-empty) {
    { label: jobs } | to json --raw | ^rex api call session.create - | ignore
  }
  # A rerun of the same log replaces its old terminal rather than leaving two
  # with one label.
  ^rex block ls -s jobs --json | from json | get blocks | where label? == $name | each {|b| ^rex block close -s jobs $b.block_id | complete } | ignore
  prune-rex-jobs
  # The runner gets this session's PATH, so the closure finds the programs
  # it would find here, and the store events go where this session's go.
  let path = ($env.PATH | each {|dir| $dir | split row (char esep) } | flatten | str join (char esep))
  let vars = ([$"PATH=($path)"] | append (if ($env.XS_ADDR? | is-empty) { [] } else { [$"XS_ADDR=($env.XS_ADDR)"] }))
  let run = (^rex run -s jobs --label $name --keep-open --focus=false --cwd $cwd --json -- env ...$vars $nu.current-exe --no-config-file $job_runner $log $cwd $options $nu.current-exe -n -c $source | complete)
  if $run.exit_code != 0 {
    let why = ($run.stderr | str trim)
    { exit_code: 1, error: $"job-log: rex run failed: ($why)" } | save --force $"($log).done.nuon"
    error make { msg: $"job-log: rex run failed for ($name): ($why)" }
  }
  let block = ($run.stdout | from json | get block_ids | first)

  # The runner writes its record first, so a record that never appears
  # means the terminal could not run it; its screen says why.
  let record = $"($log).job.nuon"
  mut ready = false
  for _ in 1..100 {
    $ready = (try { (open $record).pid? != null } catch { false })
    if $ready { break }
    sleep 100ms
  }
  if not $ready {
    let screen = (^rex capture -s jobs -b $block --trim --unwrap | complete | get stdout | str trim)
    { exit_code: 1, error: $"job-log: the runner in ($name) did not start: ($screen)" } | save --force $"($log).done.nuon"
    error make { msg: $"job-log: the runner in ($name) wrote no ($record | path basename) in 10sec: ($screen)" }
  }
  { job: $name, log: $log, mode: rex, rex: { session: jobs, block: $block, label: $name } }
}

# The T3 Code thread whose agent runs this session, for a job's start event.
def job-thread []: nothing -> record {
  let thread = ($env.T3CODE_THREAD_ID? | default '')
  if $thread == '' { {} } else { { thread: $thread } }
}

# Announce a job event on the local cross.stream store, where `watch-job` and
# other readers follow it. The files stay the record, so a store that is down
# costs a watcher only its prompt wake-up.
def job-event [topic: string, meta: record] {
  let store = ($env.XS_ADDR? | default ($env.HOME | path join .local/share/cross.stream/store))
  try { ^xs append $store $topic --meta ($meta | to json --raw) | complete | ignore }
}
