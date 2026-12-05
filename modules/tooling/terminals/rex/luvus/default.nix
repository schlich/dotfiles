{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:

# Bridge Rex servers into Luvus (luvus-rex.nu): a `REX` sidebar dock showing
# sessions and terminal blocks across this machine and dotfiles.rex.hosts with
# OSC 7501 status, listening ports, and exit state; a compact bar widget; and
# pane actions to attach with rex-attach, capture scrollback, forward a port,
# or close a block. A user service keeps the dock and bar synced via
# `rex events --all --json`.
let
  rex = lib.getExe config.programs.rex.package;
  rexAttachPkg = inputs.rex-attach.packages.${pkgs.stdenv.hostPlatform.system}.default;
  rexAttach = lib.getExe rexAttachPkg;
  luvus = import ../../../../programs/multiplexers/luvus-package.nix { inherit inputs lib pkgs; };

  rexLuvusConfig = (pkgs.formats.json { }).generate "luvus-rex.json" {
    inherit rex;
    rex_attach = rexAttach;
    luvus = lib.getExe luvus;
    ssh = lib.getExe pkgs.openssh;
    pager = lib.getExe pkgs.less;
    snapshot_lua = "${./snapshot.lua}";
    inherit (config.dotfiles.rex) hosts;
  };

  luvusRex = pkgs.writeNuScriptBin "luvus-rex" (
    builtins.replaceStrings [ "@config@" ] [ "${rexLuvusConfig}" ] (builtins.readFile ./luvus-rex.nu)
  );
  rexExe = "${luvusRex}/bin/luvus-rex";

  rexModule = pkgs.runCommand "luvus-rex-module" { } ''
    mkdir "$out"
    cp ${
      (pkgs.formats.toml { }).generate "luvus-module.toml" {
        id = "dotfiles.rex";
        name = "Rex";
        version = "0.1.0";
        min_luvus_version = "0.14.0";
        description = "Live Rex sessions and terminal blocks across local and remote hosts.";
        platforms = [ "linux" ];
        docks = [
          {
            id = "rex";
            title = "REX";
            placement = "sidebar.left";
          }
        ];
        bars = [
          {
            id = "rex";
            title = "Rex";
            region = "bottom-right";
            priority = 45;
          }
        ];
        # Dock and bar contents do not survive a Luvus server restart; repaint them.
        startup = [
          {
            command = [
              rexExe
              "refresh"
              "--force"
            ];
          }
        ];
        actions = [
          {
            id = "attach";
            title = "Attach to Rex block";
            command = [
              rexExe
              "attach"
            ];
          }
          {
            id = "browse";
            title = "Browse Rex sessions";
            contexts = [ "pane" ];
            command = [
              rexExe
              "browse"
            ];
          }
          {
            id = "capture";
            title = "Capture Rex block output";
            command = [
              rexExe
              "capture"
            ];
          }
          {
            id = "forward";
            title = "Forward Rex port";
            command = [
              rexExe
              "forward"
            ];
          }
          {
            id = "close";
            title = "Close Rex block";
            command = [
              rexExe
              "close"
            ];
          }
          {
            id = "refresh";
            title = "Refresh Rex dock";
            command = [
              rexExe
              "refresh"
              "--force"
            ];
          }
        ];
      }
    } "$out/luvus-module.toml"
  '';
in
{
  home.packages = [ luvusRex ];

  systemd.user.services.luvus-rex = {
    Unit = {
      Description = "Sync Rex sessions and block status into Luvus";
      Wants = [ "luvus.service" ];
      After = [
        "luvus.service"
        "rex.service"
      ];
      StartLimitIntervalSec = 0;
    };
    Service = {
      ExecStart = "${rexExe} run --module ${rexModule}";
      Restart = "always";
      RestartSec = "5s";
    };
    Install.WantedBy = [ "default.target" ];
  };

  dotfiles.tooling.checks.rex-luvus =
    pkgs.runCommand "rex-luvus-check"
      {
        nativeBuildInputs = [
          pkgs.nushell
          config.programs.rex.package
          rexAttachPkg
        ];
      }
      ''
        export HOME="$TMPDIR/home" SHELL=${pkgs.runtimeShell}
        mkdir -p "$HOME"
        nu --no-config-file ${./test.nu} ${./luvus-rex.nu} ${./snapshot.lua} ${rexExe}
        touch "$out"
      '';
}
