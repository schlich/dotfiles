#!/usr/bin/env nu
# The IWE project graph's gate (docs/project/AGENTS.md, "Validate & commit").
# The graph passes when:
#
# - `iwe normalize` is a no-op: the graph is in the form the CLI writes;
# - `iwe schema validate` passes: every frontmatter shape and the OKF rules;
# - no link is broken;
# - every document under a hub's directory (`data/<hub>/<slug>`) is included
#   by a hub. Inclusion links stacked on consecutive lines read as one
#   paragraph, not inclusions, so a hub can look complete and hold nothing:
#   data/plans and data/bugs listed 15 documents and included none until
#   this check.
#
# By default it works on a scratch copy and changes nothing, so the flake
# check can run it on the read-only source. `--fix` normalizes the graph in
# place first, as prek's hook does, and then checks the rest.

def fail [message: string] {
  print --stderr $"iwe-graph-check: ($message)"
  exit 1
}

def --wrapped iwe-run [what: string, ...args: string] {
  let result = (^iwe ...$args | complete)
  if $result.exit_code != 0 {
    print --stderr $result.stdout $result.stderr
    fail $"`iwe ($args | str join ' ')` failed: ($what)"
  }
  $result.stdout
}

# The graph's Markdown, by path: what normalize may rewrite. IWE's caches
# beside it (.iwe/*.db, snapshots) change on every run.
def markdown [dir: path] {
  cd $dir
  glob **/*.md --exclude [.claude/**] | each {|file| {path: ($file | path relative-to $dir), text: (open --raw $file)} }
}

def main [
  root: path # the graph's root, docs/project
  --fix # normalize in place instead of failing on drift
] {
  let root = ($root | path expand)
  if not ($root | path join .iwe config.toml | path exists) {
    fail $"no IWE workspace at ($root)"
  }

  let graph = if $fix {
    $root
  } else {
    let scratch = (mktemp --directory --tmpdir iwe-graph-check.XXXXXX)
    ^cp -r $root $"($scratch)/graph"
    ^chmod -R u+w $scratch
    $"($scratch)/graph"
  }
  let before = (markdown $graph)
  cd $graph

  iwe-run "normalize" normalize | ignore
  if not $fix {
    let drift = (
      markdown $graph
      | join --outer $before path --suffix _before
      | where {|file| $file.text != $file.text_before }
      | get path
    )
    if ($drift | is-not-empty) {
      for file in $drift {
        print --stderr (^diff -u ($root | path join $file) ($graph | path join $file) | complete | get stdout)
      }
      fail $"`iwe normalize` rewrites ($drift | str join ', '); run `nu tools/iwe-graph-check.nu docs/project --fix` and commit the result"
    }
  }

  iwe-run "a document breaks its schema" schema validate | ignore

  let stats = (iwe-run "stats" stats -f json | from json)
  if $stats.brokenLinkCount > 0 {
    fail $"broken links: ($stats.brokenLinks | to nuon)"
  }

  let unlisted = (
    iwe-run "stats" stats -f csv
    | from csv
    | where key =~ '^data/[^/]+/' and includedByCount == 0
    | get key
  )
  if ($unlisted | is-not-empty) {
    fail $"no hub includes ($unlisted | str join ', '); give each its own line, with a blank line between inclusion links"
  }

  print $"iwe-graph-check: ($stats.totalDocuments) documents, ($stats.inclusionEdges) inclusions, clean"
}
