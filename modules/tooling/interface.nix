{
  config,
  lib,
  pkgs,
  ...
}:

let
  inherit (lib) mkIf mkOption types;
  cfg = config.dotfiles;

  terminalType = types.submodule {
    options.launcher = mkOption {
      type = types.lines;
      description = "Nushell body used by the generic terminal launcher.";
    };
  };

  commandType = types.submodule {
    options.command = mkOption {
      type = types.str;
      description = "Absolute command exposed through the generic launcher.";
    };
  };

  aiType = types.submodule {
    options = {
      command = mkOption {
        type = types.str;
        description = "Absolute command exposed through the generic launcher.";
      };
      automation = mkOption {
        type = types.lines;
        description = "Nushell body used for non-interactive agent tasks.";
      };
    };
  };

  opencodePluginType = types.submodule {
    options = {
      source = mkOption {
        type = types.path;
        description = "Source file or directory for an OpenCode plugin.";
      };
      target = mkOption {
        type = types.str;
        description = "Plugin file or directory name in OpenCode's global plugin directory.";
      };
    };
  };

  terminal = cfg.tooling.terminals.${cfg.primary.terminal} or null;
  editor = cfg.tooling.editors.${cfg.primary.editor} or null;
  ai = cfg.tooling.ai.${cfg.primary.ai} or null;

  # Only the desktop home registers terminals and editors. Servers import the
  # shell home, which may register an agent CLI but no terminal, so the
  # launchers and their checks stay off there.
  hasTooling = cfg.tooling.terminals != { };
in
{
  options.dotfiles = {
    primary = {
      terminal = mkOption {
        type = types.str;
        description = "Primary imported terminal tool.";
      };
      editor = mkOption {
        type = types.str;
        description = "Primary imported editor tool.";
      };
      ai = mkOption {
        type = types.str;
        description = "Primary imported AI harness.";
      };
      desktopAgent = mkOption {
        type = types.enum [
          "claude"
          "opencode"
          "t3code"
        ];
        description = "Primary agent desktop client.";
      };
    };

    alternates = mkOption {
      type = types.bool;
      default = true;
      description = ''
        Whether to install editors and agent desktop clients other than the
        primary selections. Disabling it yields a closure with one tool per
        category, which CI builds instead of the full workstation.
      '';
    };

    tooling = {
      terminals = mkOption {
        type = types.attrsOf terminalType;
        default = { };
        internal = true;
      };
      editors = mkOption {
        type = types.attrsOf commandType;
        default = { };
        internal = true;
      };
      ai = mkOption {
        type = types.attrsOf aiType;
        default = { };
        internal = true;
      };
      opencodeConfig = mkOption {
        type = types.attrsOf opencodePluginType;
        default = { };
        internal = true;
      };
      checks = mkOption {
        type = types.attrsOf types.package;
        default = { };
        internal = true;
      };
      gitWorkflowRepos = mkOption {
        type = types.listOf types.str;
        default = [ ];
        example = [ "/home/me/project" ];
        description = ''
          Repositories delivered by their own tooling (dotfiles'
          luvus-deliver) rather than through ci. Agent sessions started inside one, or
          inside any of its linked worktrees, may run mutating git as well as
          jj, and get no ci workspace claims or context.
        '';
      };
    };
  };

  config = mkIf hasTooling {
    assertions = [
      {
        assertion = terminal != null;
        message = "Primary terminal '${cfg.primary.terminal}' is not imported by this profile.";
      }
      {
        assertion = editor != null;
        message = "Primary editor '${cfg.primary.editor}' is not imported by this profile.";
      }
      {
        assertion = ai != null;
        message = "Primary AI harness '${cfg.primary.ai}' is not imported by this profile.";
      }
    ];

    home.sessionVariables = {
      EDITOR = "editor";
      VISUAL = "editor";
      TERMINAL = "terminal";
      AI_HARNESS = "ai";
    };

    programs.nushell = {
      environmentVariables = {
        EDITOR = "editor";
        VISUAL = "editor";
      };
      extraConfig = ''
        $env.config.buffer_editor = "editor"
      '';
    };

    home.packages = mkIf (terminal != null && editor != null && ai != null) [
      (pkgs.writeNuScriptBin "terminal" ''
        def --wrapped main [
          --directory: path = "."
          --class: string = ""
          ...args
        ] {
          # A terminal started from inside a service, such as niri.service
          # when niri fails to give a spawn its own scope, would share that
          # service's cgroup. systemd-oomd kills a whole unit, so the agents
          # in such a terminal made niri the largest swap user, and the swap
          # kill took the compositor and every session down with them. Move
          # the terminal into its own scope under app.slice first.
          let cgroup = (try { open --raw /proc/self/cgroup | str trim } catch { "" })
          let bus = ($env.XDG_RUNTIME_DIR? | default "" | path join bus)
          if ($cgroup | str ends-with ".service") and ($bus | path exists) {
            exec ${pkgs.systemd}/bin/systemd-run --user --scope --quiet --collect --slice=app.slice $"--unit=app-terminal-($nu.pid).scope" -- $nu.current-exe $env.CURRENT_FILE --directory $directory --class $class ...$args
          }
          ${terminal.launcher}
        }
      '')
      (pkgs.writeNuScriptBin "editor" ''
        def --wrapped main [...args] {
          ^${editor.command} ...$args
        }
      '')
      (pkgs.writeNuScriptBin "ai" ''
        def --wrapped main [...args] {
          ^${ai.command} ...$args
        }
      '')
      (pkgs.writeNuScriptBin "ai-run" ''
        def main [
          prompt: string
        --agent: string = "default"
          --model: string
        ] {
          if $model == null {
            ${ai.automation}
          } else {
            with-env { AI_RUN_MODEL: $model } {
              ${ai.automation}
            }
          }
        }
      '')
    ];
  };
}
