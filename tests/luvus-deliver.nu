# luvus-deliver's risk classification and mitigations, on a throwaway
# repository with a bare origin, a fixture of what tools/den-reach.nix
# returns, and fixtures of what the spindle reports, so nothing reaches the
# knot or the spindle:
#   nu --no-config-file tests/luvus-deliver.nu tools/luvus-deliver.nu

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
  # The deliveries below report progress to PST_FILE; one inherited from a
  # job-log job would put the fixtures' gate runs in that job's status.
  if 'PST_FILE' in $env { hide-env PST_FILE }
  let script = ($script | path expand)
  let tmp = (mktemp --directory)
  $env.GIT_AUTHOR_NAME = "check"
  $env.GIT_AUTHOR_EMAIL = "check@localhost"
  $env.GIT_COMMITTER_NAME = "check"
  $env.GIT_COMMITTER_EMAIL = "check@localhost"
  mut failures = []

  # What den-reach.nix would say of a fleet of a workstation and a server
  # that share the shell home.
  let den = ($tmp | path join den.json)
  {
    systems: { asus: [base workstation], homelab: [base homelab-platform], spare: [base workstation] }
    homes: { "schlich@asus": [user-shell], "schlich@homelab": [user-shell] }
    deployed: [asus homelab]
    risks: { base: medium, workstation: medium, homelab-platform: high, user-shell: null }
    canaries: { homelab: "ssh://homelab:2222" }
    destinations: { asus: asus, homelab: "ssh://homelab:2222", spare: spare }
  } | to json | save $den
  # What main builds for each host, and what each runs, in place of
  # evaluating the flake and asking the hosts: asus runs an older system with
  # main's home, and homelab, the canary, already runs main, which the
  # staged switch rebuilt under a label ending in the evaluated path's hash.
  let closures = ($tmp | path join closures.json)
  {
    asus: { system: "/nix/store/aaa2-nixos-system-asus", homes: { "schlich@asus": "/nix/store/home-2" } }
    homelab: { system: "/nix/store/hhh2-nixos-system-homelab", homes: {} }
  } | to json | save $closures
  let generations = ($tmp | path join generations.json)
  {
    asus: { system: { generation: 5, path: "/nix/store/aaa1-nixos-system-asus", staged: false }, home: { path: "/nix/store/home-2" } }
    homelab: { system: { generation: 9, path: "/nix/store/xyz9-nixos-system-homelab-26.11-hhh2", staged: false }, home: { path: "/nix/store/embedded" } }
  } | to json | save $generations
  let ledger = ($tmp | path join risk.jsonl)
  # What each host's boot loaders keep, in place of evaluating them.
  let loaders = ($tmp | path join loaders.json)
  let set_loaders = {|limit| { asus: [{ loader: limine, enable: true, limit: $limit } { loader: grub, enable: false, limit: 100 }] } | to json | save --force $loaders }
  do $set_loaders null

  let origin = ($tmp | path join origin.git)
  let repo = ($tmp | path join repo)
  ^git init --quiet --bare $origin
  ^git init --quiet -b main $repo
  let write = {|path: string, text: string|
    let file = ($repo | path join $path)
    mkdir ($file | path dirname)
    $text | save --force $file
  }
  let commit = {|message: string|
    ^git -C $repo add --all
    ^git -C $repo commit --quiet -m $message
    ^git -C $repo rev-parse HEAD | str trim
  }
  do $write "den/aspects/platforms.nix" "{ ... }:\n{\n  den.aspects.homelab-platform = {\n    nixos.imports = [ ../../modules/nixos/service.nix ];\n  };\n  den.aspects.workstation = {\n    nixos.imports = [ ../../modules/nixos/desktop.nix ];\n  };\n}\n"
  do $write "den/aspects/users/shell.nix" "{ ... }:\n{\n  den.aspects.user-shell.homeManager.imports = [ ../../../modules/programs/shell.nix ];\n}\n"
  do $write "modules/nixos/service.nix" "{ imports = [ ./service-helper.nix ]; }\n"
  do $write "modules/nixos/service-helper.nix" "{ services.example.enable = true; }\n"
  do $write "modules/nixos/desktop.nix" "{ programs.niri.enable = true; }\n"
  do $write "modules/programs/shell.nix" "{ imports = [ ./tool.nix ]; programs.nushell.enable = true; }\n"
  do $write "modules/programs/tool.nix" "{ inputs, ... }: { home.packages = [ inputs.tool.packages.default ]; }\n"
  do $write "docs/guide.md" "# Guide\n"
  # An age file's header names each recipient; GPxkSA is the tag of the
  # declared key, so the first file is encrypted as declared.
  let admin = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINJRdPuDm1hX5iOgHNl63aUVPIUvkMhAFlBaoxOiSPEA"
  let age = {|tags: list, body: string|
    ["age-encryption.org/v1" ...($tags | each {|tag| $"-> ssh-ed25519 ($tag) c2hhcmVk\nYm9keQ" }) "-> x-grease abc\nZ3JlYXNl" $"--- bWFj\n($body)"] | str join "\n"
  }
  do $write "secrets/secrets.nix" $"{\n  \"token.age\".publicKeys = [ \"($admin)\" ];\n}\n"
  do $write "secrets/token.age" (do $age [GPxkSA] "v1")
  # The spindle's gate workflow, run on the pushes of `branches`.
  let gate_yml = {|branches: list|
    {
      when: [{ event: [push manual], branch: $branches } { event: [pull_request], branch: [main] }]
      engine: microvm
      image: nixos
      steps: [{ name: gateChecks, command: "nix-fast-build --flake .#gateChecks.x86_64-linux" }]
    } | to yaml
  }
  do $write ".tangled/workflows/gate.yml" (do $gate_yml ["luvus/*" "gate/*"])
  # What the spindle reports for a delivered commit: the gate failed, or
  # passed. Until a case says otherwise it failed, so a delivery that gets
  # past its mitigations pushes the branch and stops there.
  let pipeline = {|status: string|
    [{ id: "7", commit: "fixture", createdAt: "2026-01-01T00:00:00Z", workflows: [
      { id: "gate.yml", name: "gate.yml", status: $status, startedAt: "2026-01-01T00:00:00Z", finishedAt: "2026-01-01T00:10:00Z" }
      { id: "checkmate.yml", name: "checkmate.yml", status: failed }
    ] }] | to json
  }
  let gate_failed = ($tmp | path join gate-failed.json)
  do $pipeline failed | save $gate_failed
  let gate_passed = ($tmp | path join gate-passed.json)
  do $pipeline success | save $gate_passed
  let lock = {|rev: string|
    { nodes: { root: { inputs: { nixpkgs: nixpkgs, tool: tool } }, nixpkgs: { locked: { rev: a } }, tool: { locked: { rev: $rev } } }, root: root, version: 7 } | to json
  }
  do $write "flake.lock" (do $lock "b")
  let main_sha = (do $commit "base")
  ^git -C $repo remote add origin $origin
  ^git -C $repo push --quiet origin main

  # Each case is one commit on main, delivered as luvus/integration.
  let case = {|name: string, edits: record|
    ^git -C $repo checkout --quiet -B $"case-($name)" main
    for edit in ($edits | transpose path text) {
      do $write $edit.path $edit.text
    }
    let head = (do $commit $name)
    ^git -C $repo branch --quiet --force luvus/integration $head
    $head
  }
  let run = {|args: list|
    with-env {
      HOME: $tmp
      LUVUS_DELIVER_DEN: $den
      LUVUS_DELIVER_LEDGER: $ledger
      LUVUS_DELIVER_LOADERS: $loaders
      LUVUS_DELIVER_CLOSURES: ($env.LUVUS_DELIVER_CLOSURES? | default $closures)
      LUVUS_DELIVER_GENERATIONS: ($env.LUVUS_DELIVER_GENERATIONS? | default $generations)
      LUVUS_DELIVER_GATE: gate
      LUVUS_DELIVER_PIPELINES: ($env.LUVUS_DELIVER_PIPELINES? | default $gate_failed)
      USER: schlich
      LUVUS_DELIVER_HOST: ($env.LUVUS_DELIVER_HOST? | default "builder")
    } { ^$nu.current-exe --no-config-file $script ...$args | complete }
  }
  let verdict = {||
    let result = (do $run [risk --repo $repo --json])
    if $result.exit_code == 0 { $result.stdout | from json } else { { risk: error, error: $result.stderr } }
  }

  do $case docs { "docs/guide.md": "# Guide\n\nMore words.\n" } | ignore
  let docs = (do $verdict)
  $failures = ($failures | append (expect "documentation alone is low risk" [$docs.risk $docs.hosts $docs.reasons] [low [] []]))

  do $case service { "modules/nixos/service-helper.nix": "{ services.example.enable = false; }\n" } | ignore
  let service = (do $verdict)
  $failures = ($failures | append (expect "a module reaches its host through the module that imports it" [$service.risk $service.hosts ($service.files | where path == "modules/nixos/service-helper.nix" | get 0.systems)] [medium [homelab] [homelab]]))
  $failures = ($failures | append (expect "a file carries the policy risk of what it reaches" ($service.files | get 0.policy_risk) high))

  do $case comment { "modules/nixos/service-helper.nix": "{\n  # Example.\n  services.example.enable = true;\n}\n" } | ignore
  let comment = (do $verdict)
  $failures = ($failures | append (expect "a comment and layout edit reaches no host" [$comment.risk ($comment.files | get 0.layout_only)] [low true]))

  do $case shell { "modules/programs/shell.nix": "{ imports = [ ./tool.nix ]; programs.nushell.enable = false; }\n" } | ignore
  let shell = (do $verdict)
  $failures = ($failures | append (expect "a small change to several hosts needs no approval" [$shell.risk $shell.hosts] [medium [asus homelab]]))

  do $case server { "modules/nixos/service.nix": "{ imports = [ ./service-helper.nix ]; services.other.enable = true; }\n" } | ignore
  let server = (do $verdict)
  $failures = ($failures | append (expect "high-risk configuration on one host needs no approval" [$server.risk ($server.reasons | is-empty)] [medium true]))

  do $case lock { "flake.lock": (do $lock "c") } | ignore
  let locked = (do $verdict)
  $failures = ($failures | append (expect "a flake.lock update reaches the hosts that use the input" [$locked.risk $locked.inputs $locked.hosts] [medium [tool] [asus homelab]]))

  # Inputs grouped in flakes under lib/inputs keep the names modules use:
  # moving one into a group updates nothing, and updating it there names it.
  let grouped = {
    nodes: {
      root: { inputs: { system: inputs-system, terminal: inputs-terminal } }
      inputs-system: { inputs: { nixpkgs: nixpkgs }, locked: { path: "./lib/inputs/system", type: path }, parent: [] }
      inputs-terminal: { inputs: { shell: inputs-terminal-shell }, locked: { path: "./lib/inputs/terminal", type: path }, parent: [] }
      inputs-terminal-shell: { inputs: { tool: tool }, locked: { path: "./shell", type: path }, parent: [terminal] }
      nixpkgs: { locked: { rev: a } }
      tool: { inputs: { nixpkgs: [system nixpkgs] }, locked: { rev: d } }
    }
    root: root
    version: 7
  } | to json
  do $case grouped-lock { "flake.lock": $grouped } | ignore
  let regrouped = (do $verdict)
  $failures = ($failures | append (expect "an input updated inside a group is named as modules name it" [$regrouped.inputs $regrouped.hosts] [[tool] [asus homelab]]))

  do $case secret { "secrets/token.age": (do $age [GPxkSA] "v2") } | ignore
  let secret = (do $verdict)
  $failures = ($failures | append (expect "a secret is mitigated by checking its recipients" [$secret.risk ($secret.mitigations | get id)] [high [secret-recipients]]))
  do $case gate { "tools/luvus-deliver.nu": "def main [] { }\n" } | ignore
  let gate = (do $verdict)
  $failures = ($failures | append (expect "a change to the classifier is judged by it too" [$gate.risk ($gate.mitigations | get id)] [high [classifier-stricter]]))
  do $case hardware { "hosts/asus/hardware-configuration.nix": "{ fileSystems.\"/\".device = \"/dev/sda\"; }\n" } | ignore
  let hardware = (do $verdict)
  $failures = ($failures | append (expect "a host's own files are mitigated by its boot menu and the canary" [$hardware.risk ($hardware.mitigations | get id) ($hardware.mitigations | where id == boot-rollback | get 0.hosts)] [high [boot-rollback canary-first] [asus]]))

  # Delivering: a high-risk delivery never waits for approval. Mitigations
  # that judge the commit run before the push, and a failed one stops the
  # delivery with nothing pushed. Past the push, the spindle reports the gate
  # failed, so these runs end there with main where it was.
  let pushed = {||
    let found = (^git -C $origin rev-parse --verify --quiet refs/heads/luvus/integration | complete)
    let sha = ($found.stdout | str trim)
    if $found.exit_code == 0 { ^git -C $origin update-ref -d refs/heads/luvus/integration }
    $sha
  }
  let deliver = {|name: string, edits: record|
    let head = (do $case $name $edits)
    let result = (do $run [land --repo $repo])
    { head: $head, result: $result, pushed: (do $pushed) }
  }
  let rekeyed = (do $deliver unrekeyed { "secrets/token.age": (do $age [JgP3tw] "v3") })
  $failures = ($failures | append (expect "a secret not encrypted to its declared keys stops before pushing" [($rekeyed.result.stderr | str contains "secret-recipients failed") ($rekeyed.result.stdout | str contains "rekey it with agenix") $rekeyed.pushed] [true true ""]))
  let undeclared = (do $deliver undeclared { "secrets/other.age": (do $age [GPxkSA] "x") })
  $failures = ($failures | append (expect "an undeclared secret stops before pushing" [($undeclared.result.stdout | str contains "secrets/other.age is not declared") $undeclared.pushed] [true ""]))
  let rekey = (do $deliver rekeyed { "secrets/token.age": (do $age [GPxkSA] "v4") })
  $failures = ($failures | append (expect "a secret encrypted to its declared keys is pushed without approval" $rekey.pushed $rekey.head))

  let ungated = (do $deliver ungated { ".tangled/workflows/gate.yml": (do $gate_yml ["main"]) })
  $failures = ($failures | append (expect "a branch the gate does not run on is refused before pushing" [($ungated.result.stderr | str replace --all --regex '\s*\n\s*\|?\s*' ' ' | str contains "does not run on luvus/integration") $ungated.pushed] [true ""]))
  let unjj = (do $deliver unjj { ".tangled/workflows/gate.yml": (do $gate_yml ["luvus/*" "push-*"]) })
  $failures = ($failures | append (expect "a gate that skips the deliveries' gate/* refs stops before pushing" [($unjj.result.stdout | str contains "no longer runs on every push of gate/") $unjj.pushed] [true ""]))
  let regated = (do $deliver regated { ".tangled/workflows/gate.yml": (do $gate_yml ["luvus/**" "gate/*" "main"]) })
  $failures = ($failures | append (expect "a gate that still runs on gate/* is pushed without approval" [($regated.result.stdout | str contains "✓ gate-guarantees") $regated.pushed] [true $regated.head]))

  do $set_loaders 1
  let short_menu = (do $deliver short-menu { "hosts/asus/hardware-configuration.nix": "{ fileSystems.\"/\".device = \"/dev/sdb\"; }\n" })
  $failures = ($failures | append (expect "a host change that leaves too short a boot menu stops before pushing" [($short_menu.result.stdout | str contains "keeps only 1 generations") $short_menu.pushed] [true ""]))
  do $set_loaders null
  let hardware_ok = (do $deliver hardware-ok { "hosts/asus/hardware-configuration.nix": "{ fileSystems.\"/\".device = \"/dev/sdc\"; }\n" })
  $failures = ($failures | append (expect "a host change with a full boot menu is pushed without approval" $hardware_ok.pushed $hardware_ok.head))

  let broken = (do $deliver broken-classifier { "tools/luvus-deliver.nu": "def main [] { }\n" })
  $failures = ($failures | append (expect "a classifier that cannot judge its own delivery stops before pushing" [($broken.result.stderr | str contains "classifier-stricter failed") $broken.pushed] [true ""]))
  let working = (do $deliver working-classifier { "tools/luvus-deliver.nu": (open --raw $script) })
  $failures = ($failures | append (expect "a classifier that judges its own delivery is pushed without approval" [($working.result.stdout | str contains "✓ classifier-stricter") $working.pushed] [true $working.head]))

  let low = (do $deliver low { "docs/guide.md": "# Guide\n\nLast words.\n" })
  $failures = ($failures | append (expect "a low-risk delivery is pushed" $low.pushed $low.head))
  $failures = ($failures | append (expect "a failed gate leaves main where it was and names the run" [
    ($low.result.exit_code != 0) ($low.result.stderr | str contains "workflow ended failed") ($low.result.stdout | str contains "spindle/gate · failed after 600 sec") ($low.result.stdout | str contains "/pipelines/7/workflow/gate") (^git -C $origin rev-parse main | str trim)
  ] [true true true true $main_sha]))
  let entries = (open --raw $ledger | lines | each { from json })
  $failures = ($failures | append (expect "the ledger keeps how each delivery's mitigations ended" ($entries | where head == $rekeyed.head | get 0 | select risk stage) { risk: high, stage: mitigation-failed }))
  $failures = ($failures | append (expect "the ledger names each mitigation's outcome" ($entries | where head == $rekey.head | get 0.outcomes | select id ok) [[id ok]; [secret-recipients true]]))

  # Past the gate, which the spindle now reports as passed (a report-only
  # workflow that failed beside it changes nothing), a delivery moves main
  # on the remote and the local main that luvus starts board tasks from.
  $env.LUVUS_DELIVER_PIPELINES = $gate_passed
  let bin = ($tmp | path join bin)
  mkdir $bin
  # A Rex stub, so no case reaches the real Rex server. It lists REX_HOSTS
  # as its hosts, fails to connect when REX_DOWN is set, and otherwise runs
  # a session's command through the ssh stub, interleaving stderr and
  # hard-wrapping the screen at 80 columns as a terminal capture would. It
  # logs each session it starts and kills to REX_LOG.
  let rex_screen = ($tmp | path join rex-screen)
  [
    "#!/bin/sh"
    "while :; do case \"$1\" in -S|--timeout) shift 2 ;; *) break ;; esac; done"
    "sub=\"$1\"; shift"
    "case \"$sub\" in"
    "  hosts) if [ -n \"$REX_HOSTS\" ]; then printf '{\"hosts\":[{\"host\":{\"label\":\"%s\"}}]}' \"$REX_HOSTS\"; else echo '{\"hosts\":[]}'; fi ;;"
    "  new)"
    "    if [ -n \"$REX_DOWN\" ]; then echo new-failed >> \"$REX_LOG\"; echo 'Error: dial tcp: connection refused' >&2; exit 1; fi"
    "    echo new >> \"$REX_LOG\""
    "    while [ \"$1\" != -- ]; do shift; done; shift"
    "    script=\"$3\"; name=\"$4\"; shift 4"
    $"    { echo 'Last login: noise before the command'; sh -c \"$script\" \"$name\" '($bin)/ssh' rex \"$@\"; } > '($rex_screen)' 2>&1"
    $"    echo $? > '($rex_screen).code'"
    "    echo '{\"session_id\":\"session:stub\",\"initial_windows\":[{\"block_ids\":[\"block:stub\"]}]}' ;;"
    $"  wait) printf '{\"exit_code\":%s}\\n' \"$\(cat '($rex_screen).code'\)\" ;;"
    $"  capture) fold -w 80 '($rex_screen)' ;;"
    "  kill) echo kill >> \"$REX_LOG\" ;;"
    "esac"
  ] | str join "\n" | save ($bin | path join rex)
  ^chmod +x ($bin | path join rex)
  let rex_log = ($tmp | path join rex.log)
  $env.REX_LOG = $rex_log
  # A honeycomb stub records what the delivery asks it to prune, and where,
  # and deletes PRUNE_DELETES, as pruning deletes a delivered task's worktree.
  let pruned = ($tmp | path join pruned)
  [
    "#!/bin/sh"
    $"echo \"$PWD $*\" > '($pruned)'"
    "[ -n \"$PRUNE_DELETES\" ] && rm -rf \"$PRUNE_DELETES\""
    "echo 'stub: pruned'"
  ] | str join "\n" | save ($bin | path join honeycomb)
  ^chmod +x ($bin | path join honeycomb)
  let shipped = (do $case shipped { "docs/guide.md": "# Guide\n\nShipped.\n" })
  let path = ($env.PATH | each {|p| $p | split row (char esep) } | flatten | prepend $bin)
  let spindle_pst = ($tmp | path join spindle-pst.jsonl)
  let delivered = (with-env { PATH: $path, PST_FILE: $spindle_pst } { do $run [land --repo $repo] })
  $failures = ($failures | append (expect "a delivery fast-forwards main and the local main tasks start from" [(^git -C $origin rev-parse main | str trim) (^git -C $repo rev-parse main | str trim)] [$shipped $shipped]))
  let spindle_reports = (if ($spindle_pst | path exists) { open --raw $spindle_pst | lines | each { from json } | select id state msg } else { [] })
  $failures = ($failures | append (expect "a spindle delivery writes gate progress to PST_FILE" [
    ($spindle_reports | length)
    ($spindle_reports | get -o 0.id)
    ($spindle_reports | get -o 0.state)
    (($spindle_reports | get -o 0.msg | default "") | str contains "success after 600 sec")
  ] [1 "spindle/gate" done true]))
  $failures = ($failures | append (expect "once main moves, a delivery prunes what main holds in the repository" (if ($pruned | path exists) { open --raw $pruned | str trim } else { "" }) $"(^git -C $repo rev-parse --show-toplevel | str trim) prune --yes"))

  # Once main moves, the delivery says what each deployed host needs and
  # the command that applies it, which names the host.
  let said = ($delivered.stdout | lines | each { str trim })
  $failures = ($failures | append (expect "a delivery ends with each host's next step" [
    ($said | any {|line| $line =~ '^asus\s+needs its system → system-switch asus --with-home$' })
    ($said | any {|line| $line =~ '^homelab\s+up to date \(generation 9\)$' })
  ] [true true]))
  let steps = {|file: string|
    let result = (with-env { LUVUS_DELIVER_GENERATIONS: $file } { do $run [hosts --repo $repo --json] })
    if $result.exit_code == 0 { $result.stdout | from json | select host state needs command } else { $result.stderr }
  }
  let behind = ($tmp | path join behind.json)
  {
    homelab: { system: { generation: 8, path: "/nix/store/xyz8-nixos-system-homelab-26.11-hhh1", staged: false } }
  } | to json | save $behind
  $failures = ($failures | append (expect "a canary behind main gets no command, and an unreachable host keeps its command" (do $steps $behind) [
    { host: asus, state: unreachable, needs: [], command: "system-switch asus --with-home" }
    { host: homelab, state: behind, needs: [system], command: null }
  ]))
  let home_behind = ($tmp | path join home-behind.json)
  {
    asus: { system: { generation: 6, path: "/nix/store/aaa2-nixos-system-asus", staged: false }, home: { path: "/nix/store/home-1" } }
    homelab: { system: { generation: 9, path: "/nix/store/xyz9-nixos-system-homelab-26.11-hhh2", staged: false } }
  } | to json | save $home_behind
  $failures = ($failures | append (expect "a standalone home behind main needs the same command" (do $steps $home_behind | get 0) { host: asus, state: behind, needs: [home], command: "system-switch asus --with-home" }))

  # The closures come from evaluating the flake. On a workstation `nix` is
  # iets, whose fetchTarball cannot unpack the zip Den fetches, so every
  # evaluation goes to the real Nix: a nix stub that fails as iets did
  # (2026-12-05) unless IETS_NIX_FALLBACK=always answers with the closures.
  [
    "#!/bin/sh"
    "if [ \"$IETS_NIX_FALLBACK\" != always ]; then"
    "  echo \"error: cannot unpack input 'type=tarball&url=https://example/x.zip': cannot read the tarball\" >&2"
    "  exit 1"
    "fi"
    $"cat '($closures)'"
  ] | str join "\n" | save ($bin | path join nix)
  ^chmod +x ($bin | path join nix)
  let evaluated = (with-env { PATH: $path, LUVUS_DELIVER_CLOSURES: "" } { do $steps $generations })
  rm ($bin | path join nix)
  $failures = ($failures | append (expect "the hosts' closures are evaluated by the real Nix, not iets" $evaluated [
    { host: asus, state: behind, needs: [system], command: "system-switch asus --with-home" }
    { host: homelab, state: current, needs: [], command: null }
  ]))

  # Pruning runs last and never from under the delivery. A task worktree on
  # the delivered commit is what pruning deletes; on 2026-12-04 it was the
  # delivery's own working directory, and every step after it failed.
  let repo_top = (^git -C $repo rev-parse --show-toplevel | str trim)
  let task_worktree = {|name: string|
    let head = (do $case $name { "docs/guide.md": $"# Guide\n\n($name)\n" })
    let wt = ($tmp | path join $"wt-($name)")
    ^git -C $repo worktree add --quiet -b $"task-($name)" $wt $head
    rm --force $pruned
    { head: $head, wt: $wt }
  }
  let stage_of = {|head: string| open --raw $ledger | lines | each { from json } | where head == $head | last | get stage }
  let inside = (do $task_worktree from-task)
  let in_task = (with-env { PATH: $path, PRUNE_DELETES: $inside.wt } { do { cd $inside.wt; do $run [land --repo $inside.wt] } })
  $failures = ($failures | append (expect "a delivery started in a worktree main holds keeps it and leaves pruning for later" [
    $in_task.exit_code ($in_task.stdout | str contains "Left pruning for later") ($inside.wt | path exists) ($pruned | path exists) (do $stage_of $inside.head) (^git -C $origin rev-parse main | str trim)
  ] [0 true true false delivered $inside.head]))
  let outside = (do $task_worktree from-main)
  let from_main = (with-env { PATH: $path, PRUNE_DELETES: $outside.wt } { do { cd $repo; do $run [land --repo $outside.wt] } })
  let printed = ($from_main.stdout | lines | enumerate)
  let report_at = ($printed | where {|l| $l.item | str starts-with "What each host needs" } | get -o 0.index)
  let pruned_at = ($printed | where {|l| $l.item | str contains "stub: pruned" } | get -o 0.index)
  # Nushell restores a script's starting directory when main returns. A
  # delivery started in a worktree that pruning deletes anyway must still
  # end well: main keeps the main checkout as its directory.
  let side = ($tmp | path join wt-side)
  ^git -C $repo worktree add --quiet -b task-side $side main
  "side\n" | save ($side | path join side.txt)
  ^git -C $side add side.txt
  ^git -C $side commit --quiet -m side
  let side_head = (do $case side-delivery { "docs/guide.md": "# Guide\n\nSide.\n" })
  let from_side = (with-env { PATH: $path, PRUNE_DELETES: $side } { do { cd $side; do $run [land --repo $side] } })
  $failures = ($failures | append (expect "a delivery whose starting worktree pruning deletes still ends well" [
    $from_side.exit_code ($from_side.stderr | str contains "non-existent directory") (do $stage_of $side_head) ($side | path exists)
  ] [0 false delivered false]))
  $failures = ($failures | append (expect "a delivery from the main checkout prunes the task's worktree last, after reporting each host" [
    $from_main.exit_code (do $stage_of $outside.head) ($report_at != null and $pruned_at != null and $report_at < $pruned_at) (if ($pruned | path exists) { open --raw $pruned | str trim } else { "" }) ($outside.wt | path exists)
  ] [0 delivered true $"($repo_top) prune --yes" false]))

  # canary-first: once main moves, the delivery waits for the canary, which
  # an ssh stub answers from CANARY_REVERTED and CANARY_RAN.
  [
    "#!/bin/sh"
    "for arg; do last=\"$arg\"; case \"$arg\" in deploy-reverts) cmd=reverts ;; generation) cmd=generation ;; esac; done"
    "case \"$cmd\" in"
    "  reverts) if [ -n \"$CANARY_REVERTED\" ]; then printf '[{\"rev\":\"%s\",\"phase\":\"watch\",\"breached\":[\"settle\"],\"report\":\"/r.md\"}]' \"$CANARY_REVERTED\"; else echo '[]'; fi ;;"
    "  generation) printf '{\"system\":{\"generation\":9,\"staged\":false},\"source\":{\"rev\":\"%s\",\"matches_through\":null}}' \"$CANARY_RAN\" ;;"
    "esac"
  ] | str join "\n" | save ($bin | path join ssh)
  ^chmod +x ($bin | path join ssh)
  let canary = {|name: string, file: string, reverted: bool|
    let head = (do $case $name { $file: $"{ shared = \"($name)\"; }\n" })
    let result = (with-env { PATH: $path, CANARY_RAN: $head, CANARY_REVERTED: (if $reverted { $head } else { "" }) } { do $run [land --repo $repo --poll "1sec"] })
    { head: $head, result: $result, main: (^git -C $origin rev-parse main | str trim) }
  }
  let deployed = (do $canary canary-ok "hosts/shared.nix" false)
  $failures = ($failures | append (expect "a canary-first delivery finishes once the canary deployed it" [$deployed.result.exit_code ($deployed.result.stdout | str contains "✓ canary-first: homelab deployed") $deployed.main] [0 true $deployed.head]))
  let reverted = (do $canary canary-reverted "hosts/shared.nix" true)
  $failures = ($failures | append (expect "a canary that reverts the delivery fails it after main moved" [($reverted.result.exit_code != 0) ($reverted.result.stderr | str contains "Switch no other host to it") $reverted.main] [true true $reverted.head]))
  let stages = (open --raw $ledger | lines | each { from json } | where head in [$deployed.head $reverted.head] | where stage in [delivered canary-failed] | get stage)
  $failures = ($failures | append (expect "the ledger records how the canary ended" $stages [delivered canary-failed]))
  $failures = ($failures | append (expect "a canary Rex does not list is asked over ssh, without a Rex session" ($rex_log | path exists) false))

  # A canary that Rex lists is asked through Rex, which needs no Tailscale
  # SSH check, in a session it closes; ssh, which would refuse, is not used.
  let ssh_stub = (open --raw ($bin | path join ssh))
  # Tailscale SSH asking for its browser check, as on 2026-12-04: ssh fails
  # unless the Rex stub runs it.
  let ssh_check = (["#!/bin/sh" "[ \"$1\" = rex ] || { echo 'Tailscale SSH requires an additional check' >&2; exit 255; }"] | append ($ssh_stub | lines | skip 1) | str join "\n")
  let rex_case = {|name: string, extra: record, ssh_works: bool, args: list|
    rm --force $rex_log
    (if $ssh_works { $ssh_stub } else { $ssh_check }) | save --force ($bin | path join ssh)
    let head = (do $case $name { "hosts/shared.nix": $"{ shared = \"($name)\"; }\n" })
    let result = (with-env ({ PATH: $path, CANARY_RAN: $head, CANARY_REVERTED: "", REX_HOSTS: homelab } | merge $extra) { do $run [land --repo $repo --poll "1sec" ...$args] })
    { head: $head, result: $result, log: (if ($rex_log | path exists) { open --raw $rex_log | lines } else { [] }) }
  }
  let through_rex = (do $rex_case canary-rex {} false [])
  $failures = ($failures | append (expect "a canary Rex lists is asked through Rex, and each session is closed" [
    $through_rex.result.exit_code ($through_rex.result.stdout | str contains "✓ canary-first: homelab deployed") ($through_rex.log | where $it == new | length) ($through_rex.log | where $it == kill | length)
  ] [0 true 2 2]))
  let rex_down = (do $rex_case canary-rex-down { REX_DOWN: "1" } true [])
  $failures = ($failures | append (expect "a canary Rex cannot reach is asked over ssh instead" [
    $rex_down.result.exit_code ($rex_down.result.stdout | str contains "✓ canary-first: homelab deployed") ($rex_down.log | uniq)
  ] [0 true [new-failed]]))
  let neither = (do $rex_case canary-unreachable { REX_DOWN: "1" } false [--timeout "4sec"])
  $failures = ($failures | append (expect "a canary neither Rex nor ssh reaches is unreachable until the deadline" [
    ($neither.result.exit_code != 0) ($neither.result.stdout + $neither.result.stderr | str contains "unreachable, Rex could not reach homelab")
  ] [true true]))
  # luvus-deliver hosts asks a Rex host through Rex too.
  let hosts_rex = (with-env { PATH: $path, REX_HOSTS: homelab, CANARY_RAN: $neither.head, LUVUS_DELIVER_GENERATIONS: "" } {
    rm --force $rex_log
    do $run [hosts --repo $repo --json]
  })
  $failures = ($failures | append (expect "luvus-deliver hosts asks a Rex host through Rex" [
    ($hosts_rex.stdout | from json | where host == homelab | get 0.state) (open --raw $rex_log | lines | uniq)
  ] [behind [new kill]]))
  $ssh_stub | save --force ($bin | path join ssh)

  # Run on the canary itself, the delivery asks it directly: its own
  # generation and deploy-reverts, which the stub's ssh would refuse.
  for name in [deploy-reverts generation] {
    ["#!/bin/sh" $"exec ($bin)/ssh canary ($name) \"$@\""] | str join "\n" | save ($bin | path join $name)
    ^chmod +x ($bin | path join $name)
  }
  ["#!/bin/sh" "[ \"$1\" = canary ] || exit 255"] | append (open --raw ($bin | path join ssh) | lines | skip 1) | str join "\n" | save --force ($bin | path join ssh)
  let local = (with-env { LUVUS_DELIVER_HOST: homelab } { do $canary canary-local "hosts/shared.nix" false })
  $failures = ($failures | append (expect "a delivery run on the canary asks it directly" [$local.result.exit_code ($local.result.stdout | str contains "✓ canary-first: homelab deployed")] [0 true]))

  # A jj change delivered with --rev, from a colocated jj clone. On trunk()
  # it is pushed as its gate/* ref, gated, and becomes main, and the ref and
  # its push-* bookmark go; behind trunk() its stack is rebased first. A stack another
  # branch holds, or an undescribed change, is refused with main where it was.
  let jj_config = ($tmp | path join jj.toml)
  "[user]\nname = \"check\"\nemail = \"check@localhost\"\n" | save $jj_config
  $env.JJ_CONFIG = $jj_config
  let jjrepo = ($tmp | path join jj)
  ^jj --quiet git clone --colocate $origin $jjrepo
  let jj = {|args: list| ^jj -R $jjrepo ...$args | complete }
  let jj_change = {|name: string, base: string, message: any|
    do $jj ([new $base] ++ (if $message == null { [] } else { [-m $message] })) | ignore
    $"# ($name)\n" | save --force ($jjrepo | path join docs $"jj-($name).md")
    do $jj [log --no-graph -r @ -T change_id] | get stdout
  }
  let commit_of = {|change: string| do $jj [log --no-graph -r $change -T commit_id] | get stdout }
  let origin_main = {|| ^git -C $origin rev-parse main | str trim }
  let on_origin = {|ref: string| (^git -C $origin rev-parse --verify --quiet $"refs/heads/($ref)" | complete | get exit_code) == 0 }
  let deliver_rev = {|change: string| with-env { PATH: $path } { do $run [land --repo $jjrepo --rev $change] } }
  # An error as one line, however the error renderer wrapped it.
  let unwrapped = {|text: string| $text | str replace --all --regex '\s*\n\s*\|?\s*' ' ' }

  let landed = (do $jj_change on-trunk 'trunk()' "jj on trunk")
  let landed_bookmark = $"push-($landed | str substring 0..11)"
  let landed_gate = $"gate/($landed | str substring 0..11)"
  # As an agent does, push it for review first; only the gate ref is gated.
  do $jj [git push --change $landed] | ignore
  let landed_run = (do $deliver_rev $landed)
  $failures = ($failures | append (expect "a jj change on trunk() is pushed as its gate ref, becomes main, and its refs go" [
    $landed_run.exit_code ($landed_run.stdout | str contains $"Pushing ($landed_gate)") (do $origin_main) (do $on_origin $landed_gate) (do $on_origin $landed_bookmark)
  ] [0 true (do $commit_of $landed) false false]))

  let before = (do $origin_main)
  let behind = (do $jj_change behind 'trunk()-' "jj behind trunk")
  let behind_run = (do $deliver_rev $behind)
  $failures = ($failures | append (expect "a jj change behind trunk() is rebased onto it, then delivered" [
    $behind_run.exit_code (do $origin_main) (^git -C $origin rev-parse main~1 | str trim)
  ] [0 (do $commit_of $behind) $before]))

  let held = (do $jj_change held 'trunk()-' "a branch's own commit")
  ^git -C $jjrepo push --quiet origin $"(do $commit_of $held):refs/heads/luvus/held"
  let on_held = (do $jj_change on-held $held "jj on a held branch")
  let before = (do $origin_main)
  let held_run = (do $deliver_rev $on_held)
  $failures = ($failures | append (expect "a jj change on another branch's commits off trunk() is refused" [
    ($held_run.exit_code != 0) (do $unwrapped $held_run.stderr | str contains "other branches hold") (do $origin_main)
  ] [true true $before]))

  let undescribed = (do $jj_change undescribed 'trunk()' null)
  let undescribed_run = (do $deliver_rev $undescribed)
  $failures = ($failures | append (expect "an undescribed jj change is refused" [
    ($undescribed_run.exit_code != 0) (do $unwrapped $undescribed_run.stderr | str contains "Describe these changes first") (do $origin_main)
  ] [true true $before]))
  # `luvus-deliver --rev` submits to the queue and waits for main. A stub
  # autodeliver stands in for the queue host: `submit` lands the pushed
  # change by moving main to it, unless QUEUE_FAILS names a failure, which
  # `status --json` then reports for that commit.
  let queue_log = ($tmp | path join queue.log)
  let queue_status = ($tmp | path join queue-status.json)
  [
    "#!/bin/sh"
    $"echo \"$*\" >> '($queue_log)'"
    "case \"$1\" in"
    "  submit)"
    "    [ -n \"$QUEUE_FAILS\" ] && exit 0"
    "    ref=\"push-$(printf '%s' \"$2\" | cut -c1-12)\""
    $"    git -C '($origin)' update-ref refs/heads/main \"$\(git -C '($origin)' rev-parse \"refs/heads/$ref\"\)\" ;;"
    "  status)"
    $"    cat '($queue_status)' ;;"
    "esac"
  ] | str join "\n" | save --force ($bin | path join autodeliver)
  ^chmod +x ($bin | path join autodeliver)
  '{"failed": [], "expedite": []}' | save --force $queue_status
  let submit = {|change: string, extra: record| with-env ({ PATH: $path, LUVUS_DELIVER_QUEUE: local } | merge $extra) { do $run [--repo $jjrepo --rev $change --poll "1sec" --timeout "30sec"] } }

  let queued = (do $jj_change queued 'trunk()' "jj through the queue")
  let queued_run = (do $submit $queued {})
  let queued_desc = (do $jj [log --no-graph -r $"change_id\(($queued)\)" -T description] | get stdout)
  $failures = ($failures | append (expect "luvus-deliver --rev adds the trailer, submits the change, and waits until main holds it" [
    $queued_run.exit_code ($queued_desc | str contains "Deliver: auto") (open --raw $queue_log | str contains $"submit ($queued)") ($queued_run.stdout | str contains "delivered: main holds") (do $origin_main)
  ] [0 true true true (do $jj [log --no-graph -r $"change_id\(($queued)\) & ::trunk\(\)" -T commit_id] | get stdout)]))
  $failures = ($failures | append (expect "luvus-deliver --rev tidies the workspace once main holds the change" ($queued_run.stdout | str contains "Could not tidy") false))

  let refused = (do $jj_change refused 'trunk()' "jj the queue refuses")
  let refused_before = (do $origin_main)
  # The queue reports the pushed commit failed, once it is pushed.
  let refused_run = (with-env { QUEUE_FAILS: "1" } {
    job spawn {
      for _ in 1..60 {
        let sha = (^git -C $origin rev-parse --verify --quiet $"refs/heads/push-($refused | str substring 0..11)" | complete | get stdout | str trim)
        if $sha != "" {
          { failed: [{ change: $refused, sha: $sha, error: "it conflicts with main" }] } | to json | save --force $queue_status
          break
        }
        sleep 200ms
      }
    } | ignore
    do $submit $refused { QUEUE_FAILS: "1" }
  })
  $failures = ($failures | append (expect "luvus-deliver --rev stops when the queue fails the change, with main where it was" [
    ($refused_run.exit_code != 0) (do $unwrapped $refused_run.stderr | str contains "it conflicts with main") (do $origin_main)
  ] [true true $refused_before]))
  '{"failed": [], "expedite": []}' | save --force $queue_status

  hide-env JJ_CONFIG
  # The git cases below start from the repository's local main, which only
  # the jj clone's deliveries moved.
  ^git -C $repo fetch --quiet origin main:main

  # Started in the worktree that has the delivered branch checked out, as a
  # hand-run delivery from luvus's integration worktree is, it still prunes:
  # that worktree is never pruned. Last, since a checked-out branch cannot
  # be moved by the cases above.
  do $case from-integration { "docs/guide.md": "# Guide\n\nFrom integration.\n" } | ignore
  ^git -C $repo checkout --quiet --detach
  let integration_wt = ($tmp | path join wt-integration)
  ^git -C $repo worktree add --quiet $integration_wt luvus/integration
  rm --force $pruned
  let from_integration = (with-env { PATH: $path } { do { cd $integration_wt; do $run [land --repo $integration_wt] } })
  $failures = ($failures | append (expect "a delivery started in the integration worktree still prunes" [
    $from_integration.exit_code ($from_integration.stdout | str contains "Left pruning for later") ($pruned | path exists)
  ] [0 false true]))

  rm --recursive $tmp
  if ($failures | is-not-empty) {
    error make --unspanned { msg: $"($failures | length) luvus-deliver checks failed: ($failures | str join ', ')" }
  }
  print "All luvus-deliver checks passed."
}
