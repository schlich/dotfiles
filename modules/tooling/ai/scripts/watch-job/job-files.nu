# What a background job's files say about it, shared by watch-job (the
# Monitor's line-per-event view) and ci-trace (the browser's timeline), so
# both judge a job running, finished, or lost the same way.
#
# A `job-log` job LOG writes `LOG.job.nuon` (what runs, where, its owner, its
# cross.stream topic, and its Rex terminal), `LOG.status.jsonl` (its OSC 7501
# reports), and, when it ends, `LOG.done.nuon` (its exit code and error).

# The job's owner, whose death without a result means the job was lost, its
# cross.stream topic, and what it runs: what `job-log` recorded in
# `LOG.job.nuon`.
export def job-record [log: path]: nothing -> record {
  let record = $"($log).job.nuon"
  let job = if ($record | path exists) { open $record } else { {} }
  {
    pid: $job.pid?
    topic: $job.topic?
    task: ($job.task? | default ($log | path basename))
    cwd: $job.cwd?
    started: (try { $job.started | into datetime } catch { null })
    rex: $job.rex?
  }
}

# Whether the job's owner still runs. A job in a Rex terminal asks Rex,
# whose server may see a pid this sandbox cannot, and learns how its
# runner ended when it ended without a result. Otherwise, and whenever Rex
# cannot tell, the owner's pid decides.
export def owner-state [job: record]: nothing -> record {
  if $job.rex?.block? != null and (which rex | is-not-empty) {
    let waited = (try { ^rex wait -s ($job.rex.session? | default jobs) --for 1ms --json --autostart=false $job.rex.block | complete } catch { null })
    if $waited != null {
      if ($waited.stdout | str trim | is-not-empty) {
        return { alive: false, ended: (try { $waited.stdout | from json } catch { {} }) }
      }
      if $waited.stderr =~ 'timed out' { return { alive: true } }
    }
  }
  { alive: ($job.pid == null or ($"/proc/($job.pid)" | path exists)) }
}

# The job's outcome, `{exit_code, error?}`, once it has ended; null before.
export def job-result [log: path]: nothing -> any {
  let done = $"($log).done.nuon"
  if ($done | path exists) { open $done } else { null }
}
