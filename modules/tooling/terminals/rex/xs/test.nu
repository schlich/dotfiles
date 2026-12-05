# rex-xs's translation of Rex events into cross.stream frames, on recorded
# event shapes, with REX_XS_BLOCKS standing in for `rex block ls`:
#   nu --no-config-file test.nu rex-xs.nu

def expect [name: string, actual: any, expected: any] {
  if $actual == $expected {
    print $"ok   ($name)"
    []
  } else {
    print $"FAIL ($name)\n     got      ($actual | to nuon)\n     expected ($expected | to nuon)"
    [$name]
  }
}

def main [script: path] {
  let script = ($script | path expand)
  let tmp = (mktemp --directory)
  let session = 'session:01'
  let event = {|inner| { type: session_event, payload: { session_id: $session, event: $inner } } | to json --raw }
  let created = {|block| do $event { type: block_created, payload: { block_id: $block } } }
  let exited = {|block, payload| do $event { type: block_event, payload: { block_id: $block, creator_name: terminal, name: child_exited, payload: $payload } } }
  let blocks = ($tmp | path join blocks.json)
  { $session: [{ block_id: 'block:a', label: 'job:build.log' } { block_id: 'block:b', label: null }] } | to json | save $blocks

  let translate = {|lines: list|
    let events = ($tmp | path join events.jsonl)
    $lines | str join "\n" | save --force $events
    let r = (with-env { REX_XS_BLOCKS: $blocks } { ^$nu.current-exe --no-config-file $script translate $events | complete })
    if $r.exit_code == 0 { $r.stdout | from json } else { $r.stderr }
  }

  mut failures = []
  let one = (do $translate [
    (do $created 'block:a')
    (do $event { type: block_event, payload: { block_id: 'block:a', name: process_changed, payload: {} } })
    (do $exited 'block:a' { exit_code: 3, error: 'exit status 3' })
  ])
  $failures = ($failures | append (expect 'an exit becomes rex.block.exited with its label and code' $one [
    { topic: 'rex.block.exited', meta: { session_id: $session, session: null, block_id: 'block:a', label: 'job:build.log', exit_code: 3, error: 'exit status 3' } }
  ]))

  let quiet = (do $translate [
    '{"type":"client_joined","payload":{}}'
    'not json'
    (do $created 'block:b')
  ])
  $failures = ($failures | append (expect 'other events and bad lines append nothing' $quiet []))

  let late = (do $translate [(do $exited 'block:a' { exit_code: 0 })])
  $failures = ($failures | append (expect 'an exit without a creation event still finds the label' ($late | get 0.meta | select label exit_code) { label: 'job:build.log', exit_code: 0 }))

  let gone = (do $translate [(do $exited 'block:z' { exit_code: 0 })])
  $failures = ($failures | append (expect 'a block already gone has no label' ($gone | get 0.meta.label) null))

  rm --recursive $tmp
  if ($failures | is-not-empty) {
    error make --unspanned { msg: $"($failures | length) rex-xs checks failed: ($failures | str join ', ')" }
  }
  print 'All rex-xs checks passed.'
}
