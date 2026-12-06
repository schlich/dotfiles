# Run `job-log` in Rex against a Rex server of its own, the way an agent
# does, and check what a passing and a failing job leave behind: the log
# watch-job reads, the status records, the outcome, and the kept terminal.
# Jobs started from a separate `nu` that exits at once, as a harness restart
# kills the MCP server, must still finish their files, and watch-job must
# follow them to the end.
#
#   nu --config nu-mcp-config.nu job-log-rex.nu WATCH_JOB_SCRIPT
use std/assert

def wait-done [log: path] {
  for _ in 1..120 {
    if ($"($log).done.nuon" | path exists) { return (open $"($log).done.nuon") }
    sleep 250ms
  }
  error make { msg: $"no outcome for ($log)" }
}

# Start a job the way an agent's session does, from a Nushell that exits as
# soon as job-log returns, and return job-log's result.
def start-and-exit [log: path, closure: string, ...flags: string]: nothing -> record {
  let source = $"job-log ($log | to nuon) ($flags | str join ' ') ($closure) | to nuon"
  let run = (^$nu.current-exe --config $nu.config-path -c $source | complete)
  if $run.exit_code != 0 { error make { msg: $"starting ($log) failed: ($run.stderr)" } }
  $run.stdout | from nuon
}

def main [watch_job: path] {
  let root = (mktemp --directory --tmpdir job-log-rex.XXXXXX)
  # A private server: its socket, state, and config live under root, and it
  # stops when the test does.
  $env.REX_RUNTIME_DIR = ($root | path join run)
  $env.XDG_STATE_HOME = ($root | path join state)
  $env.XDG_CONFIG_HOME = ($root | path join config)
  $env.XS_ADDR = ($root | path join no-store)
  mkdir $env.REX_RUNTIME_DIR

  try {
    let pass = ($root | path join pass.log)
    let fail = ($root | path join fail.log)

    job-log $pass --rex { ^sh -c 'echo one; echo two' } | ignore
    let outcome = (wait-done $pass)
    assert equal $outcome.exit_code 0
    assert ('error' not-in $outcome)
    assert equal (open --raw $pass | lines) [one two]
    # The runner records its terminal, so watch-job can ask Rex about it.
    let record = (open $"($pass).job.nuon")
    assert equal $record.rex.label job:pass.log
    assert str contains $record.rex.block block:

    # OSC 7501 reports on the terminal reach Rex's record, not the log.
    job-log $fail --rex { ^sh -c 'printf "\033]7501;state=error:id=build\033\\"; echo "error: missing symbol foo"; exit 3' } | ignore
    let outcome = (wait-done $fail)
    assert equal $outcome.exit_code 3
    assert str contains $outcome.error 'rex capture -s jobs -b job:fail.log'
    assert equal (open --raw $fail | lines) ['error: missing symbol foo']

    # The failed terminal stays, with its screen and Rex's own record.
    let screen = (^rex capture -s jobs -b job:fail.log --trim | lines)
    assert ('error: missing symbol foo' in $screen)
    let records = (^rex block call -s jobs -b job:fail.log program_status | from json | get records)
    assert equal ($records | get state) [error]

    # A rerun of the same log replaces its terminal rather than adding one.
    job-log $fail --rex { ^sh -c 'exit 0' } | ignore
    assert equal (wait-done $fail).exit_code 0
    let labels = (^rex block ls -s jobs --json | from json | get blocks | get label)
    assert equal ($labels | where $it == job:fail.log | length) 1

    # A restart: the Nushell that starts each job exits at once, and each
    # job still finishes its log and outcome, which watch-job follows to the
    # end. The job outlasts its starter, so its last line comes later.
    let late = ($root | path join late.log)
    let started = (start-and-exit $late "{ ^sh -c 'echo first; sleep 2; echo last; exit 4' }")
    assert equal $started.mode rex
    let watched = (^timeout 30 nu --no-config-file $watch_job $late --interval 300ms | complete)
    assert equal $watched.exit_code 0
    let lines = ($watched.stdout | lines)
    assert str contains ($lines | first) 'JOB: rex job:late.log: '
    assert ($lines | last | str starts-with '✗ DONE exit 4 after ')
    assert equal (open --raw $late | lines) [first last]
    assert equal (open $"($late).done.nuon").exit_code 4

    # A command missing from PATH fails, with the closure's Nushell saying
    # why in the log, rather than leaving a lost job.
    let missing = ($root | path join missing.log)
    start-and-exit $missing "{ ^no-such-command-t98 --flag }" | ignore
    let outcome = (wait-done $missing)
    assert equal $outcome.exit_code 1
    assert str contains (open --raw $missing) 'no-such-command-t98'
    let watched = (^timeout 30 nu --no-config-file $watch_job $missing --interval 300ms | complete)
    assert ($watched.stdout | lines | last | str starts-with '✗ DONE exit 1 after ')

    # A runner killed before it writes a result reads as lost, with the
    # terminal to read, rather than as a job still running.
    let killed = ($root | path join killed.log)
    start-and-exit $killed "{ ^sleep 30 }" | ignore
    ^kill -9 (open $"($killed).job.nuon").pid
    let watched = (^timeout 30 nu --no-config-file $watch_job $killed --interval 300ms | complete)
    assert ($watched.stdout | lines | last | str starts-with '✗ DONE lost: runner in job:killed.log ended')

    # Finished terminals would fill the session, which Rex caps at 64
    # windows, so past the cap job-log closes the oldest finished ones and
    # keeps a job that still runs, however old.
    with-env { JOB_LOG_REX_KEEP: 4 } {
      let busy = ($root | path join busy.log)
      job-log $busy --rex { ^sleep 30 } | ignore
      for i in 1..5 {
        let done = ($root | path join $"done-($i).log")
        job-log $done --rex { ^sh -c 'exit 0' } | ignore
        wait-done $done | ignore
      }
      let labels = (^rex block ls -s jobs --json | from json | get blocks | get label)
      assert (($labels | length) <= 4) $"jobs kept ($labels | length) windows: ($labels)"
      assert ('job:busy.log' in $labels)
      assert ('job:done-5.log' in $labels)
      assert ('job:done-1.log' not-in $labels)
      ^rex block close -s jobs job:busy.log | complete | ignore
    }

    # By default a closure that stands alone runs in Rex, and one that needs
    # this session runs here, saying why.
    let auto = ($root | path join auto.log)
    assert equal (job-log $auto { ^sh -c 'exit 0' }).mode rex
    assert equal (wait-done $auto).exit_code 0
    let word = 'captured'
    let here = (job-log $auto { ^echo $word })
    assert equal $here.mode here
    assert str contains $here.note '$word'
    assert equal (wait-done $auto).exit_code 0
  } catch {|err|
    ^rex server stop | complete | ignore
    rm --recursive --force $root
    error make { msg: $"($err.msg): ($err.debug? | default '')" }
  }
  ^rex server stop | complete | ignore
  rm --recursive --force $root
  print 'job-log --rex: ok'
}
