# Delivers jj changes that opt in (a push-* bookmark whose description has
# the trailer `Deliver: auto`) with luvus-deliver --rev, from the one host
# that delivers (tools/autodeliver.nu).
{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.dotfiles.autodeliver;
  runUnit = "autodeliver-run.service";
  autodeliver = pkgs.writeNuScriptBin "autodeliver" (
    builtins.replaceStrings
      [
        "@jj@"
        "@deliver@"
        "@notifySend@"
        "@flock@"
        "@systemctl@"
        "@repo@"
        "@deliverUnit@"
        "@quiet@"
      ]
      [
        # The wrapped jj, whose configuration names the push bookmark.
        (lib.getExe config.programs.jujutsu.package)
        # vcs.nix installs it; the units' PATH finds it.
        "luvus-deliver"
        (lib.getExe' pkgs.libnotify "notify-send")
        (lib.getExe' pkgs.util-linux "flock")
        # The user manager's own, which the running system provides.
        "systemctl"
        cfg.repository
        runUnit
        cfg.quiet
      ]
      (builtins.readFile ../../../../tools/autodeliver.nu)
  );
  exe = lib.getExe autodeliver;
  # The wrapped git (vcs.nix), whose own configuration carries the gh
  # credential helper: a plain git ahead of it cannot push to GitHub.
  basePath = "${
    lib.makeBinPath [
      config.programs.git.package
      pkgs.coreutils
    ]
  }:%h/.nix-profile/bin:/etc/profiles/per-user/%u/bin:/run/current-system/sw/bin";
in
{
  options.dotfiles.autodeliver = {
    enable = lib.mkEnableOption ''
      delivering jj changes pushed with the `Deliver: auto` trailer to main,
      with luvus-deliver and its mitigations, once each has stayed put for
      `quiet`. Enable it on one host per repository'';
    repository = lib.mkOption {
      type = lib.types.str;
      default = config.dotfiles.paths.dotfiles;
      defaultText = lib.literalExpression "config.dotfiles.paths.dotfiles";
      description = "The jj checkout the changes are fetched into and delivered from.";
    };
    quiet = lib.mkOption {
      type = lib.types.str;
      default = "10min";
      description = ''
        How long a ready change must stay at one commit before it is
        delivered, so a stack pushed in pieces goes as one. A Nushell
        duration.
      '';
    };
    interval = lib.mkOption {
      type = lib.types.str;
      default = "2min";
      description = "How often a pass looks for ready changes, as systemd reads a time span.";
    };
  };

  config = lib.mkMerge [
    {
      # Its decisions, and a pass and a delivery on throwaway repositories.
      dotfiles.tooling.checks.autodeliver =
        pkgs.runCommand "autodeliver-check"
          {
            nativeBuildInputs = [
              pkgs.git
              pkgs.jujutsu
              pkgs.nushell
            ];
          }
          ''
            export HOME="$TMPDIR/home"
            mkdir -p "$HOME"
            nu --no-config-file ${../../../../tests/autodeliver.nu} ${../../../../tools/autodeliver.nu}
            touch "$out"
          '';
    }
    (lib.mkIf cfg.enable {
      home.packages = [ autodeliver ];

      # A pass every `interval`: fetch, pick the oldest ready change, and
      # start the delivery unit once it has been quiet. Pause with
      # `autodeliver pause`.
      systemd.user.services.autodeliver = {
        Unit.Description = "Look for jj changes ready to deliver";
        Service = {
          Type = "oneshot";
          ExecStart = "${exe} once";
          Environment = [ "PATH=${basePath}" ];
        };
      };
      systemd.user.timers.autodeliver = {
        Unit.Description = "Look for jj changes ready to deliver";
        Timer = {
          OnBootSec = "2min";
          OnUnitInactiveSec = cfg.interval;
        };
        Install.WantedBy = [ "timers.target" ];
      };

      # One delivery at a time: systemd never runs a second copy beside a
      # running one. luvus-deliver waits up to three hours for the spindle's
      # gate and the canary, so the unit has no start timeout. Its output is
      # in the journal and in the log each run names under
      # ~/.local/state/autodeliver/logs/.
      systemd.user.services.autodeliver-run = {
        Unit.Description = "Deliver the jj change autodeliver picked";
        Service = {
          Type = "exec";
          ExecStart = "${exe} deliver";
          # luvus-deliver pushes to the knot and reaches canaries over ssh
          # with the agent's key, asks the spindle over HTTPS, and mirrors
          # main to GitHub through gh's credential helper.
          Environment = [
            "PATH=${
              lib.makeBinPath [
                pkgs.gh
                pkgs.openssh
                pkgs.libnotify
              ]
            }:${basePath}"
            "SSH_AUTH_SOCK=%t/gcr/ssh"
          ];
        };
      };
    })
  ];
}
