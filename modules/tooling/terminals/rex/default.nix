{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:

# Rex 1.0, the terminal multiplexer, from its prebuilt stable flake: the rex
# command, its xterm-rex terminfo entry in ~/.terminfo, a personal server as
# the `rex` systemd user service, `rex-attach` for interactive terminal attach
# on Linux, and the Luvus `dotfiles.rex` module (./luvus). `loginctl
# enable-linger` keeps the server running while logged out. Agents get what
# `rex skill setup` would install: the rex skill, and a SessionStart hook in
# Claude Code and Codex.
#
# `-S LABEL` sends a `rex` command to one of the hosts below instead of this
# machine's server; interactive attach on a remote host runs `rex-attach` over
# `ssh -t`.
let
  cfg = config.dotfiles.rex;
  rex = lib.getExe config.programs.rex.package;
  rexAttach = inputs.rex-attach.packages.${pkgs.stdenv.hostPlatform.system}.default;

  # What `rex skill setup` installs, generated from the package at build time
  # so it follows Rex upgrades. Setup needs no server, network, or runtime
  # directory. Session naming stays off, as a plain setup leaves it.
  #
  #   claude-skill/, agents-skill/  the rex skill stub
  #   claude-plugin/                its SessionStart hook as a Claude Code
  #                                 plugin; Claude Code rewrites settings.json
  #                                 at runtime and keeps plugins beside skills
  #                                 in ~/.claude/skills, hence `rex-session`
  #   codex/hooks.json              Rex's Codex hooks file, for reference
  #   codex/session-start           the command from that file, as a script
  #
  # Each hook command's bare `rex` becomes the package's store path; should
  # Rex change the command's shape, the substitution misses and it falls back
  # to PATH.
  codexHook = {
    timeout = 5;
    statusMessage = "Loading Rex terminal context";
  };
  agentFiles =
    pkgs.runCommand "rex-agent-files"
      {
        nativeBuildInputs = [ pkgs.jq ];
        inherit rex;
        pinRex = ''.hooks.SessionStart[].hooks[].command |= sub("-c 'rex "; "-c '\($rex) ")'';
        plugin = builtins.toJSON {
          name = "rex-session";
          description = "Tell each session which Rex session and terminal it runs in.";
        };
      }
      ''
        export HOME=$TMPDIR/home
        mkdir -p $HOME
        $rex skill setup --autostart=false --agent claude --agent codex --agent opencode

        mkdir -p $out
        cp -r $HOME/.claude/skills/rex $out/claude-skill
        cp -r $HOME/.agents/skills/rex $out/agents-skill

        install -Dm644 /dev/stdin $out/claude-plugin/.claude-plugin/plugin.json <<<"$plugin"
        mkdir -p $out/claude-plugin/hooks $out/codex
        jq --arg rex "$rex" '{hooks: .hooks}' $HOME/.claude/settings.json \
          | jq --arg rex "$rex" "$pinRex" >$out/claude-plugin/hooks/hooks.json
        jq --arg rex "$rex" "$pinRex" $HOME/.codex/hooks.json >$out/codex/hooks.json

        # Codex's hook entry is declared in Nix (see programs.codex below), so
        # fail the build if Rex's own entry stops matching it.
        jq -e '.hooks.SessionStart | length == 1 and (.[0].hooks | length == 1)
                 and .[0].hooks[0].timeout == ${toString codexHook.timeout}
                 and .[0].hooks[0].statusMessage == "${codexHook.statusMessage}"' \
          $out/codex/hooks.json >/dev/null
        {
          echo '#!${pkgs.runtimeShell}'
          echo "exec $(jq -r '.hooks.SessionStart[0].hooks[0].command' $out/codex/hooks.json)"
        } >$out/codex/session-start
        chmod +x $out/codex/session-start
      '';

  # The server's init.lua, shipped in the user profile (`home.profileDirectory`)
  # and named by REX_CONFIG rather than linked into ~/.config/rex. Because
  # rex.service uses X-SwitchMethod=keep-old, a stable profile path lets
  # `rex config reload` pick up new rex.host entries, actions, and Lua modules
  # live without restarting the server or dropping sessions. It loads nurx's
  # `nurx_pick` action (which stays idle until a Rex app connects to answer
  # rex.ui prompts), any extra Lua modules contributed by sibling modules (such
  # as rex-notebooks' `marimo_host_record` action), declared fleet hosts, and
  # rex-hx's Lua snippet when Helix's plugin is enabled.
  rexHx = lib.attrByPath [ "programs" "rex-hx" ] { enable = false; } config;
  hostLines = lib.mapAttrsToList (
    label: endpoint:
    "rex.host{ label = ${builtins.toJSON label}, endpoint = ${builtins.toJSON endpoint} }"
  ) cfg.hosts;
  initLua = pkgs.writeText "rex-init.lua" (
    lib.concatMapStringsSep "\n" (file: ''dofile("${file}")'') (
      [ "${inputs.nu-rex-integration}/nurx.lua" ] ++ cfg.initLuaFiles
    )
    + "\n"
    + lib.optionalString (hostLines != [ ]) (lib.concatStringsSep "\n" hostLines + "\n")
    + lib.optionalString rexHx.enable (rexHx.generated.rexInitSnippet + "\n")
  );
  profileConfig = "etc/xdg/rex/init.lua";
  configPath = "${config.home.profileDirectory}/${profileConfig}";
  initLuaPkg = pkgs.runCommandLocal "rex-init-lua" { } ''
    install -Dm444 ${initLua} "$out/${profileConfig}"
  '';
in
{
  imports = [
    inputs.rex.homeManagerModules.default
    # `notebook`: marimo notebooks in Rex terminals, here or on a host.
    ../rex-notebooks
    # Luvus sidebar dock, bar widget, and pane actions for Rex sessions.
    ./luvus
    # Rex block exits on cross.stream, for OpenCode's job-stream plugin.
    ./xs
  ];

  options.dotfiles.rex.initLuaFiles = lib.mkOption {
    type = lib.types.listOf lib.types.path;
    default = [ ];
    description = ''
      Additional Lua files loaded with `dofile(...)` by Rex's generated
      `init.lua` (`REX_CONFIG`).
    '';
  };

  options.dotfiles.rex.hosts = lib.mkOption {
    type = lib.types.attrsOf lib.types.str;
    default = { };
    example = {
      homelab = "https://homelab.example.ts.net:7297";
    };
    description = ''
      Other Rex servers to reach by label, as in `rex -S homelab ls`. Each
      entry becomes a `rex.host` declaration in Rex's generated `init.lua`,
      applied live on activation via `rex config reload`; runtime overrides
      from `rex hosts edit` (`hosts.put`) still take precedence without
      touching `init.lua`.
    '';
  };

  config = {
    programs.rex = {
      enable = true;
      # The guard needs Home Manager's programs.ssh, which this repository does
      # not use; ssh.nix includes it in the wrapped ssh's config instead.
      sshGuard = false;
    };
    services.rex = {
      enable = true;
      environment.REX_CONFIG = configPath;
    };
    # `rex config check` and other CLI reads of the config find the same file.
    home.sessionVariables.REX_CONFIG = configPath;

    # Claude Code reads the skill from ~/.claude/skills and its hooks from a
    # plugin, since it rewrites settings.json at runtime. Codex and OpenCode
    # share ~/.agents/skills; OpenCode has no command hooks.
    programs.claude-code = lib.mkIf config.programs.claude-code.enable {
      skills.rex = "${agentFiles}/claude-skill";
      plugins.rex-session = "${agentFiles}/claude-plugin";
    };
    home.file.".agents/skills/rex".source = "${agentFiles}/agents-skill";
    # Luvus also sets programs.codex.hooks (modules/programs/multiplexers/
    # luvus.nix), so Rex's generated hooks.json cannot be the whole file, and
    # reading it here would be import-from-derivation. The entry is declared
    # instead and runs the generated command; the build checks its fields.
    programs.codex = lib.mkIf config.programs.codex.enable {
      hooks.SessionStart = [
        {
          hooks = [
            (
              {
                type = "command";
                command = "${agentFiles}/codex/session-start";
              }
              // codexHook
            )
          ];
        }
      ];
    };

    # Reload a running server after the profile and systemd units update so new
    # rex.host entries and Lua modules take effect without restarting
    # rex.service.
    home.activation.rexConfigReload = lib.hm.dag.entryAfter [ "installPackages" "reloadSystemd" ] ''
      if ${rex} --autostart=false api call server.version >/dev/null 2>&1; then
        run ${rex} --autostart=false config reload \
          || warnEcho "rex: could not reload configuration"
      fi
    '';

    home.packages = [
      rexAttach
      initLuaPkg
    ];

    dotfiles.retiredHomeFiles = [ ".config/rex/init.lua" ];
    dotfiles.tooling.checks.rex-config = pkgs.runCommandLocal "rex-config-check" { } ''
      export HOME="$TMPDIR/home"
      export REX_RUNTIME_DIR="$TMPDIR/run"
      mkdir -p "$HOME" "$REX_RUNTIME_DIR"
      ${rex} --autostart=false config check ${initLua}
      touch "$out"
    '';

    dotfiles.nixpkgsWatch.rex-attach = {
      inherit (rexAttach) version;
      reason = "replace the rex-attach input's package in modules/tooling/terminals/rex/default.nix and rex/luvus/default.nix with pkgs.rex-attach and drop the rex-attach input";
    };
    dotfiles.nixpkgsWatchExempt.rex = "the vendor's prebuilt, closed-source release; nixpkgs' rex is an unrelated Perl tool";
  };
}
