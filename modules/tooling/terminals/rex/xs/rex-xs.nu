# rex-xs: Rex block events on cross.stream, so whoever started a Rex block
# hears when its command ends without asking Rex again and again.
#
# It follows `rex events --all --json` for this machine's server and, for each
# terminal whose child process exits, appends `rex.block.exited` to the local
# cross.stream store:
#
#   { session_id, session, block_id, label, exit_code, error? }
#
# `session` and `label` are what `rex ls` and `rex block ls` call them. A
# block's creation event carries only its ID, so the label is looked up once
# when the block appears, and again at its exit if it had none yet (`rex run
# --label` names a block just after creating it). A block that closes with its
# child, as one without --keep-open does, is gone before its exit could be
# looked up; its label then is null.
#
#   rex-xs run                    follow Rex until its server goes away
#   rex-xs translate EVENTS       read event lines from a file, print what run
#                                 would append (for the tests); REX_XS_BLOCKS
#                                 names a JSON file of {session_id: [block]}
#                                 to use instead of asking Rex

const REX = '@rex@'
const XS = '@xs@'

def tool [fixed: string, name: string] {
  if ($fixed | str starts-with '@') { $name } else { $fixed }
}

def store [] {
  $env.XS_ADDR? | default ($env.HOME | path join .local/share/cross.stream/store)
}

# A session's blocks as `rex block ls` lists them, each with its label.
def blocks-of [session_id: string] {
  if ($env.REX_XS_BLOCKS? | is-not-empty) {
    return (open $env.REX_XS_BLOCKS | get -o $session_id | default [])
  }
  let r = (^(tool $REX rex) block ls -s $session_id --json | complete)
  if $r.exit_code != 0 { return [] }
  try { $r.stdout | from json | get -o blocks | default [] } catch { [] }
}

def session-label [session_id: string] {
  if ($env.REX_XS_BLOCKS? | is-not-empty) { return null }
  let r = (^(tool $REX rex) ls --json | complete)
  if $r.exit_code != 0 { return null }
  try {
    $r.stdout | from json | get sessions | where {|s| ($s.session_id? | default $s.id?) == $session_id } | get -o 0.label
  } catch { null }
}

def lookup [session_id: string, block_id: string] {
  blocks-of $session_id | where block_id == $block_id | get -o 0.label
}

# One Rex event line: the cache of what is known of each block, updated, and
# the frames to append, as { cache, out: [{ topic, meta }] }.
def step [cache: record, line: string] {
  let event = (try { $line | from json } catch { null })
  if ($event | describe) !~ '^record' or $event.type? != session_event { return { cache: $cache, out: [] } }
  let session_id = $event.payload.session_id
  let inner = $event.payload.event
  let block_id = ($inner.payload?.block_id? | default '')
  match $inner.type {
    block_created => {
      let known = { session_id: $session_id, label: (lookup $session_id $block_id) }
      { cache: ($cache | upsert $block_id $known), out: [] }
    }
    block_event => {
      if $inner.payload.name? != child_exited { return { cache: $cache, out: [] } }
      let known = ($cache | get -o $block_id | default { session_id: $session_id, label: null })
      let label = ($known.label | default (lookup $session_id $block_id))
      let result = ($inner.payload.payload? | default {})
      let meta = {
        session_id: $session_id
        session: (session-label $session_id)
        block_id: $block_id
        label: $label
        exit_code: ($result.exit_code? | default null)
      } | merge (if ($result.error? | is-empty) { {} } else { { error: $result.error } })
      { cache: ($cache | reject -o $block_id), out: [{ topic: 'rex.block.exited', meta: $meta }] }
    }
    _ => { cache: $cache, out: [] }
  }
}

def "main translate" [
  events: path # Rex event lines, as `rex events --all --json` writes them
] {
  open --raw $events | lines | reduce --fold { cache: {}, out: [] } {|line, acc|
    let next = (step $acc.cache $line)
    { cache: $next.cache, out: ($acc.out | append $next.out) }
  } | get out | to json
}

def "main run" [] {
  let xs = (tool $XS xs)
  let addr = (store)
  ^(tool $REX rex) events --all --json | lines | reduce --fold {} {|line, cache|
    let next = (step $cache $line)
    for frame in $next.out {
      try { ^$xs append $addr $frame.topic --meta ($frame.meta | to json --raw) | complete | ignore }
    }
    $next.cache
  } | ignore
}

def main [] {
  print 'usage: rex-xs run | translate'
}
