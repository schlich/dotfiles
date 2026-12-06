{
  config,
  lib,
  pkgs,
  ...
}:

# A Tangled issue of this repository worked in its own jj workspace by an
# agent in a Rex session, read from the repository's records on its knot and
# worked with jj-graph's workflow (tools/luvus-issue.nu). The agent ships by
# pushing its top change with the `Deliver: auto` trailer, which autodeliver
# (./autodeliver.nix) delivers.
let
  cfg = config.dotfiles.issues;
  tangled = import ../../../../hosts/homelab/tangled.nix;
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
        cfg.agent
        tangled.knot.host
        tangled.repo.did
        tangled.repo.web
      ]
      (builtins.readFile ../../../../tools/luvus-issue.nu)
  );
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
  options.dotfiles.issues = {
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
        Rex, and autodeliver delivers what the agent pushes with
        `Deliver: auto`. Enable it on one host, beside autodeliver'';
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

  config = {
    home.packages = [ luvusIssue ];

    assertions = [
      {
        assertion = cfg.sync.enable -> config.dotfiles.autodeliver.enable;
        message = "dotfiles.issues.sync leaves delivering what its agents push to autodeliver; enable dotfiles.autodeliver too.";
      }
    ];

    # Tangled issues labelled agent-ready each get a jj workspace and an
    # agent in a Rex session there. Each look claims at most what keeps six
    # issue workspaces open. The issues are public records read over HTTPS
    # from the knot, so no login is needed; nothing is written back to
    # Tangled, and a ledger under $XDG_STATE_HOME/luvus-issue keeps each
    # issue claimed once.
    systemd.user.services.luvus-issue-sync = lib.mkIf cfg.sync.enable {
      Unit = {
        Description = "Start agents on Tangled issues labelled agent-ready";
        After = [ "rex.service" ];
      };
      Service = {
        Type = "oneshot";
        WorkingDirectory = cfg.sync.repository;
        ExecStart = "${luvusIssue}/bin/luvus-issue sync";
        Environment = [ "PATH=${toolPath}" ];
      };
    };
    systemd.user.timers.luvus-issue-sync = lib.mkIf cfg.sync.enable {
      Unit.Description = "Look for Tangled issues labelled agent-ready";
      Timer = {
        OnBootSec = "5min";
        OnUnitInactiveSec = cfg.sync.interval;
        RandomizedDelaySec = "1min";
      };
      Install.WantedBy = [ "timers.target" ];
    };

    # luvus-issue's claims and briefing without a knot or a Rex server.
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
          nu --no-config-file ${../../../../tests/luvus-issue.nu} ${../../../../tools/luvus-issue.nu}
          touch "$out"
        '';
  };
}
