# luvus-rex: bridge Rex servers into Luvus as a sidebar dock, bar widget, and
# pane actions (modules/tooling/terminals/rex/luvus).
#
# Watches `rex events --all --json` for the local server and every remote host
# in dotfiles.rex.hosts, plus `luvus events` for server restarts, and pushes
# the rendered REX dock and bar widget to Luvus.
#
# Usage:
#   luvus-rex run --module DIR     daemon: link module, watch events, refresh
#   luvus-rex refresh [--force]    snapshot all Rex hosts and push dock + bar
#   luvus-rex snapshot             print raw snapshots from all hosts as JSON
#   luvus-rex render SNAP.json     render dock rows and bar content from JSON
#   luvus-rex command ACT TGT.json print the Nushell pane command for ACT
#   luvus-rex attach [--target J]  attach to a Rex block in a split Luvus pane
#   luvus-rex browse [--target J]  open rex-attach browser in a split Luvus pane
#   luvus-rex capture [--target J] capture a Rex block into a pager pane
#   luvus-rex forward [--target J] forward a Rex port/block in a split pane
#   luvus-rex close [--target J]   close a Rex block and refresh

const DEFAULT_CONFIG = '@config@'
const MODULE_ID = 'dotfiles.rex'
const DOCK_ID = 'rex'
const DOCK_TITLE = 'REX'
const BAR_ID = 'rex'
const SHELL_NAMES = ['nu' 'bash' 'zsh' 'sh' 'fish' 'dash' '-nu' '-bash' '-zsh' '-sh' '-fish']

def load-config []: nothing -> record {
    let path = ($env.LUVUS_REX_CONFIG? | default $DEFAULT_CONFIG)
    if ($path | is-empty) or ($path | str starts-with '@') {
        error make {
            msg: 'LUVUS_REX_CONFIG is not set'
            help: 'Run through the packaged luvus-rex binary or set LUVUS_REX_CONFIG.'
        }
    }
    open $path
}

def state-dir []: nothing -> path {
    let base = ($env.XDG_STATE_HOME? | default ($env.HOME | path join '.local' 'state'))
    let dir = ($base | path join 'luvus-rex')
    mkdir $dir
    $dir
}

# Lua's JSON encoder emits `{}` for empty arrays; treat non-list/table values as [].
def to-list [value: any]: nothing -> list<any> {
    if $value == null { return [] }
    let kind = ($value | describe)
    if ($kind | str starts-with 'list') or ($kind | str starts-with 'table') {
        $value
    } else {
        []
    }
}

# Quote a string as a Nushell double-quoted literal (no interpolation).
def nu-quote [text: string]: nothing -> string {
    $text | to json
}

# Short safe pane alias for `luvus pane name`.
def pane-alias [prefix: string, host: string, label: string]: nothing -> string {
    let host_part = if $host == 'local' or ($host | is-empty) { '' } else { $"($host):" }
    let raw = $"($prefix):($host_part)($label)"
    let clean = ($raw | str replace --all --regex '[^A-Za-z0-9._:-]' '-' | str trim --char '-')
    if ($clean | str length) > 40 { $clean | str substring 0..40 } else { $clean }
}

# Extract sorted unique TCP port numbers from a Rex block's ports array.
def listening-ports [raw_ports: any]: nothing -> list<int> {
    to-list $raw_ports
    | where {|entry| ($entry.protocol? | default 'tcp') == 'tcp' and ($entry.port? != null) }
    | each {|entry| $entry.port | into int }
    | uniq
    | sort
}

# Summarize a single Rex terminal block's OSC 7501 status, process state, and ports.
def block-summary [block: record]: nothing -> record {
    let records = (to-list ($block.program_status?.records?))
    let ports = (listening-ports ($block.ports?))
    let label = ($block.label? | default '')

    if ($records | is-not-empty) {
        let errs = ($records | where {|r| ($r.state? | default '') == 'error' })
        let blocked = ($records | where {|r| ($r.state? | default '') == 'blocked' })
        let working = ($records | where {|r| ($r.state? | default '') == 'working' })
        let done = ($records | where {|r| ($r.state? | default '') == 'done' })

        if ($errs | is-not-empty) {
            let r = ($errs | first)
            let detail = ([$r.title? $r.msg?] | where {|s| $s != null and ($s | is-not-empty) } | get -o 0 | default 'error')
            return {
                dot: 'blocked'
                tone: 'error'
                status_text: $detail
                ports: $ports
                exited: false
                failed: true
                working: false
                blocked: true
            }
        }
        if ($blocked | is-not-empty) {
            let r = ($blocked | first)
            let detail = ([$r.title? $r.kind? $r.msg?] | where {|s| $s != null and ($s | is-not-empty) } | get -o 0 | default 'blocked')
            return {
                dot: 'blocked'
                tone: 'warning'
                status_text: $detail
                ports: $ports
                exited: false
                failed: false
                working: false
                blocked: true
            }
        }
        if ($working | is-not-empty) {
            let r = ($working | first)
            let prog = if ($r.progress? != null) { $"($r.progress)%" } else { '' }
            let text = ([$r.title? $r.msg?] | where {|s| $s != null and ($s | is-not-empty) } | get -o 0 | default '')
            let detail = ([$prog $text] | where {|s| $s | is-not-empty } | str join ' ')
            return {
                dot: 'working'
                tone: 'accent'
                status_text: (if ($detail | is-not-empty) { $detail } else { 'working' })
                ports: $ports
                exited: false
                failed: false
                working: true
                blocked: false
            }
        }
        if ($done | is-not-empty) {
            let r = ($done | first)
            let detail = ([$r.title? $r.msg?] | where {|s| $s != null and ($s | is-not-empty) } | get -o 0 | default 'done')
            return {
                dot: 'done'
                tone: 'success'
                status_text: $detail
                ports: $ports
                exited: false
                failed: false
                working: false
                blocked: false
            }
        }
    }

    let proc = ($block.process? | default {})
    let has_child = ($proc.child? != null)
    let last_exit = ($proc.last_exit? | default null)
    if (not $has_child) and ($last_exit != null) {
        let code = ($last_exit.exit_code? | default 1 | into int)
        if $code == 0 {
            return {
                dot: 'done'
                tone: 'muted'
                status_text: 'exit 0'
                ports: $ports
                exited: true
                failed: false
                working: false
                blocked: false
            }
        } else {
            return {
                dot: 'blocked'
                tone: 'error'
                status_text: $"exit ($code)"
                ports: $ports
                exited: true
                failed: true
                working: false
                blocked: true
            }
        }
    }

    let fg = ($proc.foreground?.name? | default '')
    let show_fg = if ($fg | is-not-empty) and ($fg not-in $SHELL_NAMES) and ($fg != $label) {
        $fg
    } else {
        ''
    }
    {
        dot: 'idle'
        tone: 'normal'
        status_text: $show_fg
        ports: $ports
        exited: false
        failed: false
        working: false
        blocked: false
    }
}

def short-id [id: string]: nothing -> string {
    let parts = ($id | split row ':')
    let body = if ($parts | length) > 1 { $parts | skip 1 | str join ':' } else { $id }
    if ($body | str length) > 8 { $body | str substring 0..8 } else { $body }
}

def encode-target [
    host: string
    session: string = ''
    session_label: string = ''
    block: string = ''
    label: string = ''
    port?: int
]: nothing -> string {
    mut rec = {
        host: $host
        session: $session
        session_label: $session_label
        block: $block
        label: $label
    }
    if $port != null {
        $rec = ($rec | insert port $port)
    }
    $rec | to json --raw
}

# Build Luvus `ui.dock.push` rows from per-host Rex snapshots.
def build-dock-rows [snapshots: list<record>]: nothing -> list<record> {
    let multi_host = (($snapshots | length) > 1)
    mut rows = []

    for snap in $snapshots {
        let host = ($snap.host? | default 'local')
        let ok = ($snap.ok? | default false)
        let host_prefix = if $multi_host and $host != 'local' { $"($host)/" } else { '' }

        if not $ok {
            let label = if $host == 'local' { 'local (offline)' } else { $"($host) \(offline\)" }
            $rows = ($rows | append {
                text: $label
                dot: 'idle'
                tone: 'muted'
                spans: [{ text: $label, tone: 'muted' }]
                action: 'refresh'
                value: (encode-target $host)
                menu: [{ title: 'Refresh', action: 'refresh' }]
            })
            continue
        }

        let sessions = (to-list ($snap.sessions?))
        if ($sessions | is-empty) {
            let text = if $multi_host {
                $"($host) · no sessions"
            } else {
                'no Rex sessions'
            }
            $rows = ($rows | append {
                text: $text
                tone: 'muted'
                spans: [{ text: $text, tone: 'muted' }]
                action: 'browse'
                value: (encode-target $host)
                menu: [
                    { title: 'Browse in rex-attach', action: 'browse' }
                    { title: 'Refresh', action: 'refresh' }
                ]
            })
            continue
        }

        for sess in $sessions {
            let sid = ($sess.id? | default '')
            let sname = ($sess.label? | default (short-id $sid))
            let blocks = (to-list ($sess.blocks?))
            let header_text = $"($host_prefix)($sname) \(($blocks | length)\)"

            $rows = ($rows | append {
                text: $header_text
                tone: 'accent'
                spans: [
                    { text: $"($host_prefix)($sname)", tone: 'accent' }
                    { text: $" \(($blocks | length)\)", tone: 'muted' }
                ]
                action: 'browse'
                value: (encode-target $host $sid $sname)
                menu: [
                    { title: 'Browse in rex-attach', action: 'browse' }
                    { title: 'Refresh', action: 'refresh' }
                ]
            })

            for block in $blocks {
                let bid = ($block.id? | default '')
                let blabel = if (($block.label? | default '') | is-not-empty) {
                    $block.label
                } else {
                    short-id $bid
                }
                let summary = (block-summary $block)
                let name_tone = if $summary.failed {
                    'error'
                } else if $summary.exited {
                    'muted'
                } else {
                    'normal'
                }

                mut spans = [{ text: $"  ($blabel)", tone: $name_tone }]
                if ($summary.status_text | is-not-empty) {
                    $spans = ($spans | append { text: $" · ($summary.status_text)", tone: $summary.tone })
                }
                for p in ($summary.ports | first 2) {
                    $spans = ($spans | append { text: $" :($p)", tone: 'accent' })
                }
                let row_text = ($spans | each {|s| $s.text } | str join '')

                mut menu = [
                    { title: 'Attach in pane', action: 'attach' }
                    { title: 'Capture output', action: 'capture' }
                ]
                for p in $summary.ports {
                    $menu = ($menu | append {
                        title: $"Forward :($p)"
                        action: 'forward'
                        value: (encode-target $host $sid $sname $bid $blabel $p)
                    })
                }
                $menu = ($menu | append [
                    { title: '', action: '' }
                    { title: 'Close block', action: 'close', destructive: true }
                    { title: 'Refresh', action: 'refresh' }
                ])

                $rows = ($rows | append {
                    text: $row_text
                    dot: $summary.dot
                    tone: $summary.tone
                    spans: $spans
                    action: 'attach'
                    value: (encode-target $host $sid $sname $bid $blabel)
                    menu: $menu
                })
            }
        }
    }

    $rows
}

# Build Luvus `bar push` segments (full + compact) from per-host snapshots.
def build-bar-content [snapshots: list<record>]: nothing -> record {
    mut total = 0
    mut working = 0
    mut blocked = 0
    mut online = 0

    for snap in $snapshots {
        if not ($snap.ok? | default false) { continue }
        $online += 1
        for sess in (to-list ($snap.sessions?)) {
            for block in (to-list ($sess.blocks?)) {
                $total += 1
                let s = (block-summary $block)
                if $s.working { $working += 1 }
                if $s.blocked { $blocked += 1 }
            }
        }
    }

    let state = if $online == 0 {
        'idle'
    } else if $blocked > 0 {
        'blocked'
    } else if $working > 0 {
        'working'
    } else if $total > 0 {
        'done'
    } else {
        'idle'
    }

    let summary = if $online == 0 {
        'offline'
    } else {
        mut parts = []
        if $working > 0 { $parts = ($parts | append $"($working) active") }
        if $blocked > 0 { $parts = ($parts | append $"($blocked) blocked") }
        if ($parts | is-empty) {
            $"($total)"
        } else {
            $parts | str join ' · '
        }
    }

    let full = [
        { type: 'state', state: $state, label: 'rex', action: 'refresh' }
        { type: 'text', text: $summary, action: 'refresh' }
    ]
    let compact_label = if $online == 0 { 'rex off' } else { $"rex ($total)" }
    let compact = [
        { type: 'state', state: $state, label: $compact_label, action: 'refresh' }
    ]
    { full: $full, compact: $compact }
}

# Resolve target endpoint for `rex -S` on remote hosts (empty for local).
def rex-server-args [cfg: record, host: string]: nothing -> list<string> {
    if $host == 'local' or ($host | is-empty) {
        return []
    }
    let hosts = ($cfg.hosts? | default {})
    let endpoint = ($hosts | get -o $host | default $host)
    ['-S' $endpoint]
}

# Build valid Nushell pane commands for Luvus `pane run`.
def build-pane-command [cfg: record, action: string, target: record]: nothing -> string {
    let host = ($target.host? | default 'local')
    let session = ($target.session? | default '')
    let block = ($target.block? | default '')
    let port = ($target.port? | default null)
    let is_remote = ($host != 'local' and ($host | is-not-empty))

    match $action {
        'attach' => {
            if $is_remote {
                let remote_cmd = (['rex-attach' '--session' (nu-quote $session) '--block' (nu-quote $block)] | str join ' ')
                $"^(nu-quote $cfg.ssh) -t (nu-quote $host) -- (nu-quote $remote_cmd)"
            } else {
                $"^(nu-quote $cfg.rex_attach) --session (nu-quote $session) --block (nu-quote $block)"
            }
        }
        'browse' => {
            if $is_remote {
                let remote_parts = if ($session | is-not-empty) {
                    ['rex-attach' '--session' (nu-quote $session)]
                } else {
                    ['rex-attach']
                }
                let remote_cmd = ($remote_parts | str join ' ')
                $"^(nu-quote $cfg.ssh) -t (nu-quote $host) -- (nu-quote $remote_cmd)"
            } else if ($session | is-not-empty) {
                $"^(nu-quote $cfg.rex_attach) --session (nu-quote $session)"
            } else {
                $"^(nu-quote $cfg.rex_attach)"
            }
        }
        'capture' => {
            let srv = (rex-server-args $cfg $host | each {|a| nu-quote $a })
            let rex_parts = ([$"^(nu-quote $cfg.rex)" '--autostart=false'] | append $srv | append ['capture' '--trim' '-s' (nu-quote $session) '-b' (nu-quote $block)])
            $"($rex_parts | str join ' ') | ^(nu-quote $cfg.pager) -R"
        }
        'forward' => {
            let srv = (rex-server-args $cfg $host | each {|a| nu-quote $a })
            let dest = if $port != null { $port | into string } else { $block }
            let rex_parts = ([$"^(nu-quote $cfg.rex)" '--autostart=false'] | append $srv | append ['forward' 'open' '-s' (nu-quote $session) (nu-quote $dest)])
            $rex_parts | str join ' '
        }
        _ => {
            error make { msg: $"unknown pane command action: ($action)" }
        }
    }
}

# List configured targets: always local, plus remote dotfiles.rex.hosts (skipping self).
def configured-hosts [cfg: record]: nothing -> list<record> {
    let self = (try { (sys host | get hostname | str lowercase) } catch { '' })
    let remote = (
        ($cfg.hosts? | default {})
        | transpose host endpoint
        | where {|row| ($row.host | str lowercase) != $self }
        | sort-by host
    )
    [{ host: 'local', endpoint: '' }] | append $remote
}

def snapshot-host [cfg: record, entry: record]: nothing -> record {
    let args = (
        ['--autostart=false' '--timeout' '5s']
        | append (if ($entry.endpoint | is-not-empty) { ['-S' $entry.endpoint] } else { [] })
        | append ['do' $cfg.snapshot_lua '--json']
    )
    let r = (^$cfg.rex ...$args | complete)
    if $r.exit_code != 0 {
        return {
            host: $entry.host
            ok: false
            error: ($r.stderr | str trim)
            sessions: []
        }
    }
    let parsed = (try { $r.stdout | from json } catch { null })
    if $parsed == null {
        return {
            host: $entry.host
            ok: false
            error: 'invalid JSON from rex snapshot'
            sessions: []
        }
    }
    {
        host: $entry.host
        ok: true
        sessions: (to-list ($parsed.sessions?))
    }
}

def snapshot-all [cfg: record]: nothing -> list<record> {
    configured-hosts $cfg | each {|entry| snapshot-host $cfg $entry }
}

def --wrapped luvus-json [cfg: record, ...args: string]: nothing -> any {
    let r = (^$cfg.luvus ...$args | complete)
    let reply = (try { $r.stdout | from json } catch { null })
    if $reply == null {
        error make { msg: $"luvus ($args | str join ' ') failed: ($r.stderr | str trim)" }
    }
    if ($reply.error? != null) {
        error make { msg: $"luvus ($args | str join ' '): ($reply.error.code): ($reply.error.message)" }
    }
    $reply.result?
}

def notify [cfg: record, text: string, --level: string = 'info'] {
    ^$cfg.luvus ui notification push --text $text --level $level | complete | ignore
}

def ensure-module [cfg: record, dir: string] {
    let want = ($dir | path expand)
    let mods = (try { luvus-json $cfg module list | get -o modules | default [] } catch { [] })
    let have = ($mods | where {|m| ($m.id? | default '') == $MODULE_ID })
    if ($have | is-not-empty) and (($have | first | get -o root | default '') == $want) {
        return
    }
    if ($have | is-not-empty) {
        try { luvus-json $cfg module unlink $MODULE_ID | ignore } catch { }
    }
    luvus-json $cfg module link $want | ignore
}

def push-ui [cfg: record, snapshots: list<record>, --force] {
    let rows = (build-dock-rows $snapshots)
    let rows_json = ($rows | to json --raw)
    let dock_cache = (state-dir | path join 'dock.json')
    let prev_dock = (try { open --raw $dock_cache } catch { '' })
    if $force or $rows_json != $prev_dock {
        let r = (^$cfg.luvus ui dock push --id $DOCK_ID --title $DOCK_TITLE --rows $rows_json | complete)
        if $r.exit_code == 0 {
            $rows_json | save --force $dock_cache
        }
    }

    let bar = (build-bar-content $snapshots)
    let bar_json = ($bar | to json --raw)
    let bar_cache = (state-dir | path join 'bar.json')
    let prev_bar = (try { open --raw $bar_cache } catch { '' })
    if $force or $bar_json != $prev_bar {
        let r = (
            ^$cfg.luvus bar push
                --id $BAR_ID
                --content ($bar.full | to json --raw)
                --compact-content ($bar.compact | to json --raw)
            | complete
        )
        if $r.exit_code == 0 {
            $bar_json | save --force $bar_cache
        }
    }
}

def read-target [target_json?: string]: nothing -> record {
    let raw = ($target_json | default ($env.LUVUS_MODULE_ROW_VALUE? | default ''))
    if ($raw | is-empty) {
        return { host: 'local', session: '', session_label: '', block: '', label: '' }
    }
    try { $raw | from json } catch {
        { host: 'local', session: '', session_label: '', block: '', label: $raw }
    }
}

def open-in-pane [cfg: record, alias: string, cmd: string]: nothing -> string {
    let split = (luvus-json $cfg pane split --auto)
    let pane = ($split.pane? | default '' | into string)
    if ($pane | is-empty) {
        error make { msg: 'luvus pane split did not return a pane id' }
    }
    if ($alias | is-not-empty) {
        ^$cfg.luvus pane name --pane $pane $alias | complete | ignore
    }
    luvus-json $cfg pane run $pane $cmd | ignore
    $pane
}

# Print usage when called without a subcommand.
def main [] {
    print 'Usage: luvus-rex <run|refresh|snapshot|render|command|attach|browse|capture|forward|close>'
}

# Snapshot all configured Rex servers and print JSON.
def "main snapshot" [] {
    let cfg = (load-config)
    snapshot-all $cfg | to json
}

# Render dock rows and bar content from a saved snapshots JSON file.
def "main render" [snapshots_file: path] {
    let snaps = (open $snapshots_file)
    {
        rows: (build-dock-rows $snaps)
        bar: (build-bar-content $snaps)
    } | to json
}

# Print the Nushell pane command for an action and target JSON file.
def "main command" [action: string, target_file: path] {
    let cfg = (load-config)
    let target = (open $target_file)
    print (build-pane-command $cfg $action $target)
}

# Snapshot all Rex servers and push the REX dock and bar widget to Luvus.
def "main refresh" [--force] {
    let cfg = (load-config)
    let snaps = (snapshot-all $cfg)
    push-ui $cfg $snaps --force=$force
}

# Attach to a Rex terminal block in a new split Luvus pane.
def "main attach" [--target: string] {
    let cfg = (load-config)
    let target = (read-target $target)
    if ($target.session? | default '' | is-empty) or ($target.block? | default '' | is-empty) {
        main browse --target ($target | to json --raw)
        return
    }
    let label = ($target.label? | default (short-id $target.block))
    let alias = (pane-alias 'rex' ($target.host? | default 'local') $label)
    let cmd = (build-pane-command $cfg 'attach' $target)
    open-in-pane $cfg $alias $cmd | ignore
}

# Open rex-attach's interactive browser in a new split Luvus pane.
def "main browse" [--target: string] {
    let cfg = (load-config)
    let target = (read-target $target)
    let host = ($target.host? | default 'local')
    let label = ($target.session_label? | default 'browse')
    let alias = (pane-alias 'rex' $host $label)
    let cmd = (build-pane-command $cfg 'browse' $target)
    open-in-pane $cfg $alias $cmd | ignore
}

# Capture a Rex terminal block's scrollback and view it in a pager pane.
def "main capture" [--target: string] {
    let cfg = (load-config)
    let target = (read-target $target)
    if ($target.session? | default '' | is-empty) or ($target.block? | default '' | is-empty) {
        notify $cfg 'No Rex block selected to capture' --level warning
        return
    }
    let label = ($target.label? | default (short-id $target.block))
    let alias = (pane-alias 'rex-cap' ($target.host? | default 'local') $label)
    let cmd = (build-pane-command $cfg 'capture' $target)
    open-in-pane $cfg $alias $cmd | ignore
}

# Forward a Rex listening port or block in a new split Luvus pane.
def "main forward" [--target: string] {
    let cfg = (load-config)
    let target = (read-target $target)
    if ($target.session? | default '' | is-empty) {
        notify $cfg 'No Rex session selected to forward' --level warning
        return
    }
    let suffix = if ($target.port? != null) {
        $"($target.port)"
    } else {
        $target.label? | default (short-id ($target.block? | default ''))
    }
    let alias = (pane-alias 'rex-fwd' ($target.host? | default 'local') $suffix)
    let cmd = (build-pane-command $cfg 'forward' $target)
    open-in-pane $cfg $alias $cmd | ignore
}

# Close a Rex terminal block, notify, and refresh the dock and bar.
def "main close" [--target: string] {
    let cfg = (load-config)
    let target = (read-target $target)
    if ($target.session? | default '' | is-empty) or ($target.block? | default '' | is-empty) {
        notify $cfg 'No Rex block selected to close' --level warning
        return
    }
    let host = ($target.host? | default 'local')
    let label = ($target.label? | default (short-id $target.block))
    let args = (
        ['--autostart=false']
        | append (rex-server-args $cfg $host)
        | append ['block' 'close' '-s' $target.session $target.block]
    )
    let r = (^$cfg.rex ...$args | complete)
    if $r.exit_code == 0 {
        notify $cfg $"Closed Rex block ($label)" --level success
    } else {
        notify $cfg $"Could not close ($label): ($r.stderr | str trim)" --level error
    }
    main refresh --force
}

# Service loop: register the Luvus module, watch Rex and Luvus events, and keep
# the dock and bar widget updated.
def "main run" [--module: string, --interval: duration = 60sec] {
    let cfg = (load-config)
    let hosts = (configured-hosts $cfg)

    # Re-link and force-repaint whenever Luvus restarts.
    let luvus = $cfg.luvus
    job spawn {
        loop {
            try { ^$luvus events | lines | each {|_| null } | ignore } catch { }
            'luvus-closed' | job send 0
            sleep 5sec
        }
    } | ignore

    # Stream Rex server events for local and every configured remote host.
    let rex = $cfg.rex
    for entry in $hosts {
        let ep = $entry.endpoint
        let wait = if ($ep | is-empty) { 5sec } else { 15sec }
        job spawn {
            let args = (
                ['--autostart=false']
                | append (if ($ep | is-not-empty) { ['-S' $ep] } else { [] })
                | append ['events' '--all' '--json']
            )
            loop {
                try { ^$rex ...$args | lines | each {|_| 'rex' | job send 0 } | ignore } catch { }
                'rex-closed' | job send 0
                sleep $wait
            }
        } | ignore
    }

    mut force = true
    loop {
        if $module != null {
            try { ensure-module $cfg $module } catch { }
        }
        try {
            let snaps = (snapshot-all $cfg)
            push-ui $cfg $snaps --force=$force
            $force = false
        } catch { }

        let sig = (try { job recv --timeout $interval } catch { 'tick' })
        if $sig == 'luvus-closed' { $force = true }
        sleep 400ms
        loop {
            let extra = (try { job recv --timeout 0sec } catch { break })
            if $extra == 'luvus-closed' { $force = true }
        }
    }
}
