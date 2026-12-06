# The delivery queue (tools/autodeliver.nu), on the one host that delivers:
# every jj change pushed as a push-* bookmark whose description has the
# trailer `Deliver: auto` (which `luvus-deliver --rev` adds and submits) is
# stacked with the other ready changes into a train, which is gated once and
# landed with `luvus-deliver land`.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.dotfiles.autodeliver;
  runUnit = "autodeliver-run.service";
  passUnit = "autodeliver.service";
  autodeliver = pkgs.writeNuScriptBin "autodeliver" (
    builtins.replaceStrings
      [
        "@jj@"
        "@deliver@"
        "@notifySend@"
        "@flock@"
        "@systemctl@"
        "@git@"
        "@repo@"
        "@deliverUnit@"
        "@passUnit@"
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
        # The wrapped git, which deletes delivered refs on the knot.
        (lib.getExe config.programs.git.package)
        cfg.repository
        runUnit
        passUnit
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
      the delivery queue: jj changes pushed with the `Deliver: auto` trailer
      go to main in trains, each gated once and landed with luvus-deliver
      and its mitigations, once each has stayed put for `quiet` or was
      submitted. Enable it on one host per repository; luvus-deliver --rev
      elsewhere submits to it over ssh'';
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
              # `submit` runs a pass under flock when no pass unit starts.
              pkgs.util-linux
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

      # A pass every `interval`, and at once on `autodeliver submit`: fetch,
      # gather the ready changes into a train, and start the delivery unit.
      # Pause with `autodeliver pause`.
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

      # One train at a time: systemd never runs a second copy beside a
      # running one, so nothing else moves main while a train is gated.
      # luvus-deliver waits up to three hours for the spindle's gate and the
      # canary, so the unit has no start timeout. Its output is in the
      # journal and in the log each train names under
      # ~/.local/state/autodeliver/logs/.
      systemd.user.services.autodeliver-run = {
        Unit.Description = "Deliver the train of jj changes autodeliver picked";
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
