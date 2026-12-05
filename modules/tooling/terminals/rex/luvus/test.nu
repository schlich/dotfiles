# Tests for luvus-rex: pure dock/bar/command rendering, Nushell syntax check of
# generated pane commands, live snapshot/refresh/actions against two private
# Rex 1.0 servers (local + remote stand-in) and a stub luvus CLI, and a live
# rex-attach --capture handshake check against Rex 1.0.
use std/assert

def private-server [dir: path]: nothing -> record {
    {
        REX_RUNTIME_DIR: ($dir | path join run)
        XDG_STATE_HOME: ($dir | path join state)
        XDG_CONFIG_HOME: ($dir | path join config)
    }
}

def write-stub-luvus [dir: path, log_file: path]: nothing -> path {
    let stub = ($dir | path join 'luvus-stub')
    let template = '#!@NU@
def --wrapped main [...args: string] {
    let line = ($args | to json --raw)
    $"($line)\n" | save --append "@LOG@"
    if ($args | length) >= 2 and $args.0 == "pane" and $args.1 == "split" {
        print "{\"ok\":true,\"result\":{\"type\":\"pane\",\"pane\":\"p42\"}}"
    } else if ($args | length) >= 2 and $args.0 == "module" and $args.1 == "list" {
        print "{\"ok\":true,\"result\":{\"modules\":[]}}"
    } else {
        print "{\"ok\":true,\"result\":{}}"
    }
}
'
    $template
    | str replace '@NU@' $nu.current-exe
    | str replace '@LOG@' ($log_file | into string)
    | save --force $stub
    ^chmod +x $stub
    $stub
}

def check-render [script: path, root: path] {
    let fixture = ($root | path join 'snapshots.json')
    [
        {
            host: 'local'
            ok: true
            sessions: [
                {
                    id: 'session:11111111'
                    label: 'work'
                    blocks: [
                        {
                            id: 'block:aaaa1111'
                            label: 'build'
                            program_status: { records: [{ state: 'working', progress: 65, title: 'compiling' }] }
                            process: { child: { name: 'cargo' }, foreground: { name: 'cargo' } }
                            ports: [{ port: 8080, address: '127.0.0.1', protocol: 'tcp' }, { port: 3000, address: '127.0.0.1', protocol: 'tcp' }]
                        }
                        {
                            id: 'block:bbbb2222'
                            label: 'agent'
                            program_status: { records: [{ state: 'blocked', kind: 'permission' }] }
                            process: { child: { name: 'claude' }, foreground: { name: 'claude' } }
                            ports: {}
                        }
                        {
                            id: 'block:cccc3333'
                            label: 'tests'
                            program_status: { records: {} }
                            process: { last_exit: { exit_code: 2 } }
                            ports: {}
                        }
                        {
                            id: 'block:dddd4444'
                            label: 'done-task'
                            program_status: { records: {} }
                            process: { last_exit: { exit_code: 0 } }
                            ports: {}
                        }
                    ]
                }
            ]
        }
        {
            host: 'homelab'
            ok: true
            sessions: [
                {
                    id: 'session:22222222'
                    label: 'gpu'
                    blocks: [
                        {
                            id: 'block:eeee5555'
                            label: 'train'
                            program_status: { records: [{ state: 'done', title: 'finished' }] }
                            process: { child: { name: 'python' }, foreground: { name: 'python' } }
                            ports: [{ port: 6006, address: '127.0.0.1', protocol: 'tcp' }]
                        }
                    ]
                }
            ]
        }
        {
            host: 'offline-box'
            ok: false
            error: 'connection refused'
            sessions: []
        }
    ] | to json | save --force $fixture

    let rendered = (^nu --no-config-file $script render $fixture | from json)
    let rows = $rendered.rows

    # Session header + 4 local blocks + remote session header + 1 remote block + 1 offline row = 8 rows.
    assert equal ($rows | length) 8

    # Local session header
    assert equal $rows.0.action 'browse'
    assert str contains $rows.0.text 'work (4)'

    # Working block with progress + sorted ports
    assert equal $rows.1.dot 'working'
    assert equal $rows.1.tone 'accent'
    assert equal $rows.1.action 'attach'
    assert str contains $rows.1.text '65% compiling'
    assert str contains $rows.1.text ':3000'
    assert str contains $rows.1.text ':8080'
    let fwd_items = ($rows.1.menu | where action == 'forward')
    assert equal ($fwd_items | length) 2
    assert equal ($fwd_items.0.value | from json | get port) 3000
    assert equal ($fwd_items.1.value | from json | get port) 8080
    let close_item = ($rows.1.menu | where action == 'close' | first)
    assert equal $close_item.destructive true

    # Blocked (permission)
    assert equal $rows.2.dot 'blocked'
    assert equal $rows.2.tone 'warning'
    assert str contains $rows.2.text 'permission'

    # Non-zero exit -> error
    assert equal $rows.3.dot 'blocked'
    assert equal $rows.3.tone 'error'
    assert str contains $rows.3.text 'exit 2'

    # Zero exit -> done + muted
    assert equal $rows.4.dot 'done'
    assert equal $rows.4.tone 'muted'
    assert str contains $rows.4.text 'exit 0'

    # Remote host prefix and done state
    assert str contains $rows.5.text 'homelab/gpu (1)'
    assert equal $rows.6.dot 'done'
    assert equal $rows.6.tone 'success'
    assert equal ($rows.6.value | from json | get host) 'homelab'

    # Offline host
    assert str contains $rows.7.text 'offline-box (offline)'
    assert equal $rows.7.action 'refresh'

    # Bar summary: 1 working, 2 blocked (permission + exit 2)
    assert equal $rendered.bar.full.0.state 'blocked'
    assert equal $rendered.bar.full.1.text '1 active · 2 blocked'
    assert equal $rendered.bar.compact.0.label 'rex 5'
}

def check-commands [script: path, cfg_path: path, root: path] {
    let cases = [
        { action: 'attach', target: { host: 'local', session: 'session:abc', block: 'block:123' }, must_contain: 'rex-attach' }
        { action: 'attach', target: { host: 'homelab', session: 'session:abc', block: 'block:123' }, must_contain: 'ssh' }
        { action: 'browse', target: { host: 'local', session: 'session:abc' }, must_contain: '--session' }
        { action: 'browse', target: { host: 'homelab', session: '' }, must_contain: 'ssh' }
        { action: 'capture', target: { host: 'local', session: 'session:abc', block: 'block:123' }, must_contain: 'capture' }
        { action: 'capture', target: { host: 'homelab', session: 'session:abc', block: 'block:123' }, must_contain: '-S' }
        { action: 'forward', target: { host: 'homelab', session: 'session:abc', block: 'block:123', port: 8080 }, must_contain: '8080' }
    ]

    for c in $cases {
        let tf = ($root | path join $"target-($c.action).json")
        $c.target | to json | save --force $tf
        let cmd = (with-env { LUVUS_REX_CONFIG: $cfg_path } {
            ^nu --no-config-file $script command $c.action $tf | str trim
        })
        assert str contains $cmd $c.must_contain
        # Every generated pane command must parse cleanly as Nushell.
        let check_file = ($root | path join 'pane-cmd.nu')
        $cmd | save --force $check_file
        let chk = (^nu --no-config-file -c $"nu-check --debug '($check_file)'" | complete)
        assert equal $chk.exit_code 0 $"invalid Nushell command: ($cmd) -> ($chk.stderr)"
    }
}

def main [script: path, snapshot_lua: path, packaged_bin: path] {
    # Script itself passes strict nu-check.
    let self_check = (^nu --no-config-file -c $"nu-check --debug '($script)'" | complete)
    assert equal $self_check.exit_code 0 $"luvus-rex.nu failed nu-check: ($self_check.stderr)"

    let root = (mktemp --directory --tmpdir rex-luvus.XXXXXX)
    let here_env = (private-server ($root | path join here))
    let far_env = (private-server ($root | path join far))
    mkdir $here_env.REX_RUNTIME_DIR $far_env.REX_RUNTIME_DIR

    let stop = {||
        with-env $far_env { ^rex server stop | complete | ignore }
        with-env $here_env { ^rex server stop | complete | ignore }
        rm --recursive --force $root
    }

    try {
        check-render $script $root

        # Packaged binary must load its baked-in config when LUVUS_REX_CONFIG is unset.
        let pkg_target = ($root | path join 'pkg-target.json')
        { host: 'local', session: 'session:abc', block: 'block:123' } | to json | save --force $pkg_target
        let pkg_cmd = (do {
            hide-env -i LUVUS_REX_CONFIG
            ^$packaged_bin command attach $pkg_target
        })
        assert str contains $pkg_cmd 'rex-attach'

        # Start two private Rex 1.0 servers: local + remote stand-in `far`.
        let far_ep = (with-env $far_env { ^rex whoami --json | from json | get endpoint })
        with-env $far_env {
            ^rex session new remote-s --keep-open --shell=none -- sh -c 'sleep 30' | ignore
            ^rex run -s remote-s --label remote-job --keep-open --shell=none -- sh -c 'echo hello-remote; sleep 30' | ignore
        }

        load-env $here_env
        ^rex session new local-s --keep-open --shell=none -- sh -c 'sleep 30' | ignore
        ^rex run -s local-s --label local-job --keep-open --shell=none -- sh -c 'echo hello-local; sleep 30' | ignore
        ^rex run -s local-s --label local-done --keep-open --shell=none -- sh -c 'exit 0' | ignore
        sleep 400ms

        let log_file = ($root | path join 'luvus.log')
        let stub_luvus = (write-stub-luvus $root $log_file)
        let cfg_path = ($root | path join 'config.json')
        {
            rex: (which rex | get 0.path)
            rex_attach: (which rex-attach | get 0.path)
            luvus: $stub_luvus
            ssh: 'ssh'
            pager: 'less'
            snapshot_lua: ($snapshot_lua | path expand)
            hosts: { far: $far_ep }
        } | to json | save --force $cfg_path

        check-commands $script $cfg_path $root

        # Live snapshot across both servers.
        let snaps = (with-env { LUVUS_REX_CONFIG: $cfg_path } {
            ^nu --no-config-file $script snapshot | from json
        })
        assert equal ($snaps | length) 2
        assert equal ($snaps | where host == 'local' | first | get ok) true
        assert equal ($snaps | where host == 'far' | first | get ok) true

        let local_sess = ($snaps | where host == 'local' | first | get sessions | where label == 'local-s' | first)
        let local_job = ($local_sess.blocks | where label == 'local-job' | first)
        let local_done = ($local_sess.blocks | where label == 'local-done' | first)
        assert equal $local_done.process.last_exit.exit_code 0

        # Live rex-attach --capture handshake against Rex 1.0.
        let sock = ($here_env.REX_RUNTIME_DIR | path join 'server.sock')
        let cap = (^rex-attach --socket $sock --session $local_sess.id --block $local_job.id --capture | complete)
        assert equal $cap.exit_code 0 $"rex-attach --capture failed: ($cap.stderr)"
        assert str contains $cap.stdout 'hello-local'

        # Refresh pushes dock + bar, and a second unchanged refresh skips pushing.
        with-env { LUVUS_REX_CONFIG: $cfg_path } {
            ^nu --no-config-file $script refresh --force
            ^nu --no-config-file $script refresh
        }
        let calls = (open --raw $log_file | lines | each {|l| $l | from json })
        let dock_pushes = ($calls | where {|a| ($a | length) >= 3 and $a.0 == 'ui' and $a.1 == 'dock' and $a.2 == 'push' })
        let bar_pushes = ($calls | where {|a| ($a | length) >= 2 and $a.0 == 'bar' and $a.1 == 'push' })
        assert equal ($dock_pushes | length) 1
        assert equal ($bar_pushes | length) 1

        # Verify attach and close actions via LUVUS_MODULE_ROW_VALUE.
        let target = ({
            host: 'local'
            session: $local_sess.id
            session_label: 'local-s'
            block: $local_done.id
            label: 'local-done'
        } | to json --raw)
        with-env { LUVUS_REX_CONFIG: $cfg_path, LUVUS_MODULE_ROW_VALUE: $target } {
            ^nu --no-config-file $script attach
            ^nu --no-config-file $script close
        }

        let after_calls = (open --raw $log_file | lines | each {|l| $l | from json })
        assert (($after_calls | where {|a| $a.0 == 'pane' and $a.1 == 'split' } | length) == 1)
        assert (($after_calls | where {|a| $a.0 == 'pane' and $a.1 == 'run' } | length) == 1)
        assert (($after_calls | where {|a| $a.0 == 'ui' and $a.1 == 'notification' } | length) == 1)

        # Confirm local-done was actually closed on the Rex server.
        let after_snaps = (with-env { LUVUS_REX_CONFIG: $cfg_path } {
            ^nu --no-config-file $script snapshot | from json
        })
        let remaining = ($after_snaps | where host == 'local' | first | get sessions | where label == 'local-s' | first | get blocks | where label == 'local-done')
        assert equal ($remaining | length) 0
    } catch {|err|
        do $stop
        print -e $err.rendered; error make { msg: $err.msg }
    }
    do $stop
    print 'rex-luvus: ok'
}
