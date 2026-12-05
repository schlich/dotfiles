# Run one command for `job-log` (nu-mcp-config.nu) as a Rex terminal's
# program, and write the files `watch-job` reads, so nothing has to stay up
# in the Nushell MCP server: a Claude Code or OpenCode restart kills the
# server and its jobs, while Rex, a systemd user service, keeps the terminal
# and this runner going.
#
# Before anything else it writes this Nushell's pid, the job's cross.stream
# topic, what it runs where since when, and the Rex terminal it runs in
# (REX_SESSION and REX_BLOCK) to `LOG.job.nuon`. Then it runs the command
# with both output streams going to the terminal and, as text, to LOG, its
# OSC 7501 reports (osc7501.nu's PST_FILE) to `LOG.status.jsonl`, and finally
# its outcome to `LOG.done.nuon`: the exit code, and for a failure the error,
# such as "exited with code 3" or "Command `nix` not found". It announces the
# job on cross.stream as `job-log` does: `<topic>.start`, each status report
# as `<topic>.status` the moment it is written, and `<topic>.done`, which
# OpenCode's job-stream plugin follows instead of polling the files.
#
#   nu --no-config-file job-runner.nu LOG CWD OPTIONS COMMAND ARGS...
#
# OPTIONS is a NUON record: `task`, what the JOB line names (default: the
# command); `label`, the terminal's Rex label; `thread`, a T3 Code thread;
# and `memory_max`, a systemd size such as 8G that caps the command's memory
# in a transient scope of its own.

def --wrapped main [
  log: path # Log file, which `job-log` has emptied
  cwd: path # Directory to run in
  options: string # NUON record: task, label, thread, memory_max
  ...argv: string # The command and its arguments
] {
  let options = ($options | from nuon)
  let topic = $"job.(random uuid)"
  # The command on one line, quoting the arguments a space would split.
  let command = ($argv | each {|arg| if $arg == '' or $arg =~ '\s' { $arg | to nuon } else { $arg } } | str join ' ')
  let task = ($options.task? | default $command | str replace --all --regex '\s+' ' ' | str trim | str substring 0..<120)
  let rex = if ($env.REX_BLOCK? | is-empty) { null } else {
    { session: $env.REX_SESSION?, block: $env.REX_BLOCK, label: $options.label? }
  }
  {
    pid: $nu.pid
    topic: $topic
    task: $task
    cwd: $cwd
    started: (date now)
    thread: $options.thread?
    rex: $rex
  } | save --force $"($log).job.nuon"
  job-event $"($topic).start" ({ log: $log, cwd: $cwd, pid: $nu.pid, rex: $rex } | merge (if $options.thread? == null { {} } else { { thread: $options.thread } }))

  # A memory cap puts the command in a scope of its own, so the kernel kills
  # it, not the terminal or the desktop, when it outgrows the cap.
  let argv = if ($options.memory_max? | is-empty) { $argv } else {
    [systemd-run --user --scope --quiet --collect $"--property=MemoryMax=($options.memory_max)" --property=MemorySwapMax=0 --] | append $argv
  }
  # pst writes each OSC 7501 report to PST_FILE (its terminal escape only
  # reaches a terminal, and the command's output here is a pipe). tail -F
  # follows that file through inotify, so each report reaches cross.stream as
  # `<topic>.status` the moment it is written, without polling.
  let status = $"($log).status.jsonl"
  touch $status
  let forward = (job spawn {
    ^tail --lines=+1 --follow=name --retry $status | lines | each {|line|
      try { job-event $"($topic).status" ($line | from json) }
    } | ignore
  })
  let outcome = try {
    cd $cwd
    # The terminal shows the output as it comes; LOG gets the same lines as
    # text, without the OSC sequences the terminal interprets.
    with-env { PST_FILE: $status } {
      ^($argv | first) ...($argv | skip 1) o+e>| tee {
        lines | each {|line| $line | str replace --all --regex '\x1b\][^\x07\x1b]*(\x07|\x1b\\)' '' } | save --append --raw $log
      } | print --raw
    }
    { exit_code: 0 }
  } catch {|err|
    # A command that never started, such as one missing from PATH, has no
    # exit code, yet failed. A signal reads as a shell reports it, 128+N.
    let code = ($err.exit_code? | default 1)
    {
      exit_code: (if $code < 0 { 128 - $code } else { $code })
      error: ($err.details?.labels?.0?.text? | default $err.msg)
    }
  }
  # Let tail pass on the last reports, then stop it before announcing done,
  # so a job's status always precedes its end on the stream.
  sleep 500ms
  try { job kill $forward }
  let outcome = if $rex == null or $outcome.exit_code == 0 { $outcome } else {
    $outcome | update error {|o| $"($o.error); screen kept: rex capture -s jobs -b ($rex.label? | default $rex.block)" }
  }
  $outcome | save --force $"($log).done.nuon"
  job-event $"($topic).done" { outcome: $outcome }
  print $"\n(if $outcome.exit_code == 0 { '✓' } else { '✗' }) exit ($outcome.exit_code)(if $outcome.error? != null { $': ($outcome.error)' }) · log ($log)"
}

# Announce a job event on the local cross.stream store, as nu-mcp-config.nu's
# `job-event` does for a job in the session.
def job-event [topic: string, meta: record] {
  let store = ($env.XS_ADDR? | default ($env.HOME | path join .local/share/cross.stream/store))
  try { ^xs append $store $topic --meta ($meta | to json --raw) | complete | ignore }
}
