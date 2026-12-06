# Deliver a jj change and the stack beneath it (--rev) to main: rebased onto
# trunk() when it does not contain it yet, pushed as gate/ID for the gate to
# judge, and that ref and the change's push-* bookmark deleted once main
# holds it. The spindle's gate runs only on gate/* refs, which nothing but a
# delivery pushes, so a review push or an abandoned bookmark never takes the
# spindle's one slot. First it works out how risky
# the delivery is from which hosts each changed file reaches and which paths
# it changes. A high-risk delivery never waits for a person: its verdict
# names the mitigations that must pass instead, and a failed mitigation fails
# the delivery like a failed check. Those that judge the commit run before
# anything is pushed; canary-first runs once main has moved, so the
# delivering agent switches no other host until the canary has deployed the
# commit. Then it pushes the branch to the Tangled knot, waits for the
# spindle's gate workflow to pass on that commit, and moves main to it with a
# fast-forward push, then mirrors main to GitHub, which gates nothing and
# only mirrors main. Tangled has no branch protection, so this is what guards
# main: nothing else pushes it, and the push names the commit the gate
# passed. Last, once main has moved, it
# prunes what main now holds: delivered branches, their worktrees, and the
# leases finished tasks still hold. It works from the main checkout, which
# pruning never removes. It waits for homelab to build, so agents run it as a
# `job-log` job.

# vcs.nix replaces this with a store path. Tests replace it with
# LUVUS_DELIVER_DEN, a JSON file of what den-reach.nix returns.
const default_reach = "@reach@"

# Where the gate runs and how the repository is named there, from
# hosts/homelab/tangled.nix; vcs.nix replaces these too. Tests replace the
# spindle's answer with LUVUS_DELIVER_PIPELINES, a JSON file of the
# pipelines it reports for the delivered commit.
const spindle = "@spindle@"
const repo_did = "@repo_did@"
const repo_web = "@repo_web@"
const gate_workflow = "@gate@"

# The gate workflow's name; tests name theirs with LUVUS_DELIVER_GATE.
def gate-name [] { $env.LUVUS_DELIVER_GATE? | default $gate_workflow }

# The host that runs the delivery queue (autodeliver), which vcs.nix names.
# `luvus-deliver --rev` asks it over ssh, or runs `autodeliver` itself on
# that host; LUVUS_DELIVER_QUEUE=local makes the tests do the same.
const queue_host = "@queue@"

# vcs.nix replaces this with honeycomb's store path; unreplaced, as in the
# tests, `honeycomb` comes from PATH.
const default_honeycomb = "@honeycomb@"

# vcs.nix replaces this with the wrapped jj, whose configuration carries
# this repository's trunk() and push bookmark; unreplaced, `jj` from PATH.
const default_jj = "@jj@"
def jj-exe [] { if ($default_jj | str starts-with "@") { "jj" } else { $default_jj } }

# Changed paths that carry a mitigation whatever hosts they reach: secrets
# and the keys they are encrypted to, host-local hardware, storage, and boot
# files, what gates main, and this classifier with the Den reach it reads.
# A change under hosts/NAME/ also checks that NAME's boot menu keeps earlier
# generations (boot-rollback).
const guarded_paths = [
  { pattern: '^secrets/', mitigation: secret-recipients }
  { pattern: '^hosts/login-keys\.nix$', mitigation: secret-recipients }
  { pattern: '^hosts/', mitigation: canary-first }
  { pattern: '^\.tangled/workflows/', mitigation: gate-guarantees }
  { pattern: '^tools/luvus-deliver\.nu$', mitigation: classifier-stricter }
  { pattern: '^tools/den-reach\.nix$', mitigation: classifier-stricter }
]

# The mitigations this classifier knows, in the order they run.
const known_mitigations = [classifier-stricter secret-recipients gate-guarantees boot-rollback canary-first]

# A boot menu shorter than this leaves too little to roll back to.
const min_boot_generations = 3

# The files a delivery changes, with their line counts; a binary file has
# none.
def changed-files [root: string, base: string, head: string] {
  let counts = (^git -C $root diff --numstat --no-renames $base $head | lines | parse "{added}\t{removed}\t{path}")
  let count = {|value| if $value == null or $value == "-" { null } else { $value | into int } }
  ^git -C $root diff --name-status --no-renames $base $head | lines | parse "{status}\t{path}" | each {|row|
    let counted = ($counts | where path == $row.path | get -o 0)
    {
      path: $row.path
      status: (match $row.status { "A" => "added", "D" => "deleted", "M" => "modified", _ => "changed" })
      added: (do $count $counted.added?)
      removed: (do $count $counted.removed?)
    }
  }
}

# A path that a Nix file names relative to itself, from the repository's
# root: "" for the root itself, null outside the repository.
def resolve [file: string, ref: string] {
  let joined = ("/r" | path join ($file | path dirname) $ref | path expand --no-symlink)
  if $joined == "/r" { "" } else if ($joined | str starts-with "/r/") { $joined | str substring 3.. } else { null }
}

# Every repository path a Nix file names at `rev`: the modules each aspect
# and module imports, and the files they read. A reference to the root
# itself, as checks and secret paths make, reads nothing in particular.
def references [root: string, rev: string] {
  ^git -C $root grep -n -I -o -E '\.{1,2}/[A-Za-z0-9_./-]*' $rev -- '*.nix'
  | lines
  | parse --regex '^[^:]+:(?<file>[^:]+):(?<line>\d+):(?<ref>.*)$'
  | each {|row| { file: $row.file, line: ($row.line | into int), target: (resolve $row.file $row.ref) } }
  | where {|row| $row.target != null and $row.target != "" }
}

# Where each Den aspect is defined at `rev`: the lines that assign
# `den.aspects.NAME`, not those that only include it.
def aspect-definitions [root: string, rev: string] {
  ^git -C $root grep -n -E '^\s*den\.aspects\.[A-Za-z0-9_-]+(\.[A-Za-z0-9_.-]+)?\s*=' $rev -- 'den/aspects'
  | lines
  | parse --regex '^[^:]+:(?<file>[^:]+):(?<line>\d+):\s*den\.aspects\.(?<name>[A-Za-z0-9_-]+)'
  | update line { into int }
}

# The aspects a line of an aspect file belongs to: the definition above it,
# or every aspect the file defines when none is.
def aspects-at [file: string, line: int, definitions: list] {
  let own = ($definitions | where {|row| $row.file == $file })
  let above = ($own | where {|row| $row.line <= $line })
  if ($above | is-empty) { $own | get name } else { [($above | sort-by line | last | get name)] }
}

# What reads `path`, directly or through the files that import it: the Den
# aspects, whether Den's host composition does, and whether only the
# flake's own outputs, such as its checks, do.
def reach [path: string, refs: list, definitions: list] {
  if ($path | str starts-with "den/aspects/") {
    return { aspects: ($definitions | where {|row| $row.file == $path } | get name | uniq), composition: false, flake: false }
  }
  if ($path | str starts-with "den/") {
    return { aspects: [], composition: true, flake: false }
  }
  mut frontier = [$path]
  mut seen = [$path]
  mut aspects = []
  mut composition = false
  mut flake = ($path == "flake.nix")
  while ($frontier | is-not-empty) {
    let current = ($frontier | first)
    $frontier = ($frontier | skip 1)
    let readers = ($refs | where {|ref|
      $ref.file != $current and ($ref.target == $current or ($current | str starts-with $"($ref.target)/"))
    })
    for ref in $readers {
      if ($ref.file | str starts-with "den/aspects/") {
        $aspects = ($aspects | append (aspects-at $ref.file $ref.line $definitions))
      } else if ($ref.file | str starts-with "den/") {
        $composition = true
      } else if $ref.file == "flake.nix" {
        $flake = true
      } else if $ref.file not-in $seen {
        $seen = ($seen | append $ref.file)
        $frontier = ($frontier | append $ref.file)
      }
    }
  }
  { aspects: ($aspects | uniq | sort), composition: $composition, flake: $flake }
}

# Whether a Nix file changed only in its comments and layout: both versions
# parse to the same expression. One that cannot be parsed counts as changed.
def layout-only [root: string, base: string, head: string, path: string] {
  if not ($path | str ends-with ".nix") { return false }
  let parse = {|rev|
    let source = (^git -C $root show $"($rev):($path)" | complete)
    let parsed = if $source.exit_code == 0 {
      ^nix-instantiate --parse --store dummy:// -E $source.stdout | complete
    } else { { exit_code: 1 } }
    if $parsed.exit_code == 0 { $parsed.stdout } else { null }
  }
  let before = (do $parse $base)
  $before != null and $before == (do $parse $head)
}

def lock-at [root: string, rev: string] {
  let shown = (^git -C $root show $"($rev):flake.lock" | complete)
  if $shown.exit_code == 0 { $shown.stdout | from json } else { { nodes: {} } }
}

# What a lock's node `node` pins: its own locked source and those of
# everything it depends on, by content, so that a lock whose nodes were only
# renumbered pins the same.
def pinned [nodes: record, node: string] {
  mut pending = [$node]
  mut seen = []
  while ($pending | is-not-empty) {
    let next = ($pending | first)
    $pending = ($pending | skip 1)
    if $next not-in $seen {
      $seen = ($seen | append $next)
      # A list is a `follows` path, which names an input another node owns.
      $pending = ($pending | append ($nodes | get -o $next | get -o inputs | default {} | values | where {|v| ($v | describe) == "string" }))
    }
  }
  $seen | each {|name| $nodes | get -o $name | get -o locked | to json --raw } | uniq | sort
}

# A lock's inputs by the names modules use: the root's own, and those of the
# group flakes under lib/inputs, which are relative path inputs. A value that
# is not a string is a `follows` path.
def leaf-inputs [nodes: record, node: string = "root"] {
  $nodes | get -o $node | get -o inputs | default {} | transpose name node | reduce --fold {} {|row, all|
    let target = if ($row.node | describe) == "string" { $nodes | get -o $row.node } else { null }
    if $target != null and ($target | get -o locked.type) == "path" and ($target | get -o parent) != null {
      $all | merge (leaf-inputs $nodes $row.node)
    } else {
      $all | insert $row.name $row.node
    }
  }
}

# The flake inputs a delivery updates, by the names modules use: those it
# adds, and those whose locked source, or that of anything they depend on,
# changed.
def updated-inputs [root: string, base: string, head: string] {
  let before = (lock-at $root $base).nodes
  let after = (lock-at $root $head).nodes
  let old_roots = (leaf-inputs $before)
  leaf-inputs $after | transpose name node | where {|row|
    let old = ($old_roots | get -o $row.name)
    ($row.node | describe) == "string" and (
      ($old | describe) != "string" or (pinned $after $row.node) != (pinned $before $old)
    )
  } | get name
}

# The files at `rev` that use flake input `name`.
def input-readers [root: string, rev: string, name: string] {
  let found = (^git -C $root grep -l -E $"inputs\\.\"?($name)\"?\([^A-Za-z0-9_-]|$\)" $rev -- '*.nix' | complete)
  $found.stdout | lines | each { str replace --regex '^[^:]+:' '' }
}

# What reads the inputs a flake.lock change updates, from the files that
# use them.
def lock-reach [readers: list, refs: list, definitions: list] {
  let found = ($readers | each {|file| reach $file $refs $definitions })
  {
    aspects: ($found | get aspects | flatten | uniq | sort)
    composition: ($found | any {|f| $f.composition })
    flake: ($found | any {|f| $f.flake })
  }
}

# `nix eval` by the real Nix. On a workstation `nix` is iets's classic
# front, which evaluates `--expr` itself, and its fetchTarball cannot unpack
# the zip archive Den fetches nix-effects from (den/nix/lib/fx.nix), so the
# hosts' closures failed to evaluate at every revision of main (2026-12-05).
# IETS_NIX_FALLBACK=always hands iets's every call to the Nix underneath,
# the Nix the gate and system-switch evaluate with; a plain Nix
# ignores it.
def --wrapped nix-eval [...args: string] {
  with-env { IETS_NIX_FALLBACK: always } { ^nix eval ...$args | complete }
}

# Which Den aspects each host's system and each home includes, from
# den-reach.nix evaluated at `rev`.
def den-reach [root: string, rev: string] {
  if ($env.LUVUS_DELIVER_DEN? | is-not-empty) {
    return (open $env.LUVUS_DELIVER_DEN)
  }
  let reach_file = ($env.LUVUS_DELIVER_REACH? | default $default_reach)
  let result = (nix-eval --json $"git+file://($root)?rev=($rev)#den" --apply (open --raw $reach_file))
  if $result.exit_code != 0 {
    let detail = ($result.stderr | lines | where {|line| $line =~ 'error' } | get -o 0 | default ($result.stderr | str trim))
    error make { msg: $"evaluating Den at ($rev | str substring 0..11) failed: ($detail)" }
  }
  $result.stdout | from json
}

# The hosts whose system, and the homes, that include any aspect `found`
# names; Den's host composition reaches all of them.
def hosts-of [found: record, den: record] {
  let including = {|table| $table | transpose name aspects | where {|row|
    $found.composition or ($row.aspects | any {|aspect| $aspect in $found.aspects })
  } | get name }
  { systems: (do $including $den.systems), homes: (do $including $den.homes) }
}

const risk_levels = [low medium high critical]

# The highest risk den/model/policy.nix assigns an aspect a file reaches, or null;
# Den's host composition reaches every aspect.
def policy-risk [found: record, risks: record] {
  let named = if $found.composition { $risks | values } else { $found.aspects | each {|aspect| $risks | get -o $aspect } }
  let ranks = ($named | where {|risk| $risk in $risk_levels } | each {|risk| $risk_levels | enumerate | where item == $risk | get 0.index })
  if ($ranks | is-empty) { null } else { $risk_levels | get ($ranks | math max) }
}

# One entry per mitigation, with every reason that asked for it and the
# hosts it concerns.
def gather [found: list] {
  $known_mitigations | each {|id|
    let asked = ($found | where id == $id)
    if ($asked | is-empty) { null } else {
      { id: $id, why: ($asked | get why | uniq), hosts: ($asked | get hosts | flatten | uniq | sort) }
    }
  } | compact
}

# How risky delivering `head` onto `base` is, why, and what mitigates it. A
# delivery is high risk when it changes a guarded path, when it reaches
# several deployed hosts through configuration den/model/policy.nix rates
# high or critical, and when which hosts it reaches cannot be worked out;
# each of those names the mitigations that must pass. It is low when no
# host runs anything it changes, and medium otherwise.
def classify [root: string, base: string, head: string] {
  let files = (changed-files $root $base $head)
  let refs = (references $root $head)
  let definitions = (aspect-definitions $root $head)
  let inputs = if ($files | any {|file| $file.path == "flake.lock" }) { updated-inputs $root $base $head } else { [] }
  let den = (try { { reach: (den-reach $root $head) } } catch {|err| { error: $err.msg } })
  let files = ($files | each {|file|
    let layout_only = ($file.status == "modified" and (layout-only $root $base $head $file.path))
    let found = if $file.status == "deleted" or $layout_only {
      # A deleted file's importers changed as well and reach the same hosts;
      # a comment or layout edit changes what no host runs.
      { aspects: [], composition: false, flake: false }
    } else if $file.path == "flake.lock" {
      let readers = ($inputs | each {|name| input-readers $root $head $name } | flatten | uniq)
      lock-reach $readers $refs $definitions
    } else {
      reach $file.path $refs $definitions
    }
    let hosts = if $den.reach? != null { hosts-of $found $den.reach } else { { systems: [], homes: [] } }
    let policy = if $den.reach? != null { policy-risk $found ($den.reach.risks? | default {}) } else { null }
    $file | merge { layout_only: $layout_only, aspects: $found.aspects, policy_risk: $policy } | merge $hosts
  })
  let deployed = ($den.reach?.deployed? | default [])
  let hosts = ($files | each {|file| $file.systems ++ ($file.homes | each { split row "@" | last }) } | flatten | uniq | where {|host| $host in $deployed } | sort)

  let known_hosts = if $den.reach? != null { $den.reach.systems | columns } else { [] }

  let found = (
    []
    # Den could not say what it reaches, so it may reach every host: the
    # canary deploys it before any other host does.
    | append (if $den.error? != null { [{ id: canary-first, why: $"which hosts it reaches is unknown: ($den.error)", hosts: [] }] } else { [] })
    # Several hosts count through configuration den/model/policy.nix rates
    # high or critical, such as deployment or servers.
    | append ($files | where {|file|
      $file.policy_risk in [high critical] and (($file.systems ++ ($file.homes | each { split row "@" | last })) | uniq | where {|host| $host in $deployed } | length) >= 2
    } | each {|file| { id: canary-first, why: $"($file.path) reaches several hosts through ($file.policy_risk)-risk configuration", hosts: [] } })
    | append ($files | each {|file|
      $guarded_paths | where {|guard| $file.path =~ $guard.pattern } | each {|guard| { id: $guard.mitigation, why: $"($file.path) is guarded", hosts: [] } }
    } | flatten)
    | append ($files | each {|file|
      let host = ($file.path | parse --regex '^hosts/(?<host>[^/]+)/' | get -o 0.host)
      if $host != null and $host in $known_hosts { [{ id: boot-rollback, why: $"($file.path) is ($host)'s own configuration", hosts: [$host] }] } else { [] }
    } | flatten)
  )
  let mitigations = (gather $found)
  let reaches_hosts = ($files | any {|file| ($file.systems | is-not-empty) or ($file.homes | is-not-empty) })
  {
    base: $base
    head: $head
    risk: (if ($mitigations | is-not-empty) { "high" } else if not $reaches_hosts { "low" } else { "medium" })
    reasons: ($mitigations | get -o why | default [] | flatten | uniq)
    mitigations: $mitigations
    hosts: $hosts
    inputs: $inputs
    canaries: ($den.reach?.canaries? | default {})
    deployed: $deployed
    destinations: ($den.reach?.destinations? | default {})
    files: ($files | select path status layout_only systems homes aspects policy_risk)
  }
}

def summary [verdict: record] {
  let short = ($verdict.head | str substring 0..11)
  let reach = if ($verdict.hosts | is-empty) { "no deployed host" } else { $verdict.hosts | str join ", " }
  let why = ($verdict.reasons | each {|reason| $"\n  - ($reason)" } | str join "")
  let plan = if ($verdict.mitigations | is-empty) { "" } else {
    $"\nMitigations: ($verdict.mitigations | get id | str join ', ')"
  }
  $"Risk of delivering ($short): ($verdict.risk); it reaches ($reach).($why)($plan)"
}

# The files of `paths` at `rev`, in a new temporary directory.
def extract [root: string, rev: string, paths: list<string>] {
  let dir = (mktemp --directory)
  let present = ($paths | where {|path| (^git -C $root cat-file -e $"($rev):($path)" | complete).exit_code == 0 })
  if ($present | is-not-empty) {
    ^git -C $root archive --format=tar $rev ...$present | ^tar -x -C $dir
  }
  $dir
}

# The recipient stanzas of an age file's header: `-> TYPE ARGS...` lines
# before the `---` MAC line. An armored file is read as its decoded body.
def age-stanzas [file: path] {
  let raw = (open --raw $file | into binary)
  let end = ($raw | bytes index-of 0x[0a 2d 2d 2d 20])
  if $end < 0 { return null }
  $raw | bytes at 0..<$end | decode utf-8 | lines | where {|line| $line starts-with "-> " } | each {|line| $line | str substring 3.. | split row " " }
}

# The tag age writes in an ssh-ed25519 or ssh-rsa stanza: the first four
# bytes of the SHA-256 of the key's wire encoding, in unpadded base64.
def ssh-tag [key: string] {
  $key | split row " " | get 1 | decode base64 | hash sha256 --binary | bytes at 0..3 | encode base64 | str trim --right --char "="
}

# secret-recipients: every age file under secrets/ at `head` is declared in
# secrets/secrets.nix and encrypted to exactly the keys it declares, read
# from each file's header without decrypting it. A forgotten rekey, a key
# dropped from a file, or a file nobody declared fails it.
def check-secrets [root: string, head: string] {
  let dir = (extract $root $head [secrets hosts])
  let declared = (^nix-instantiate --eval --strict --json --store dummy:// ($dir | path join secrets secrets.nix) | complete)
  let problems = if $declared.exit_code != 0 {
    [$"secrets/secrets.nix does not evaluate: ($declared.stderr | lines | where {|line| $line =~ 'error' } | get -o 0 | default ($declared.stderr | str trim))"]
  } else {
    let declared = ($declared.stdout | from json)
    ^git -C $root ls-tree -r --name-only $head secrets | lines | where {|path| $path ends-with ".age" } | each {|path|
      let name = ($path | str substring 8..)
      let keys = ($declared | get -o $name | get -o publicKeys)
      let stanzas = (age-stanzas ($dir | path join $path))
      if $keys == null {
        [$"($path) is not declared in secrets/secrets.nix"]
      } else if $stanzas == null {
        [$"($path) has no age header"]
      } else {
        let want = ($keys | each {|key| if ($key | str starts-with "age1") { "X25519" } else { $"($key | split row ' ' | first) (ssh-tag $key)" } } | sort)
        # age adds a grease stanza of a made-up type to every header.
        let have = ($stanzas | where {|s| ($s | first) in [X25519 ssh-ed25519 ssh-rsa] } | each {|s| if ($s | first) == "X25519" { "X25519" } else { $"($s | first) ($s | get 1)" } } | sort)
        if $want == $have { [] } else { [$"($path) is encrypted to ($have | str join ', '), but secrets.nix declares ($want | str join ', '); rekey it with agenix"] }
      }
    } | flatten
  }
  rm --recursive --force $dir
  $problems
}

# The branches a delivery pushes for the gate to judge, which the gate must
# run on: gate/ID, which only a delivery pushes (gate-ref). Each is checked
# as `example`, a branch name the gate must match, and named as `name`.
const gated_branches = [
  { name: "gate/*", example: "gate/zzzzzzzzzzzz" }
]

# The ref a delivery pushes the change's commit to for the gate, named after
# the change.
def gate-ref [change: string] { $"gate/($change | str substring 0..11)" }

# A spindle branch glob as a regex: `**` matches anything, `*` anything but
# `/`.
def glob-regex [glob: string] {
  let escaped = ($glob | str replace --all --regex '([.+?^${}()|\[\]\\])' '\$1')
  '^' + ($escaped | str replace --all '**' "\u{0}" | str replace --all '*' '[^/]*' | str replace --all "\u{0}" '.*') + '$'
}

def as-list [value] {
  if $value == null { [] } else if ($value | describe) =~ '^(list|table)' { $value } else { [$value] }
}

# The workflows in .tangled/workflows, by name, from `files` (each a record
# of its file name and text): a file is one workflow named after it, or
# several under a top-level `workflows` key. The first file in name order
# keeps a name, as the spindle does.
def workflows-in [files: list] {
  $files | sort-by name | each {|file|
    let parsed = (try { $file.text | from yaml } catch { null })
    if $parsed == null {
      [{ name: ($file.name | path parse | get stem), file: $file.name, error: "is not YAML" }]
    } else if ($parsed | describe | str starts-with "record") and ($parsed.workflows? != null) {
      $parsed.workflows | transpose name spec | each {|w| { name: $w.name, file: $file.name, spec: $w.spec } }
    } else {
      [{ name: ($file.name | path parse | get stem), file: $file.name, spec: $parsed }]
    }
  } | flatten | uniq-by name
}

# Whether a workflow `spec` runs on every push of `branch` (a `paths` filter
# could skip a push).
def runs-on-push [spec: record, branch: string] {
  let when = (as-list $spec.when?)
  ($when | is-empty) or ($when | any {|c|
    ("push" in (as-list $c.event?)) and ($c.paths? == null) and ((as-list $c.branch?) | any {|glob| $branch =~ (glob-regex $glob) })
  })
}

# Whether the gate among the workflows at `head` runs on pushes of `branch`.
def gate-runs-on [root: string, head: string, branch: string] {
  let names = (^git -C $root ls-tree --name-only $head .tangled/workflows/ | lines | where {|f| $f =~ '\.ya?ml$' })
  let gate = (workflows-in ($names | each {|path| { name: ($path | path basename), text: (^git -C $root show $"($head):($path)") } }) | where name == (gate-name) | get -o 0)
  $gate != null and $gate.error? == null and (runs-on-push $gate.spec $branch)
}

# What is wrong with the gate among `files`, for luvus-deliver to rely on it:
# it exists, names an engine, runs on every push of each gated branch (a
# `paths` filter could skip a push), and builds gateChecks.
def gate-problems [files: list] {
  let found = (workflows-in $files | where name == (gate-name))
  if ($found | is-empty) { return [$"no workflow is named (gate-name)"] }
  let gate = ($found | first)
  if $gate.error? != null { return [$"($gate.file) ($gate.error)"] }
  let spec = $gate.spec
  let skipped = ($gated_branches | where {|branch| not (runs-on-push $spec $branch.example) } | get name)
  let builds = (as-list $spec.steps?) | any {|step| ($step.command? | default "") =~ 'gateChecks' }
  [
    (if ($spec.engine? | is-empty) { "it names no engine, so the spindle fails it" })
    ...($skipped | each {|branch| $"it no longer runs on every push of ($branch)" })
    (if not $builds { "none of its steps builds gateChecks" })
  ] | compact | each {|problem| $"($gate.file): ($problem)" }
}

# gate-guarantees: the gate at `head` still does what this relies on before
# moving main.
def check-gate [root: string, head: string] {
  let names = (^git -C $root ls-tree --name-only $head .tangled/workflows/ | lines | where {|f| $f =~ '\.ya?ml$' })
  gate-problems ($names | each {|path| { name: ($path | path basename), text: (^git -C $root show $"($head):($path)") } })
}

# The spindle's pipelines for `sha`, newest last.
def pipelines-for [sha: string] {
  if ($env.LUVUS_DELIVER_PIPELINES? | is-not-empty) {
    return (open $env.LUVUS_DELIVER_PIPELINES)
  }
  http get --max-time 30sec $"($spindle)/xrpc/org.tangled.ci.queryPipelines?repo=($repo_did)&commits=($sha)&limit=50"
  | get pipelines
  | sort-by -c {|a, b| ($a.createdAt? | default "") < ($b.createdAt? | default "") }
}

# Strip a trailing .yml/.yaml extension so a spindle workflow reported by
# filename ("gate.yml") matches `gateWorkflow = "gate"`.
def workflow-stem [name: string] {
  $name | str replace -r '\.ya?ml$' ''
}

# The gate's latest run on `sha`, with where to read it; null until the
# spindle has one.
def gate-run [sha: string] {
  let target = (workflow-stem (gate-name))
  let runs = (pipelines-for $sha | each {|p|
    $p.workflows | where {|w| (workflow-stem ($w.name? | default $w.id)) == $target } | each {|w| $w | insert pipeline $p.id }
  } | flatten)
  if ($runs | is-empty) { return null }
  let run = ($runs | last)
  $run | insert url $"($repo_web)/pipelines/($run.pipeline)/workflow/($run.id? | default (gate-name))"
}

# What each host's boot loaders keep at `rev`: for limine, systemd-boot,
# and grub, whether it is enabled and how many generations its menu keeps
# (null for all). Tests replace the evaluation with LUVUS_DELIVER_LOADERS.
def loaders [root: string, rev: string, host: string] {
  if ($env.LUVUS_DELIVER_LOADERS? | is-not-empty) {
    return (open $env.LUVUS_DELIVER_LOADERS | get $host)
  }
  let apply = 'l: map (n: { loader = n; enable = l.${n}.enable or false; limit = l.${n}.maxGenerations or (l.${n}.configurationLimit or null); }) [ "limine" "systemd-boot" "grub" ]'
  let result = (nix-eval --json $"git+file://($root)?rev=($rev)#nixosConfigurations.($host).config.boot.loader" --apply $apply)
  if $result.exit_code != 0 {
    error make { msg: ($result.stderr | lines | where {|line| $line =~ 'error' } | get -o 0 | default ($result.stderr | str trim)) }
  }
  $result.stdout | from json
}

# boot-rollback: a change to a host's own hardware, storage, or boot files
# leaves its boot menu with earlier generations to roll back to. The staged
# switch keeps the boot default until the host's watch passes; this makes
# sure a host that then fails to boot can still choose the one before.
def check-boot [root: string, head: string, hosts: list<string>] {
  $hosts | each {|host|
    let found = (try { { loaders: (loaders $root $head $host) } } catch {|err| { error: $err.msg } })
    if $found.error? != null {
      [$"($host)'s boot loader could not be evaluated: ($found.error)"]
    } else {
      let enabled = ($found.loaders | where enable)
      if ($enabled | is-empty) {
        [$"($host) enables none of limine, systemd-boot, or grub, so its boot menu cannot be checked"]
      } else {
        $enabled | where {|l| $l.limit != null and $l.limit < $min_boot_generations } | each {|l| $"($host)'s ($l.loader) keeps only ($l.limit) generations; keep at least ($min_boot_generations) to roll back" }
      }
    }
  } | flatten
}

# classifier-stricter: the classifier `head` brings judges the delivery as
# well, with its own Den reach, and every mitigation either asks for runs.
# So a change cannot relax the classifier that judges it, and one that adds
# a mitigation applies it at once. Its own mitigations must be ones this
# classifier knows how to run.
def check-classifier [root: string, branch: string, head: string] {
  let dir = (extract $root $head [tools/luvus-deliver.nu tools/den-reach.nix])
  let script = ($dir | path join tools luvus-deliver.nu)
  let result = if ($script | path exists) {
    let reach = ($dir | path join tools den-reach.nix)
    let env_reach = if ($reach | path exists) { { LUVUS_DELIVER_REACH: $reach } } else { {} }
    with-env $env_reach { ^$nu.current-exe --no-config-file $script risk --repo $root --branch $branch --json | complete }
  } else { { exit_code: 1, stderr: "it deletes tools/luvus-deliver.nu" } }
  rm --recursive --force $dir
  if $result.exit_code != 0 {
    return { problems: [$"the new classifier could not judge this delivery: ($result.stderr | lines | where {|line| $line =~ '(?i)error|msg' } | get -o 0 | default ($result.stderr | str trim))"], mitigations: [] }
  }
  let theirs = (try { $result.stdout | from json | get -o mitigations | default [] } catch { null })
  if $theirs == null { return { problems: ["the new classifier's verdict is not JSON"], mitigations: [] } }
  let unknown = ($theirs | get -o id | default [] | where {|id| $id not-in $known_mitigations })
  {
    problems: ($unknown | each {|id| $"the new classifier asks for ($id), which the installed one cannot run yet; deliver the classifier first, then the change that needs it" })
    mitigations: ($theirs | where {|m| $m.id in $known_mitigations } | each {|m| { id: $m.id, why: ($m.why | each {|w| $"new classifier: ($w)" }), hosts: ($m.hosts? | default []) } })
  }
}

# Run every mitigation that judges the commit itself, before anything is
# pushed. Returns the verdict with the classifier's plan merged in and each
# mitigation's outcome; a failure stops the delivery.
def mitigate-before [root: string, branch: string, verdict: record] {
  mut plan = $verdict.mitigations
  mut outcomes = []
  if "classifier-stricter" in ($plan | get id) {
    let judged = (check-classifier $root $branch $verdict.head)
    $outcomes = ($outcomes | append { id: classifier-stricter, ok: ($judged.problems | is-empty), problems: $judged.problems })
    $plan = (gather ($plan ++ $judged.mitigations | each {|m| $m.why | each {|why| { id: $m.id, why: $why, hosts: $m.hosts } } } | flatten))
  }
  let ids = ($plan | get -o id | default [])
  if "secret-recipients" in $ids {
    let problems = (check-secrets $root $verdict.head)
    $outcomes = ($outcomes | append { id: secret-recipients, ok: ($problems | is-empty), problems: $problems })
  }
  if "gate-guarantees" in $ids {
    let problems = (check-gate $root $verdict.head)
    $outcomes = ($outcomes | append { id: gate-guarantees, ok: ($problems | is-empty), problems: $problems })
  }
  if "boot-rollback" in $ids {
    let problems = (check-boot $root $verdict.head ($plan | where id == boot-rollback | get 0.hosts))
    $outcomes = ($outcomes | append { id: boot-rollback, ok: ($problems | is-empty), problems: $problems })
  }
  if "canary-first" in $ids and ($verdict.canaries | is-empty) {
    $outcomes = ($outcomes | append { id: canary-first, ok: false, problems: ["no canary host is known to deploy it first"] })
  }
  for outcome in $outcomes {
    print $"(if $outcome.ok { '✓' } else { '✗' }) ($outcome.id)($outcome.problems | each {|p| $"\n    ($p)" } | str join '')"
  }
  $verdict | merge { mitigations: $plan, outcomes: $outcomes }
}

# Seconds a command on another host may take, through Rex or ssh.
const remote_limit = 60

def last-line [text: string] { $text | str trim | lines | last 1 | get -o 0 | default "" }

# The hosts this machine reaches through Rex, by label, as `rex hosts --json`
# lists them: on a workstation, dotfiles.rex.hosts from
# den/aspects/services/rex.nix. None when rex is missing or does not answer.
def rex-hosts [] {
  if (which rex | is-empty) { return [] }
  let result = (^timeout --kill-after=5 20 rex hosts --json | complete)
  if $result.exit_code != 0 { return [] }
  try { $result.stdout | from json | get -o hosts | default [] | each {|h| $h.host?.label? } | compact } catch { [] }
}

# What a Rex terminal runs: the command, with its stdout and stderr
# base64-encoded between markers and its exit status after them. A terminal
# mixes the two streams and wraps long lines, and base64 survives both.
const rex_wrapper = r#'out=$(mktemp); err=$(mktemp)
"$@" >"$out" 2>"$err"; rc=$?
printf '\n@@luvus-deliver:stdout@@\n'; base64 "$out"
printf '@@luvus-deliver:stderr@@\n'; base64 "$err"
printf '@@luvus-deliver:end@@ %s\n' "$rc"
rm -f "$out" "$err"
exit "$rc"'#

# The text a wrapped command printed between two markers of a capture.
def rex-section [lines: list<string>, from: string, to: string] {
  let marks = ($lines | enumerate | where {|l| ($l.item | str trim) == $from or ($l.item | str trim | str starts-with $to) } | get index)
  if ($marks | length) < 2 { return "" }
  let text = ($lines | slice (($marks | first) + 1)..<($marks | get 1) | str join "" | str replace --all --regex '\s' '')
  if ($text | is-empty) { "" } else { $text | decode base64 | decode utf-8 }
}

# Run a command on a Rex host in a session of its own, which it always
# closes. `reached` is false when Rex could not start it there.
def rex-run [host: string, args: list<string>] {
  let rex = {|sub: list| ^timeout --kill-after=5 ($remote_limit + 15) rex -S $host ...$sub | complete }
  let label = $"luvus-deliver-(random chars --length 8)"
  let created = (do $rex [new $label --keep-open --json -- sh -c $rex_wrapper sh ...$args])
  let ids = (try { $created.stdout | from json } catch { null })
  if $created.exit_code != 0 or $ids == null {
    if $created.exit_code == 0 { do $rex [kill $label] | ignore }
    return { reached: false, detail: (last-line $created.stderr) }
  }
  let block = ($ids.initial_windows?.0?.block_ids?.0? | default "")
  let waited = (do $rex [wait $block --for $"($remote_limit)s" --json])
  let screen = (do $rex [capture -b $block --trim --unwrap])
  do $rex [kill $ids.session_id] | ignore
  let lines = ($screen.stdout | lines)
  let end = ($lines | where {|l| $l | str trim | str starts-with "@@luvus-deliver:end@@" } | get -o 0)
  if $end == null {
    let why = (last-line $waited.stderr)
    return { reached: true, stdout: "", stderr: $"no answer through Rex within ($remote_limit) seconds(if ($why | is-empty) { '' } else { $': ($why)' })", exit_code: 124 }
  }
  {
    reached: true
    stdout: (rex-section $lines "@@luvus-deliver:stdout@@" "@@luvus-deliver:stderr@@")
    stderr: (rex-section $lines "@@luvus-deliver:stderr@@" "@@luvus-deliver:end@@")
    exit_code: ($end | str trim | split row " " | last | into int)
  }
}

# Run a command on `host` as `complete` reports it: here directly, on a Rex
# host through Rex, which needs no Tailscale SSH check, and otherwise, or
# when Rex cannot reach it, over ssh to `destination`.
def remote-run [host: string, destination: string, args: list<string>] {
  let here = ($env.LUVUS_DELIVER_HOST? | default (sys host | get hostname))
  if $host == $here {
    return (try { ^($args | first) ...($args | skip 1) | complete } catch {|err| { stdout: "", stderr: $err.msg, exit_code: 127 } })
  }
  mut why_not_rex = ""
  if $host in (rex-hosts) {
    let ran = (rex-run $host $args)
    if $ran.reached { return ($ran | reject reached) }
    $why_not_rex = $"Rex could not reach ($host) \(($ran.detail)\); "
  }
  # Quoted where needed, since the remote login shell parses the command line.
  let quoted = ($args | each {|arg| if $arg =~ '^[A-Za-z0-9_./:=@+-]+$' { $arg } else { $"'($arg | str replace --all "'" "'\\''")'" } })
  let result = (^timeout --kill-after=5 $remote_limit ssh -o BatchMode=yes -o ConnectTimeout=10 -o ServerAliveInterval=5 -o ServerAliveCountMax=2 $destination ...$quoted | complete)
  if $result.exit_code != 0 and ($why_not_rex | is-not-empty) {
    $result | update stderr $"($why_not_rex)ssh: ($result.stderr)"
  } else {
    $result
  }
}

# The canary's view of `sha`: deployed once its recorded running system came
# from that revision, or a later one that produced the same system; failed
# once it reverted or rejected it; otherwise still waiting.
def canary-state [host: string, destination: string, sha: string, since: string] {
  let reverts = (remote-run $host $destination [deploy-reverts --json --since $since])
  if $reverts.exit_code != 0 { return { state: unreachable, detail: (last-line $reverts.stderr) } }
  let reverted = (try { $reverts.stdout | from json | where {|row| $row.rev? == $sha } } catch { [] })
  if ($reverted | is-not-empty) {
    let row = ($reverted | last)
    return { state: failed, detail: $"($row.phase? | default 'watch') breached ($row.breached? | default [] | str join ', '); report ($row.report? | default '')" }
  }
  let report = (remote-run $host $destination [generation --json])
  if $report.exit_code != 0 { return { state: unreachable, detail: (last-line $report.stderr) } }
  let report = (try { $report.stdout | from json } catch { null })
  if $report == null { return { state: waiting, detail: "no report" } }
  let source = ($report.source? | default {})
  let ran = [($source.rev? | default "") ($source.matches_through?.rev? | default "")]
  if $sha in $ran and not ($report.system?.staged? | default false) {
    { state: deployed, detail: $"generation ($report.system?.generation? | default '?')" }
  } else {
    { state: waiting, detail: (if ($report.system?.staged? | default false) { "staging" } else { "not deployed yet" }) }
  }
}

# canary-first: once main has moved, wait until every canary has staged the
# commit through its own health watch and made it the boot default, before
# the delivering agent switches any other host. A canary that reverts it,
# or that cannot be reached until the deadline, fails the delivery, so no
# other host is switched to it.
def wait-canaries [canaries: record, sha: string, since: string, deadline: datetime, poll: duration] {
  let short = ($sha | str substring 0..11)
  $canaries | transpose host destination | each {|canary|
    mut done = false
    mut result = []
    mut last = ""
    while not $done {
      let state = (canary-state $canary.host $canary.destination $sha $since)
      if $state.state == deployed {
        print $"✓ canary-first: ($canary.host) deployed ($short) \(($state.detail)\)."
        $done = true
      } else if $state.state == failed {
        $result = [$"($canary.host) reverted ($short): ($state.detail)"]
        $done = true
      } else if (date now) > $deadline {
        $result = [$"($canary.host) had not deployed ($short) by the deadline: ($state.state), ($state.detail)"]
        $done = true
      } else {
        let line = $"Waiting for canary ($canary.host) to deploy ($short): ($state.state), ($state.detail)."
        if $line != $last { print $line }
        $last = $line
        sleep $poll
      }
    }
    $result
  } | flatten
}

# What each host should run at `rev`, by the store paths of its system and
# of the standalone homes built for it, in one evaluation. Tests replace it
# with LUVUS_DELIVER_CLOSURES, a JSON file of what this returns.
const closures_expr = r#'
let
  outputs = builtins.getFlake "@flake@";
  hosts = builtins.fromJSON ''@hosts@'';
  homes = outputs.homeConfigurations or { };
  homesOf = host: builtins.filter (name: builtins.match ".*@${host}" name != null) (builtins.attrNames homes);
in
builtins.listToAttrs (map (host: {
  name = host;
  value = {
    system = outputs.nixosConfigurations.${host}.config.system.build.toplevel.outPath;
    homes = builtins.listToAttrs (map (name: {
      inherit name;
      value = homes.${name}.activationPackage.outPath;
    }) (homesOf host));
  };
}) hosts)
'#

def wanted-closures [root: string, rev: string, hosts: list<string>] {
  if ($env.LUVUS_DELIVER_CLOSURES? | is-not-empty) {
    return (open $env.LUVUS_DELIVER_CLOSURES)
  }
  let expr = ($closures_expr | str replace '@flake@' $"git+file://($root)?rev=($rev)" | str replace '@hosts@' ($hosts | to json --raw))
  let result = (nix-eval --impure --json --expr $expr)
  if $result.exit_code != 0 {
    let detail = ($result.stderr | lines | where {|line| $line =~ 'error' } | get -o 0 | default ($result.stderr | str trim))
    error make { msg: $"evaluating the hosts at ($rev | str substring 0..11) failed: ($detail)" }
  }
  $result.stdout | from json
}

# What `generation --json` reports on a host, as remote-run reaches it.
# Tests replace it with LUVUS_DELIVER_GENERATIONS, a JSON file of each
# host's report, where a missing host is unreachable.
def running-on [host: string, destination: string] {
  if ($env.LUVUS_DELIVER_GENERATIONS? | is-not-empty) {
    let report = (open $env.LUVUS_DELIVER_GENERATIONS | get -o $host)
    return (if $report == null { { error: "unreachable (fixture)" } } else { $report })
  }
  let result = (remote-run $host $destination [generation --json --offline])
  if $result.exit_code != 0 {
    return { error: ($result.stderr | str trim | lines | last 1 | get -o 0 | default $"exit ($result.exit_code)") }
  }
  try { $result.stdout | from json } catch { { error: "generation printed no report" } }
}

# Whether a running system is the one `wanted` evaluates to. The staged
# switch (deploy/switch.nu) builds it again under a label that ends in the
# evaluated path's hash, so its running path differs but names that hash;
# Clan deploys the evaluated path itself.
def same-system [running, wanted: string] {
  if $running == null { return false }
  let hash = ($wanted | path basename | split row "-" | first)
  $running == $wanted or ($running | str ends-with $"-($hash)")
}

# For each deployed host, what it still needs to run `rev`, and the command
# that applies it. A host's system and this user's standalone home are
# compared by store path with what `rev` builds, so a landing that changes
# nothing a host runs leaves it up to date. A canary stages main by itself,
# so it gets no command. `system-switch HOST` works from any host.
def host-steps [root: string, rev: string, reach: record] {
  let hosts = ($reach.deployed? | default [] | sort)
  if ($hosts | is-empty) { return [] }
  let wanted = (wanted-closures $root $rev $hosts)
  let canaries = ($reach.canaries? | default {} | columns)
  $hosts | each {|host|
    let destination = ($reach.destinations? | default {} | get -o $host | default $host)
    let command = $"system-switch ($host) --with-home"
    let report = (running-on $host $destination)
    let want = ($wanted | get -o $host)
    if $report.error? != null {
      { host: $host, state: unreachable, needs: [], command: $command, detail: $report.error }
    } else if $want == null {
      { host: $host, state: unknown, needs: [], command: null, detail: $"($rev | str substring 0..11) builds no system for it" }
    } else {
      let home = ($want.homes? | default {} | get -o $"($env.USER)@($host)")
      let needs = (
        (if not (same-system $report.system?.path? $want.system) { [system] } else { [] })
        ++ (if $home != null and $report.home?.path? != $home { [home] } else { [] })
      )
      let generation = ($report.system?.generation? | default '?')
      if ($needs | is-empty) {
        { host: $host, state: current, needs: [], command: null, detail: $"generation ($generation)" }
      } else if $host in $canaries and $home == null {
        let detail = if ($report.system?.staged? | default false) { "staging it now" } else { "its own timer stages main" }
        { host: $host, state: behind, needs: $needs, command: null, detail: $detail }
      } else {
        { host: $host, state: behind, needs: $needs, command: $command, detail: $"runs generation ($generation)" }
      }
    }
  }
}

def steps-summary [steps: list, rev: string] {
  let width = ($steps | get host | each { str length } | append 0 | math max)
  let lines = ($steps | each {|step|
    let name = ($step.host | fill --width $width)
    match $step.state {
      current => $"  ($name)  up to date \(($step.detail)\)"
      unreachable => $"  ($name)  unreachable: ($step.detail); once it answers: ($step.command)"
      unknown => $"  ($name)  ($step.detail)"
      _ => {
        let what = ($step.needs | str join ' and ')
        if $step.command == null { $"  ($name)  needs its ($what): ($step.detail)" } else { $"  ($name)  needs its ($what) → ($step.command)" }
      }
    }
  })
  [$"What each host needs to run main at ($rev | str substring 0..11):"] ++ $lines | str join "\n"
}

# Print what each host needs after a delivery. Main has already moved, so a
# failure here only says so.
def report-hosts [root: string, rev: string, reach: record] {
  try {
    print (steps-summary (host-steps $root $rev $reach) $rev)
  } catch {|err|
    print $"Could not work out what each host needs: ($err.msg). Run `luvus-deliver hosts` to try again."
  }
}

# Tell the owner after the fact that a high-risk delivery landed and what
# mitigated it. A missing notifier never stops a delivery.
def notify-landed [verdict: record] {
  if $verdict.risk != "high" { return }
  let short = ($verdict.head | str substring 0..11)
  try {
    ^notify-send --app-name luvus-deliver $"High-risk delivery landed: ($short)" $"Mitigated by ($verdict.mitigations | get id | str join ', '). Review it in risk.jsonl." | complete | ignore
  }
}

def ledger [] {
  let state = ($env.XDG_STATE_HOME? | default ($env.HOME | path join ".local" "state"))
  $env.LUVUS_DELIVER_LEDGER? | default ($state | path join "luvus-deliver" "risk.jsonl")
}

# Keep each delivery's verdict and how its mitigations ended, for review
# after landing. `stage` says how far the delivery got. A ledger that cannot
# be written never stops a delivery.
def record-verdict [verdict: record, stage: string] {
  try {
    let path = (ledger)
    mkdir ($path | path dirname)
    let entry = {
      at: (date now | format date "%Y-%m-%dT%H:%M:%S%:z")
      base: $verdict.base
      head: $verdict.head
      risk: $verdict.risk
      hosts: $verdict.hosts
      reasons: $verdict.reasons
      mitigations: ($verdict.mitigations | get -o id | default [])
      outcomes: ($verdict.outcomes? | default [])
      stage: $stage
    }
    $"($entry | to json --raw)\n" | save --append $path
  }
}

# luvus starts a board task's worktree from the local main branch, which
# nothing else moves, so tasks began on a main weeks old. Move it to what was
# delivered, as a fast-forward, unless a checkout has it.
def advance-local-main [root: string, sha: string] {
  let checked_out = (^git -C $root worktree list --porcelain | lines | any {|line| $line == "branch refs/heads/main" })
  let local = (^git -C $root rev-parse --verify --quiet refs/heads/main | complete)
  if $checked_out {
    print "Left local main alone: a worktree has it checked out."
  } else if $local.exit_code != 0 {
    ^git -C $root update-ref refs/heads/main $sha
  } else if (^git -C $root merge-base --is-ancestor ($local.stdout | str trim) $sha | complete).exit_code == 0 {
    ^git -C $root update-ref refs/heads/main $sha ($local.stdout | str trim)
  } else {
    print "Left local main alone: it has commits this delivery lacks."
  }
}

# Remove what main now holds, as `honeycomb prune --yes` does: delivered
# branches with their worktrees and luvus workspaces, worktrees left on no
# branch at a delivered commit, and leases of finished tasks. It keeps a
# worktree with uncommitted work or one in use. Left to the delivering agent,
# this was skipped whenever its session ended first, and the leftovers piled
# up. Main has already moved, so a failure here only says so. It runs last:
# on 2026-12-04 it deleted the worktree a delivery ran from, and the steps
# after it failed.
#
# honeycomb cannot leave one worktree out, so a delivery started inside a
# worktree that main now holds prunes nothing and says what to run once its
# caller has left.
def prune-delivered [root: string, caller: any, sha: string, branch: string] {
  # The worktree with the delivered branch checked out is not pruned.
  let delivering = $caller != null and ((^git -C $caller symbolic-ref --quiet --short HEAD | complete | get stdout | str trim) == $branch)
  if $caller != null and not $delivering and (^git -C $caller merge-base --is-ancestor HEAD $sha | complete).exit_code == 0 {
    print $"Left pruning for later: this delivery started in ($caller), which main now holds, and pruning would delete it. Once nothing runs there: `luvus worktree remove ($caller)`, then `honeycomb prune --yes`."
    return
  }
  let honeycomb = if ($default_honeycomb | str starts-with "@") { "honeycomb" } else { $default_honeycomb }
  let found = if ($honeycomb | str starts-with "/") { $honeycomb | path exists } else { which $honeycomb | is-not-empty }
  if not $found {
    print "Pruned nothing: honeycomb is not installed here."
    return
  }
  let pruned = (do { cd $root; ^$honeycomb prune --yes } | complete)
  let said = ($pruned.stdout + $pruned.stderr | str trim)
  if $pruned.exit_code != 0 {
    print $"Pruning what main holds failed: ($said | lines | last 1 | get -o 0 | default $'exit ($pruned.exit_code)'). Run `honeycomb prune` to see it."
  } else if $said != "" {
    print $said
  }
}

# The repository's main checkout, which no delivery prunes: the parent of
# the shared .git directory, whichever of its worktrees `repo` names. Every
# step works from here, so nothing depends on a task worktree that pruning
# may delete.
def main-checkout [repo: path] {
  let common = (^git -C $repo rev-parse --path-format=absolute --git-common-dir | str trim)
  if ($common | path basename) == ".git" {
    $common | path dirname
  } else {
    ^git -C $repo rev-parse --show-toplevel | str trim
  }
}

# The linked worktree of this repository the command was started in, or
# null when it started in the main checkout or elsewhere.
def started-in [root: string] {
  let here = (^git rev-parse --path-format=absolute --show-toplevel --git-common-dir | complete)
  if $here.exit_code != 0 { return null }
  let parts = ($here.stdout | lines)
  let common = (^git -C $root rev-parse --path-format=absolute --git-common-dir | str trim)
  if ($parts | get -o 1) != $common or ($parts | get -o 0) == $root { null } else { $parts | get 0 }
}

# jj in the workspace at `repo`; a failure stops with its stderr.
def --wrapped jj-at [repo: path, ...args: string] {
  let r = (^(jj-exe) -R $repo ...$args | complete)
  if $r.exit_code != 0 {
    error make --unspanned { msg: $"jj ($args | str join ' ') failed: ($r.stderr | str trim)" }
  }
  $r.stdout
}

# One line per revision in `revset`, rendered with `template`.
def jj-lines [repo: path, revset: string, template: string] {
  jj-at $repo log --no-graph -r $revset -T $"($template) ++ \"\\n\"" | lines
}

# Ready the jj change `rev` names for delivery and return its change ID, the
# commit to deliver, and the bookmark `jj git push --change` gives it. A
# change that already contains trunk() is delivered as it is. Otherwise its
# stack, everything it holds that trunk() does not, is rebased onto trunk(),
# unless another branch holds some of it: rewriting that would fork the
# branch, so the owner moves only their own changes. An undescribed or
# conflicted change stops it, as it would stop the push.
def ready-change [repo: path, rev: string] {
  jj-at $repo git fetch --remote origin | ignore
  # Revsets below name the commit, not the change: a change the queue
  # rebased is still visible at its old commit through its push-* bookmark on
  # the knot, and its change ID then names both.
  let targets = (jj-lines $repo $rev 'commit_id')
  if ($targets | length) != 1 {
    error make --unspanned { msg: $"--rev ($rev) names ($targets | length) revisions; name one change." }
  }
  mut target = ($targets | first)
  let change = (jj-lines $repo $target 'change_id' | first)
  if (jj-lines $repo $"trunk\(\)..($target)" 'commit_id' | is-empty) {
    error make --unspanned { msg: $"($rev) is already in trunk\(\); nothing to deliver." }
  }
  if (jj-lines $repo $"trunk\(\) & ::($target)" 'commit_id' | is-empty) {
    let others = '(bookmarks() | remote_bookmarks(remote=exact:"origin")) ~ (bookmarks(glob:"push-*") | remote_bookmarks(glob:"push-*") | bookmarks(glob:"gate/*") | remote_bookmarks(glob:"gate/*"))'
    let held = (jj-lines $repo $"\(trunk\(\)..($target)\) & ::\(($others)\)" 'change_id.short()')
    if ($held | is-not-empty) {
      error make --unspanned { msg: $"($rev) is not on trunk\(\), and other branches hold ($held | str join ', ') beneath it, so it cannot be rebased. Move only your own changes: jj rebase -s ROOT -d 'trunk\(\)'." }
    }
    # A bookmark of our own carries the commit through the rebase.
    let mark = $"luvus-deliver/($change | str substring 0..11)"
    jj-at $repo bookmark set $mark -r $target | ignore
    jj-at $repo rebase --branch $target --destination 'trunk()' | ignore
    $target = (jj-lines $repo $mark 'commit_id' | first)
    jj-at $repo bookmark delete $mark | ignore
  }
  let stack = $"trunk\(\)..($target)"
  let undescribed = (jj-lines $repo $"\(($stack)\) & description\(exact:\"\"\)" 'change_id.short()')
  if ($undescribed | is-not-empty) {
    error make --unspanned { msg: $"Describe these changes first \(`jj describe -r ID -m MESSAGE`\): ($undescribed | str join ', ')" }
  }
  let conflicted = (jj-lines $repo $"\(($stack)\) & conflicts\(\)" 'change_id.short()')
  if ($conflicted | is-not-empty) {
    error make --unspanned { msg: $"Resolve the conflicts in ($conflicted | str join ', ') first." }
  }
  let template = (jj-at $repo config get templates.git_push_bookmark | str trim)
  {
    change: $change
    sha: $target
    bookmark: (jj-lines $repo $target $template | first)
  }
}

# Push the judged commit as the change's gate ref, for the gate to judge
# exactly what the mitigations judged, and check the knot holds it there.
def push-change [root: string, ready: record] {
  let ref = (gate-ref $ready.change)
  ^git -C $root push --quiet --force origin $"($ready.sha):refs/heads/($ref)"
  let pushed = (^git -C $root ls-remote origin $"refs/heads/($ref)" | str trim | split row "\t" | get -o 0)
  if $pushed != $ready.sha {
    error make --unspanned { msg: $"($ref) on the knot is ($pushed | default 'missing'), not the judged ($ready.sha | str substring 0..11). Deliver it again." }
  }
}

# Once main holds the change, drop its gate ref and its push-* bookmark here
# and on the knot, so no branch outlives the delivery. A failure only says
# so.
def drop-change-bookmark [repo: path, root: string, ready: record] {
  for ref in [(gate-ref $ready.change) $ready.bookmark] {
    let there = (^git -C $root ls-remote origin $"refs/heads/($ref)" | complete | get stdout | str trim)
    if $there == "" { continue }
    let gone = (^git -C $root push --quiet origin $":refs/heads/($ref)" | complete)
    if $gone.exit_code != 0 {
      print $"Could not delete ($ref): ($gone.stderr | str trim | lines | last 1 | get -o 0 | default '')"
    }
  }
  # jj forgets a tracked bookmark the knot no longer has.
  try { jj-at $repo git fetch --remote origin | ignore } catch {|err| print $"Could not fetch after delivering: ($err.msg | lines | last 1 | get -o 0 | default '')" }
}

# The integration branch's head and main's, with main fetched first.
def endpoints [repo: path, branch: string] {
  let root = (main-checkout $repo)
  let sha = (^git -C $root rev-parse --verify $"($branch)^{commit}" | str trim)
  ^git -C $root fetch --quiet origin main
  { root: $root, sha: $sha, main: (^git -C $root rev-parse origin/main | str trim) }
}

# Judge how risky delivering the branch would be, without delivering it.
def "main risk" [
  --repo: path = "."                     # Any checkout of the repository
  --branch: string = "luvus/integration" # The branch luvus merges finished tasks into
  --json                                 # Print the verdict as JSON
] {
  let at = (endpoints $repo $branch)
  if $at.main == $at.sha {
    print "main is already there; nothing to deliver."
    return
  }
  let verdict = (classify $at.root $at.main $at.sha)
  if $json { $verdict | to json } else { summary $verdict }
}

# Say what each deployed host still needs to run main, and the command that
# applies it, as a delivery does once main has moved.
def "main hosts" [
  --repo: path = "." # Any checkout of the repository
  --json             # Print the steps as JSON
] {
  let root = (main-checkout $repo)
  cd $root
  ^git -C $root fetch --quiet origin main
  let rev = (^git -C $root rev-parse origin/main | str trim)
  let steps = (host-steps $root $rev (den-reach $root $rev))
  if $json { $steps | to json } else { steps-summary $steps $rev }
}

# Check a .tangled/workflows directory's gate as the gate-guarantees
# mitigation does; the flake check `tangled-gate` runs this.
def "main gate-guarantees" [
  dir: path # A .tangled/workflows directory
] {
  let files = (ls $dir | where type == file | where {|f| $f.name =~ '\.ya?ml$' } | each {|f| { name: ($f.name | path basename), text: (open --raw $f.name) } })
  let problems = (gate-problems $files)
  if ($problems | is-not-empty) {
    error make --unspanned { msg: ($problems | str join "\n") }
  }
  print $"The (gate-name) workflow runs on every push of ($gated_branches | get name | str join ' and ') and builds gateChecks."
}

# Deliver now: what the queue (autodeliver) runs for the top of a train. It
# assumes nothing else moves main meanwhile, which the queue makes true; run
# by hand, it would race the queue, so use `luvus-deliver --rev` instead.
# --branch delivers a Git branch, which the gate no longer runs on; it stays
# for the checks of the verdict and mitigations.
# --env, so the cd to the main checkout outlasts it: Nushell restores a
# script's starting directory when main returns, which fails the script if
# pruning deleted it.
def --env "main land" [
  --repo: path = "."                     # Any checkout of the repository
  --branch: string = "luvus/integration" # A Git branch to deliver instead of --rev
  --rev: string                          # A jj change to deliver, with its stack, from the jj workspace --repo names
  --timeout: duration = 3hr # The spindle's own workflow timeout, plus the canary

  --poll: duration = 30sec
] {
  # A jj change is readied first: rebasing it onto trunk() gives the commit
  # the rest judges, under its push bookmark.
  let ready = if $rev == null { null } else { ready-change $repo $rev }
  let branch = if $ready == null { $branch } else { $ready.bookmark }
  let at = (endpoints $repo (if $ready == null { $branch } else { $ready.sha }))
  let root = $at.root
  let caller = (started-in $root)
  cd $root
  let sha = $at.sha
  let main = $at.main
  let short = ($sha | str substring 0..11)
  if $main == $sha {
    print $"main is already at ($short)."
    return
  }
  if (^git -C $root merge-base --is-ancestor $main $sha | complete).exit_code != 0 {
    let fix = if $ready == null { "merge main into it" } else { $"rebase it onto trunk\(\) \(`jj rebase -b ($ready.change | str substring 0..7) -d 'trunk\(\)'`\)" }
    error make { msg: $"($branch) does not contain origin/main; ($fix) before delivering." }
  }
  # A branch the gate does not run on would be pushed and then waited on
  # until the timeout: the gate runs on the gate/* refs deliveries push.
  if $ready == null and not (gate-runs-on $root $sha $branch) {
    error make { msg: $"The spindle's (gate-name) workflow does not run on ($branch); deliver a jj change with --rev instead." }
  }
  let started = (date now | format date "%Y-%m-%dT%H:%M:%S%:z")
  let verdict = (classify $root $main $sha)
  print (summary $verdict)
  # The new classifier judges the exact commit; a jj change's bookmark does
  # not exist until the push.
  let verdict = (mitigate-before $root $sha $verdict)
  let failed = ($verdict.outcomes | where not ok)
  if ($failed | is-not-empty) {
    record-verdict $verdict mitigation-failed
    error make { msg: $"Not delivering ($short): ($failed | get id | str join ', ') failed. Fix what it names on the task's branch and deliver again." }
  }
  record-verdict $verdict pushing
  if $ready == null {
    print $"Pushing ($branch) at ($short)."
    ^git -C $root push --quiet origin $"($sha):refs/heads/($branch)"
  } else {
    print $"Pushing (gate-ref $ready.change) at ($short)."
    push-change $root $ready
  }
  let deadline = ((date now) + $timeout)
  let waiting_since = (date now)
  # Typed: a bare `null` would fix the type at `nothing`, and the first run
  # the spindle reports could not be stored.
  mut previous: any = null
  loop {
    # A spindle that cannot be reached is waited for like one that has not
    # started, until the deadline; only the gate's own outcome decides.
    let found = (try { { run: (gate-run $sha) } } catch {|err| { error: $err.msg } })
    let run = ($found.run? | default null)
    let seen = if $found.error? != null { { status: unreachable, detail: $found.error } } else if $run == null { { status: missing } } else { $run | select --optional status startedAt finishedAt url error }
    if $seen != $previous {
      report-gate $seen $waiting_since
      $previous = $seen
    }
    if $run != null and $run.status == success { break }
    if $run != null and $run.status in [failed timeout cancelled] {
      record-verdict $verdict gate-failed
      let why = if ($run.error? | is-empty) { "" } else { $" \(($run.error)\)" }
      error make { msg: $"The spindle's (gate-name) workflow ended ($run.status)($why) on ($short): ($run.url)" }
    }
    if (date now) > $deadline {
      record-verdict $verdict gate-timeout
      error make { msg: $"Timed out after ($timeout) waiting for the spindle's (gate-name) workflow on ($short): ($seen.status)." }
    }
    sleep $poll
  }
  # A fast-forward: the knot refuses anything else without --force, and the
  # gate passed exactly this commit.
  ^git -C $root push --quiet origin $"($sha):refs/heads/main"
  advance-local-main $root $sha
  print $"Delivered: main is now ($short)."
  mirror-main $root $sha
  if $ready != null { drop-change-bookmark $repo $root $ready }
  if "canary-first" in ($verdict.mitigations | get -o id | default []) {
    let problems = (wait-canaries $verdict.canaries $sha $started $deadline $poll)
    let outcome = { id: canary-first, ok: ($problems | is-empty), problems: $problems }
    let verdict = ($verdict | update outcomes { append $outcome })
    if ($problems | is-not-empty) {
      record-verdict $verdict canary-failed
      notify-landed $verdict
      prune-delivered $root $caller $sha $branch
      error make { msg: $"main is at ($short), but the canary did not deploy it: ($problems | str join '; '). Switch no other host to it; fix forward with a new delivery." }
    }
    record-verdict $verdict delivered
    notify-landed $verdict
  } else {
    record-verdict $verdict delivered
    notify-landed $verdict
  }
  report-hosts $root $sha ($verdict | select deployed canaries destinations)
  prune-delivered $root $caller $sha $branch
}

def delivery-progress [id: string, msg: string, state: string] {
  print $"($id) · ($msg)"
  if ($env.PST_FILE? | is-not-empty) {
    try {
      {id: $id, msg: $msg, state: $state, time: (date now)}
      | to json --raw | $in + (char nl) | save --append $env.PST_FILE
    } catch { null } | ignore
  }
}

# One progress line each time the gate's run changes: its status, how long
# it has run, and where to read its log.
def report-gate [run: record, waiting_since: datetime] {
  let start = ($run.startedAt? | default $waiting_since | into datetime)
  let end = ($run.finishedAt? | default (date now) | into datetime)
  let elapsed = ($end - $start | format duration sec)
  let what = match $run.status {
    missing => $"no run yet after ($elapsed)"
    unreachable => $"spindle unreachable after ($elapsed): ($run.detail? | default '')"
    _ => $"($run.status) after ($elapsed)"
  }
  let message = ([$what $run.url?] | compact | str join ' · ')
  let state = match $run.status { success => 'done', failed | timeout | cancelled => 'error', _ => 'working' }
  delivery-progress $"spindle/(gate-name)" $message $state
}

# ── Submitting to the queue ──────────────────────────────────────────────

# Run `autodeliver ARGS` where the queue runs: here when this host has it (or
# the tests say so), otherwise on the queue host over ssh.
def --wrapped queue [...args: string] {
  let here = ($env.LUVUS_DELIVER_QUEUE? == "local") or (which autodeliver | is-not-empty)
  if $here {
    ^autodeliver ...$args | complete
  } else if ($queue_host | str starts-with "@") {
    { exit_code: 1, stdout: "", stderr: "no queue host is configured" }
  } else {
    ^ssh -o ConnectTimeout=15 -o BatchMode=yes $queue_host autodeliver ...$args | complete
  }
}

# The queue's state, or null when it cannot be reached.
def queue-status [] {
  let r = (queue status --json)
  if $r.exit_code != 0 { return null }
  try { $r.stdout | from json } catch { null }
}

# The description with the trailer `Deliver: auto`, which puts a pushed
# change in the queue, added to its trailers or as a new paragraph.
def with-trailer [description: string] {
  if $description =~ '(?m)^Deliver: auto$' { return $description }
  let body = ($description | str trim --right)
  let last = ($body | split row "\n\n" | last | lines)
  let trailers = ($last | is-not-empty) and ($last | all {|line| $line =~ '^[A-Za-z][A-Za-z0-9-]*: ' })
  if $trailers { $"($body)\nDeliver: auto\n" } else { $"($body)\n\nDeliver: auto\n" }
}

# What the queue is doing with `change`, as one line, and whether it failed
# it: queued, in the train about to start, or in the train being gated.
def queue-progress [status: any, change: string, pushed: string] {
  if $status == null { return { line: "queue unreachable; waiting for main", failed: null } }
  let failed = ($status.failed? | default [] | where {|f| ($f.change | str starts-with $change) and $f.sha == $pushed } | get -o 0)
  if $failed != null { return { line: "failed", failed: $failed } }
  let train = ($status.train? | default null)
  if $train != null and ($train.changes? | default [] | any {|c| $c | str starts-with $change }) {
    let others = ($train.changes | length) - 1
    let gate = (try { gate-run $train.top } catch { null })
    let gated = if $gate == null { "stacked; waiting for the gate" } else { $"gate ($gate.status): ($gate.url)" }
    let with = if $others == 0 { "alone" } else { $"with ($others) other change(if $others == 1 { '' } else { 's' })" }
    return { line: $"in a train ($with), ($gated)", failed: null }
  }
  if ($status.next? | default [] | any {|m| $m.change? | default '' | str starts-with $change }) {
    return { line: "starting its train", failed: null }
  }
  let state = if ($status.paused? | default false) { "queued; the queue is paused" } else if ($status.running? | default false) { "queued behind the train being delivered" } else { "queued" }
  { line: $state, failed: null }
}

# The queue rebases a stack onto main under the same change IDs, so the
# commits here are left behind. Move an empty working copy onto trunk() and
# abandon them, unless other work builds on them.
def tidy-workspace [repo: path, changes: list<string>] {
  let ids = ($changes | each {|c| 'change_id(' + $c + ')' } | str join ' | ')
  let old = $"\(($ids)\) ~ ::trunk\(\)"
  if (jj-lines $repo $old 'commit_id' | is-empty) { return }
  if (jj-lines $repo $"@ & empty\(\) & children\(($old)\)" 'commit_id' | is-not-empty) {
    jj-at $repo rebase -r '@' -d 'trunk()' | ignore
  }
  let built_on = (jj-lines $repo $"children\(($old)\) ~ \(($old)\)" 'change_id.short()')
  if ($built_on | is-not-empty) {
    print $"Left the delivered changes' old commits here: ($built_on | str join ', ') build on them."
    return
  }
  jj-at $repo abandon $old | ignore
}

# Put a jj change, with the stack beneath it, in the delivery queue on the
# queue host and wait until main holds it. The queue stacks it with whatever
# else is ready, gates the stack once, and moves main to it, so deliveries
# never race and no gate judges an outdated main. This adds the trailer
# `Deliver: auto` to the change's description, pushes it as its push-*
# bookmark, and asks the queue to take it without its quiet period.
def main [
  --repo: path = "."             # The jj workspace the change is in
  --rev: string                  # The change to deliver, with its stack
  --no-wait                      # Submit it and return
  --timeout: duration = 6hr      # How long to wait for main to hold it
  --poll: duration = 20sec
] {
  if $rev == null { error make --unspanned { msg: "Name the change to deliver: luvus-deliver --rev REV" } }
  jj-at $repo git fetch --remote origin | ignore
  let targets = (jj-lines $repo $rev 'commit_id')
  if ($targets | length) != 1 {
    error make --unspanned { msg: $"--rev ($rev) names ($targets | length) revisions; name one change." }
  }
  let first_target = ($targets | first)
  let change = (jj-lines $repo $first_target 'change_id' | first)
  let stack = $"trunk\(\)..($first_target)"
  if (jj-lines $repo $stack 'commit_id' | is-empty) {
    print $"($rev) is already in trunk\(\); nothing to deliver."
    return
  }
  let undescribed = (jj-lines $repo $"\(($stack)\) & description\(exact:\"\"\)" 'change_id.short()')
  if ($undescribed | is-not-empty) {
    error make --unspanned { msg: $"Describe these changes first \(`jj describe -r ID -m MESSAGE`\): ($undescribed | str join ', ')" }
  }
  let conflicted = (jj-lines $repo $"\(($stack)\) & conflicts\(\)" 'change_id.short()')
  if ($conflicted | is-not-empty) {
    error make --unspanned { msg: $"Resolve the conflicts in ($conflicted | str join ', ') first." }
  }
  let changes = (jj-lines $repo $stack 'change_id')
  let description = (jj-at $repo log --no-graph -r $first_target -T 'description')
  let wanted = (with-trailer $description)
  if $wanted != $description {
    jj-at $repo describe -r $first_target -m $wanted | ignore
  }
  # Describing rewrote the commit; an earlier push may still show the old one.
  let rewritten = (jj-lines $repo $"latest\(change_id\(($change)\) ~ ::remote_bookmarks\(remote=exact:\"origin\"\)\)" 'commit_id')
  let top = if ($rewritten | is-empty) { $first_target } else { $rewritten | first }
  jj-at $repo git push --remote origin --change $top | ignore
  let template = (jj-at $repo config get templates.git_push_bookmark | str trim)
  let bookmark = (jj-lines $repo $top $template | first)
  let pushed = (jj-lines $repo $"present\(($bookmark)@origin\)" 'commit_id' | get -o 0)
  if $pushed != $top {
    error make --unspanned { msg: $"($bookmark) on the knot is ($pushed | default 'missing'), not ($top | str substring 0..11); submit it again." }
  }
  let short = ($change | str substring 0..7)
  delivery-progress queue $"submitted ($short) at ($top | str substring 0..11) as ($bookmark)" working
  let asked = (queue submit $change)
  if $asked.exit_code != 0 {
    print $"The queue did not take it at once \(($asked.stderr | str trim | lines | last 1 | get -o 0 | default '')\); its next pass finds it after the quiet period."
  }
  if $no_wait { return }

  let deadline = ((date now) + $timeout)
  mut previous = ""
  loop {
    jj-at $repo git fetch --remote origin | ignore
    let landed = (jj-lines $repo $"change_id\(($change)\) & ::trunk\(\)" 'commit_id')
    if ($landed | is-not-empty) {
      let sha = ($landed | first)
      delivery-progress queue $"delivered: main holds ($short) at ($sha | str substring 0..11)" done
      try { tidy-workspace $repo $changes } catch {|err| print $"Could not tidy the workspace: ($err.msg)" }
      # What each host needs now, as a delivery reports it.
      let root = (main-checkout $repo)
      ^git -C $root fetch --quiet origin main
      let rev = (^git -C $root rev-parse origin/main | str trim)
      try { print (steps-summary (host-steps $root $rev (den-reach $root $rev)) $rev) } catch {|err| print $"Could not work out what each host needs: ($err.msg); run `luvus-deliver hosts`." }
      return
    }
    let progress = (queue-progress (queue-status) $change $top)
    if $progress.failed != null {
      delivery-progress queue $"failed: ($progress.failed.error? | default 'see autodeliver log')" error
      error make --unspanned { msg: $"The queue could not deliver ($short): ($progress.failed.error? | default 'see `autodeliver log` on the queue host'). Fix it and run luvus-deliver --rev again." }
    }
    if $progress.line != $previous {
      delivery-progress queue $progress.line working
      $previous = $progress.line
    }
    if (date now) > $deadline {
      error make --unspanned { msg: $"Timed out after ($timeout) waiting for main to hold ($short): ($progress.line)." }
    }
    sleep $poll
  }
}

# Push main to the GitHub mirror, when this checkout has one. The knot is
# the trunk and GitHub only a read-only mirror of main; a failed mirror push
# is reported and undoes nothing.
def mirror-main [root: string, sha: string] {
  let remotes = (^git -C $root remote | lines)
  if "github" not-in $remotes { return }
  let pushed = (^git -C $root push --quiet github $"($sha):refs/heads/main" | complete)
  if $pushed.exit_code == 0 {
    print "Mirrored main to GitHub."
  } else {
    print $"Could not mirror main to GitHub: ($pushed.stderr | str trim | lines | last 1 | get -o 0 | default '')"
  }
}
