#!@nu@ --no-config-file
# ci-trace: serve a live trace timeline of the jobs that write OSC 7501
# status reports (`LOG.status.jsonl`): ci jobs, job-log jobs such as
# luvus-deliver and autodeliver, system-switch, and the staged switch log.

def main [
  ...roots: path         # Where to look for *.status.jsonl; defaults to ~/.local/state
  --host: string = '127.0.0.1' # Address to listen on
  --port: int = 7501     # Port to listen on
] {
  let dirs = if ($roots | is-empty) { [($env.HOME | path join .local state)] } else { $roots | path expand }
  print $"ci-trace on http://($host):($port) · ($dirs | str join ', ')"
  with-env { CI_TRACE_ROOTS: ($dirs | str join ':') } {
    exec @httpNu@ --datastar $"($host):($port)" @share@/serve.nu
  }
}
