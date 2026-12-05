{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:

# rex-xs (rex-xs.nu): this machine's Rex block exits on cross.stream as
# `rex.block.exited`, so OpenCode's job-stream plugin, and anything else that
# follows the stream, hears a Rex terminal's command end the moment it does,
# instead of asking Rex or reading files over and over.
let
  xs = inputs.xs.packages.${pkgs.stdenv.hostPlatform.system}.default;
  rexXs = pkgs.writeNuScriptBin "rex-xs" (
    builtins.replaceStrings
      [ "@rex@" "@xs@" ]
      [ (lib.getExe config.programs.rex.package) "${xs}/bin/xs" ]
      (builtins.readFile ./rex-xs.nu)
  );
in
{
  home.packages = [ rexXs ];

  systemd.user.services.rex-xs = {
    Unit = {
      Description = "Append Rex block exits to cross.stream";
      Wants = [
        "rex.service"
        "cross-stream.service"
      ];
      After = [
        "rex.service"
        "cross-stream.service"
      ];
      StartLimitIntervalSec = 0;
    };
    Service = {
      # `rex events` ends when the server goes away; follow it again.
      ExecStart = "${rexXs}/bin/rex-xs run";
      Restart = "always";
      RestartSec = "5s";
    };
    Install.WantedBy = [ "default.target" ];
  };

  dotfiles.tooling.checks.rex-xs =
    pkgs.runCommand "rex-xs-check" { nativeBuildInputs = [ pkgs.nushell ]; }
      ''
        export HOME="$TMPDIR/home"
        mkdir -p "$HOME"
        nu --no-config-file ${./test.nu} ${./rex-xs.nu}
        touch "$out"
      '';
}
