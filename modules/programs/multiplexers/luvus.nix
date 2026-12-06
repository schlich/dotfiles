{
  config,
  options,
  inputs,
  lib,
  pkgs,
  ...
}:

# Luvus, the agent multiplexer. Its Settings screen rewrites
# ~/.luvus/config.json, so these settings are merged into that file at
# activation instead of linked from the store: the keys declared here win,
# and anything else Luvus or the user saved stays. A running server reads the
# file at start; `systemctl --user restart luvus` picks up a new generation
# sooner. (`luvus server restart` would leave the server outside its unit.)
let
  cfg = config.dotfiles.luvus;
  jsonFormat = pkgs.formats.json { };
  luvus = import ./luvus-package.nix { inherit inputs lib pkgs; };

  # Only workstations import the input stack (docs/desktop/input.md); a
  # server's home runs Luvus with its default prefix.
  hasInputStack = options ? dotfiles.input;

  # The prefix is the multiplexer's leader in the input stack.
  multiplexer =
    if hasInputStack then
      lib.findFirst (context: context.implementation == "luvus") null config.dotfiles.input.contexts
    else
      null;
  prefix = if multiplexer == null then "ctrl+space" else lib.toLower multiplexer.leader;

  # The bottom status row shows the prefix and its key hints on the left and,
  # through this widget, the current mode (`NORMAL · 1 pane · tab 2/4`).
  # Keep the widget there whatever the Settings screen saved.
  modeWidget = ''"core:runtime-status"'';

  # Luvus's Codex integration, as `luvus integration install codex` writes
  # it, with the binary fixed at build time. The name keeps Settings →
  # Integrations reporting it as installed.
  codexHook = pkgs.writeShellScript "luvus-agent-hook" ''
    ${lib.getExe luvus} integration hook codex >/dev/null 2>&1
    exit 0
  '';
  codexHookGroup = {
    type = "command";
    command = "${codexHook}";
    timeout = 5;
  };

  # Non-focusing task start with project resolution and a bounded check
  # that luvus's worker runner consumed its staged briefing.
  luvusTaskStart = pkgs.writeNuScriptBin "luvus-task-start" (
    builtins.replaceStrings [ "@luvus@" ] [ (lib.getExe luvus) ] (
      builtins.readFile ../../../tools/luvus-task-start.nu
    )
  );

  # Task worktrees as jj workspaces (tools/luvus-jj.nu). In a repository
  # colocated with jj, the provider makes each task's Git worktree a jj
  # workspace on the task branch; `luvus-jj sync` points that branch at the
  # latest change, since luvus gates and merges the branch.
  luvusJjSource =
    builtins.replaceStrings
      [ "@jj@" "@git@" "@stat@" "@luvus@" ]
      [
        (lib.getExe config.programs.jujutsu.package)
        (lib.getExe config.programs.git.package)
        (lib.getExe' pkgs.coreutils "stat")
        (lib.getExe luvus)
      ]
      (builtins.readFile ../../../tools/luvus-jj.nu);
  luvusJj = pkgs.writeNuScriptBin "luvus-jj" luvusJjSource;
  jjWorktreesId = "dotfiles.jj-worktrees";
  # Luvus picks a worktree provider by module id (worktree.provider) and
  # sends it each request on stdin, which only `nu --stdin` reads.
  jjWorktreesModule =
    let
      provider = [
        "${pkgs.nushell}/bin/nu"
        "--stdin"
        "--no-config-file"
        "${pkgs.writeText "luvus-jj.nu" luvusJjSource}"
        "provider"
      ];
    in
    pkgs.runCommand "luvus-jj-worktrees-module" { } ''
      mkdir "$out"
      cp ${
        (pkgs.formats.toml { }).generate "luvus-module.toml" {
          id = jjWorktreesId;
          name = "jj worktrees";
          version = "0.1.0";
          min_luvus_version = "0.14.0";
          description = "Make each task worktree in a repository colocated with jj a jj workspace too.";
          platforms = [ "linux" ];
          worktree_provider = {
            command = provider;
            remove_command = provider;
            # Deletions confirmed in the UI come here too, with the
            # directory's identity, instead of to `git worktree remove`.
            identity_bound_remove = true;
          };
        }
      } "$out/luvus-module.toml"
    '';

  flock = lib.getExe' pkgs.util-linux "flock";
  git = lib.getExe config.programs.git.package;

  # The repository's gate (AGENTS.md), which luvus-ship runs by default.
  defaultGate = "luvus-jj sync && nix-fast-build --skip-cached --no-nom --eval-workers 3 --eval-max-memory-size 3072 --flake path:.#gateChecks.x86_64-linux";

  # A finished task worktree into luvus/integration in one step
  # (tools/luvus-ship.nu).
  luvusShip = pkgs.writeNuScriptBin "luvus-ship" (
    builtins.replaceStrings
      [
        "@luvus@"
        "@luvusJj@"
        "@flock@"
        "@git@"
        "@systemctl@"
        "@gate@"
        "@deliverUnit@"
      ]
      [
        (lib.getExe luvus)
        "${luvusJj}/bin/luvus-jj"
        flock
        git
        "systemctl"
        defaultGate
        # No unit delivers luvus/integration any more (autodeliver delivers
        # only jj changes), so luvus-ship delivers itself on every host.
        ""
      ]
      (builtins.readFile ../../../tools/luvus-ship.nu)
  );

  # A Tangled issue of this repository worked in its own jj workspace by an
  # agent in a Rex session, read from the repository's records on its knot
  # and worked with jj-graph's workflow (tools/luvus-issue.nu).
  tangled = import ../../../hosts/homelab/tangled.nix;
  luvusIssue = pkgs.writeNuScriptBin "luvus-issue" (
    builtins.replaceStrings
      [
        "@jj@"
        "@rex@"
        "@agent@"
        "@knot@"
        "@repoDid@"
        "@web@"
      ]
      [
        (lib.getExe config.programs.jujutsu.package)
        # Rex's module is imported beside this one; without it, PATH's rex.
        (if config.programs ? rex then lib.getExe config.programs.rex.package else "rex")
        cfg.issues.agent
        tangled.knot.host
        tangled.repo.did
        tangled.repo.web
      ]
      (builtins.readFile ../../../tools/luvus-issue.nu)
  );

  # Luvus Web prints a one-use pairing link at start. The unit writes its
  # output to a file in the owner-only runtime directory, kept out of the
  # journal, and this prints the link from it.
  webLinkFile = "luvus-web.pairing";
  luvusWebLink = pkgs.writeNuScriptBin "luvus-web-link" ''
    # Print Luvus Web's pairing link. --new restarts the bridge for a fresh
    # one, which unpairs every browser; a paired browser can make more links
    # under Devices instead.
    def main [--new] {
      let file = $"($env.XDG_RUNTIME_DIR)/${webLinkFile}"
      if $new {
        ^systemctl --user restart luvus-web.service
        sleep 500ms
      }
      for _ in 1..50 {
        let links = if ($file | path exists) {
          open --raw $file | lines | where $it =~ '#pair='
        } else { [] }
        if ($links | is-not-empty) {
          let age = (date now) - (ls $file | get 0.modified)
          print ($links | last)
          if $age > 5min {
            print $"Probably expired: links work for five minutes and this one is ($age | format duration min) old. Make one under Devices in a paired browser, or run `luvus-web-link --new`, which unpairs every browser."
          }
          return
        }
        sleep 200ms
      }
      error make { msg: $"no pairing link in ($file); see `systemctl --user status luvus-web`" }
    }
  '';
  # The wrapped git (vcs.nix), whose own configuration carries the gh
  # credential helper: a plain git ahead of it cannot push to GitHub.
  toolPath = "${
    lib.makeBinPath [
      config.programs.git.package
      pkgs.coreutils
    ]
  }:%h/.nix-profile/bin:/etc/profiles/per-user/%u/bin:/run/current-system/sw/bin";
in
{

  options.dotfiles.luvus.issues = {
    agent = lib.mkOption {
      type = lib.types.str;
      default = "opencode";
      description = ''
        The agent luvus-issue starts on an issue, in a Rex session in the
        issue's jj workspace. OpenCode carries jj-graph's plugin, whose tools
        the workflow uses.
      '';
    };
    sync = {
      enable = lib.mkEnableOption ''
        claiming the open Tangled issues of the dotfiles repository
        (hosts/homelab/tangled.nix) labelled agent-ready every `interval`
        (`luvus-issue sync`): each gets its own jj workspace and an agent in
        Rex, and the autopilot delivers what the agent pushes with
        `Deliver: auto`. Enable it on one host, beside the autopilot'';
      repository = lib.mkOption {
        type = lib.types.str;
        default = config.dotfiles.paths.dotfiles;
        defaultText = lib.literalExpression "config.dotfiles.paths.dotfiles";
        description = "The checkout whose repository the claimed issues' jj workspaces are made in.";
      };
      interval = lib.mkOption {
        type = lib.types.str;
        default = "15min";
        description = "How long to wait between looks at the issues, as systemd reads a time span.";
      };
    };
  };

  options.dotfiles.luvus.jjWorktrees.enable = lib.mkOption {
    type = lib.types.bool;
    default = true;
    description = ''
      Make each luvus task worktree in a repository colocated with jj a jj
      workspace as well (tools/luvus-jj.nu). Off, luvus makes plain Git
      worktrees everywhere.
    '';
  };

  options.dotfiles.luvus.web = {
    enable = lib.mkEnableOption ''
      Luvus Web, the browser client of this home's Luvus server, as a user
      unit with terminal control. It listens on loopback only; something in
      front of it must supply HTTPS at publicUrl
      (modules/nixos/services/user-servers/luvus-web.nix)
    '';
    port = lib.mkOption {
      type = lib.types.port;
      default = 4174;
      description = "The bridge's loopback port.";
    };
    publicUrl = lib.mkOption {
      type = lib.types.strMatching "https://[^/]+";
      example = "https://homelab.example.ts.net:4174";
      description = ''
        The HTTPS origin browsers reach the bridge at. Pairing links use it,
        and the bridge answers only to it and to loopback.
      '';
    };
    maxDevices = lib.mkOption {
      type = lib.types.ints.between 1 8;
      default = 4;
      description = "How many browser profiles may be paired at once.";
    };
  };

  options.dotfiles.luvus.settings = lib.mkOption {
    type = jsonFormat.type;
    default = { };
    description = ''
      Settings merged into ~/.luvus/config.json at activation. Keys follow
      Luvus's config.json; see src/config.rs in the luvus input.
    '';
  };

  config = lib.mkMerge [
    (lib.optionalAttrs hasInputStack {
      # After the prefix, the honeycomb's keys (github:schlich/honeycomb). Luvus
      # already puts panes on H, L, J and K; these move tabs to Y and U, the
      # keys under the tab bar, and workspaces to N and M. Rebinding a command
      # drops its other default keys, and the two commands that held Y and M
      # move to their capitals' neighbours.
      dotfiles.input.navigation.multiplexer = lib.mkIf (multiplexer != null) (
        lib.mapAttrs (_: key: [ "${multiplexer.leader}+${key}" ]) {
          w = "H";
          e = "L";
          down = "J";
          up = "K";
          nw = "Y";
          ne = "U";
          sw = "N";
          se = "M";
        }
      );
    })
    {
      dotfiles.nixpkgsWatch.luvus = {
        reason = "replace modules/programs/multiplexers/luvus-package.nix (the luvus input's package, rewrapped so its runtime tools follow PATH instead of leading it) with pkgs.luvus, rewrapping that too if its wrapper prepends, and drop the luvus input; drop the remote scripts patch once the locked luvus contains #551";
        fix = "https://github.com/RizRiyz/luvus/pull/551";
      };

      dotfiles.luvus.settings = {
        inherit prefix;
        keybindings = {
          prev_tab = "y";
          next_tab = "u";
          prev_node = "n";
          next_node = "m";
          copy_mode = "C";
          open_mission = "O";
        };
        # Follow Ghostty's palette, as the editor and shell do.
        theme = "terminal";
        language = "en";
        shell = lib.getExe config.programs.nushell.package;
        # Nix pins Luvus; an update indicator could not be acted on.
        check_updates = false;
        # A replayed `--permission-mode` outlives the session it was meant for.
        resume_launch_flags = false;
        allow_nested = false;
        commander_working_policy = "auto_send";
        session.persist_pane_screen = true;
        worktree.provider = if cfg.jjWorktrees.enable then jjWorktreesId else "git";
        notifications = {
          sound_style = "soft";
          sound_on_done = false;
          sound_on_blocked = true;
        };
        layout = {
          show_titles = true;
          pane_title_path = true;
          agent_title = true;
          workspace_paths = true;
          agent_paths = true;
          resume_in_new_workspace = true;
          new_pane_to_workspace_root = false;
          # A file opens in a pane, so in Helix; the primary editor may be a GUI.
          file_open =
            if config.programs.helix.enable then lib.getExe config.programs.helix.package else "readonly";
          file_click = "preview";
          files_show_hidden = true;
          scrollback_bytes = 10 * 1024 * 1024;
          diff_layout = "auto";
          diff_wrap = false;
          diff_context_lines = 3;
          diff_show_line_numbers = true;
          diff_marker_style = "symbols";
          diff_color_mode = "theme";
          diff_live_refresh = true;
          # Ghostty speaks the Kitty keyboard protocol; this is the fallback.
          shift_enter = "esc-cr";
        };
      };

      home.activation.luvusSettings = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
        # Luvus keeps its state directory owner-only.
        if [[ ! -e "$HOME/.luvus" ]]; then
          run mkdir -m 700 "$HOME/.luvus"
        fi
        ${lib.hm.generators.mkImpureConfigMerger {
          inherit pkgs;
          format = "json";
          empty = "{}";
          jqOperation = ''
            $dynamic * $static
            | .bars |= (. // {})
            | .bars.top_right = ((.bars.top_right // []) - [${modeWidget}])
            | .bars.off = ((.bars.off // []) - [${modeWidget}])
            | .bars.bottom_right = ([${modeWidget}] + ((.bars.bottom_right // []) - [${modeWidget}]))
          '';
          path = "${config.home.homeDirectory}/.luvus/config.json";
          staticSettings = jsonFormat.generate "luvus-config.json" cfg.settings;
          mode = "600";
        }}
      '';

      home.packages = [
        luvus
        luvusTaskStart
        # Task gates run the flake checks with it (AGENTS.md), on every host
        # whose luvus server runs them, servers included.
        pkgs.nix-fast-build
        # Task gates run `luvus-jj sync`, which does nothing outside a jj
        # task workspace, so it is installed either way.
        luvusJj
        luvusShip
        luvusIssue
      ]
      ++ lib.optional cfg.web.enable luvusWebLink;

      # The web bridge, in the foreground as `luvus web` runs it. It attaches
      # to the server above; one it started itself would live in this unit
      # and die with it, so it waits for that server to answer first.
      # Browsers stay paired until the bridge stops, so a restart unpairs them.
      systemd.user.services.luvus-web = lib.mkIf cfg.web.enable {
        Unit = {
          Description = "Luvus Web, the browser client of the Luvus server";
          Wants = [ "luvus.service" ];
          After = [ "luvus.service" ];
          StartLimitIntervalSec = 0;
        };
        Service = {
          ExecStartPre = pkgs.writeShellScript "luvus-web-wait-for-server" ''
            for _ in $(${lib.getExe' pkgs.coreutils "seq"} 120); do
              ${lib.getExe luvus} --session default ping >/dev/null 2>&1 && exit 0
              ${lib.getExe' pkgs.coreutils "sleep"} 0.5
            done
            echo "luvus-web: the Luvus server (luvus.service) did not answer within a minute" >&2
            exit 1
          '';
          ExecStart = lib.escapeShellArgs [
            (lib.getExe luvus)
            "--session"
            "default"
            "web"
            "--control"
            "--no-open"
            "--port"
            (toString cfg.web.port)
            "--max-devices"
            (toString cfg.web.maxDevices)
            "--public-url"
            cfg.web.publicUrl
            "--origin"
            cfg.web.publicUrl
          ];
          StandardOutput = "truncate:%t/${webLinkFile}";
          StandardError = "journal";
          Restart = "on-failure";
          RestartSec = "5s";
        };
        Install.WantedBy = [ "default.target" ];
      };

      assertions = [
        {
          assertion = cfg.issues.sync.enable -> config.dotfiles.autodeliver.enable;
          message = "dotfiles.luvus.issues.sync leaves delivering what its agents push to autodeliver; enable dotfiles.autodeliver too.";
        }
      ];

      # Tangled issues labelled agent-ready each get a jj workspace and an
      # agent in a Rex session there. Each look claims at most what keeps
      # six issue workspaces open. The issues are public records read over
      # HTTPS from the knot, so no login is needed; nothing is written back
      # to Tangled, and a ledger under $XDG_STATE_HOME/luvus-issue keeps
      # each issue claimed once.
      systemd.user.services.luvus-issue-sync = lib.mkIf cfg.issues.sync.enable {
        Unit = {
          Description = "Start agents on Tangled issues labelled agent-ready";
          After = [ "rex.service" ];
        };
        Service = {
          Type = "oneshot";
          WorkingDirectory = cfg.issues.sync.repository;
          ExecStart = "${luvusIssue}/bin/luvus-issue sync";
          Environment = [ "PATH=${toolPath}" ];
        };
      };
      systemd.user.timers.luvus-issue-sync = lib.mkIf cfg.issues.sync.enable {
        Unit.Description = "Look for Tangled issues labelled agent-ready";
        Timer = {
          OnBootSec = "5min";
          OnUnitInactiveSec = cfg.issues.sync.interval;
          RandomizedDelaySec = "1min";
        };
        Install.WantedBy = [ "timers.target" ];
      };

      # The server keeps a linked module across restarts; this links the
      # provider at first and again whenever a generation moves it, which
      # changes the unit and so restarts it.
      systemd.user.services.luvus-jj-worktrees = lib.mkIf cfg.jjWorktrees.enable {
        Unit = {
          Description = "Register luvus-jj's worktree provider with the Luvus server";
          Wants = [ "luvus.service" ];
          After = [ "luvus.service" ];
          StartLimitIntervalSec = 0;
        };
        Service = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart = "${luvusJj}/bin/luvus-jj register ${jjWorktreesModule}";
          Restart = "on-failure";
          RestartSec = "10s";
        };
        Install.WantedBy = [ "default.target" ];
      };

      # The provider, sync, and prune against scratch repositories.
      dotfiles.tooling.checks.luvus-jj =
        pkgs.runCommand "luvus-jj-check"
          {
            nativeBuildInputs = [
              pkgs.nushell
              pkgs.git
              pkgs.jujutsu
            ];
          }
          ''
            export HOME="$TMPDIR/home"
            mkdir -p "$HOME"
            nu --no-config-file ${../../../tests/luvus-jj.nu} ${../../../tools/luvus-jj.nu}
            touch "$out"
          '';

      # luvus-issue's claims and briefing without a knot or a Rex server, and
      # luvus-ship parsed.
      dotfiles.tooling.checks.luvus-issue =
        pkgs.runCommand "luvus-issue-check"
          {
            # luvus-issue's claim is checked on a throwaway jj repository.
            nativeBuildInputs = [
              pkgs.git
              pkgs.jujutsu
              pkgs.nushell
            ];
          }
          ''
            export HOME="$TMPDIR/home"
            mkdir -p "$HOME"
            nu --no-config-file ${../../../tests/luvus-issue.nu} ${../../../tools/luvus-issue.nu}
            nu --no-config-file -c "nu-check --debug ${../../../tools/luvus-ship.nu}"
            touch "$out"
          '';

      # The server owns every pane, agent, task, and path lease. `luvus server
      # start` forks this same command into the background; running it here
      # starts it at login. Its panes inherit the user manager's PATH and SHELL,
      # as they would from a terminal.
      systemd.user.services.luvus = {
        Unit = {
          Description = "Luvus server for coding agents";
          # Stopping the server stops its panes and the agents in them, so an
          # activation that changes this unit leaves the running server alone.
          X-SwitchMethod = "keep-old";
        };
        Service = {
          ExecStart = "${lib.getExe luvus} --session default server";
          # `luvus server stop` exits cleanly and stays stopped.
          Restart = "on-failure";
          RestartSec = "2s";
        };
        Install.WantedBy = [ "default.target" ];
      };

      # Claude Code reports to Luvus through the luvus plugin in
      # modules/tooling/ai/claude/claude-code.nix.
      programs.codex = lib.mkIf config.programs.codex.enable {
        hooks = {
          SessionStart = [
            {
              matcher = "startup|resume";
              hooks = [ codexHookGroup ];
            }
          ];
          UserPromptSubmit = [ { hooks = [ codexHookGroup ]; } ];
        };
        # Luvus's bundled skill, matched to the installed binary. Claude Code's
        # skills/luvus directory already holds the luvus hook plugin.
        skills.luvus = "${inputs.luvus}/skills/luvus";
      };
      programs.opencode.skills = lib.mkIf config.programs.opencode.enable {
        luvus = "${inputs.luvus}/skills/luvus";
      };
    }
  ];
}
