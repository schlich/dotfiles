# The system half of the T3 Code server, which runs as a systemd user unit
# of its owner (modules/tooling/ai/clients/t3code/t3code-server.nix). Where the owner
# lingers, the server starts at boot and outlives logout; elsewhere it runs
# while the owner is logged in. Tailscale Serve publishes its loopback
# listener to the tailnet only, over HTTPS on the host's tailnet name, so
# phones, other hosts and linked environments reach it encrypted. Tailscale
# stays configured by root here: the server never needs operator rights, and
# agents running as the owner cannot republish ports.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  inherit (lib) mkIf mkOption types;
  cfg = config.dotfiles.t3code;
  port = toString cfg.port;
  tailscaleServe = config.dotfiles.tailscale.serve;
in
{
  imports = [ ../../fleet/tailscale-https.nix ];

  options.dotfiles.t3code = {
    user = mkOption {
      type = types.nullOr types.str;
      default = null;
      example = "schlich";
      description = "The user whose Home Manager runs the T3 Code server on this host.";
    };
    port = mkOption {
      type = types.port;
      default = 3773;
      description = ''
        Port of the server's loopback listener, and its HTTPS port on the
        tailnet, so the server answers at https://HOST.TAILNET:PORT/.
      '';
    };
    linger = mkOption {
      type = types.bool;
      default = true;
      description = ''
        Whether the owner's user manager, and with it the server, starts at
        boot and outlives logout. Lingering starts every one of the owner's
        user services at boot, before a login unlocks the keyring.
      '';
    };
  };

  config = mkIf (cfg.user != null) {
    assertions = [
      {
        assertion = config.services.tailscale.enable;
        message = "dotfiles.t3code publishes the T3 Code server through Tailscale Serve; enable services.tailscale.";
      }
    ];

    users.users.${cfg.user}.linger = mkIf cfg.linger true;

    # T3's server-side Preview browser downloads Chrome's `chrome-headless-shell`
    # binary under ~/.t3/tools/chrome-headless-shell/. Expose the shared
    # libraries it links against through nix-ld (matching `t3 browser setup`'s
    # library list plus nspr) instead of setting LD_LIBRARY_PATH on the server
    # unit, which would leak into spawned Nix-wrapped agents and terminals.
    programs.nix-ld = {
      enable = true;
      libraries = with pkgs; [
        alsa-lib
        at-spi2-core
        dbus
        expat
        glib
        libgbm
        libx11
        libxcb
        libxcomposite
        libxdamage
        libxext
        libxfixes
        libxkbcommon
        libxrandr
        nspr
        nss
      ];
    };

    # Serve, not Funnel: only tailnet devices reach the server.
    dotfiles.tailscale.https.t3code.port = cfg.port;

    systemd.services.t3code-tailscale-serve = {
      description = "Publish the T3 Code server privately on the tailnet";
      wantedBy = [ "multi-user.target" ];
      requires = [ "tailscaled.service" ];
      after = [ "tailscaled.service" ];
      serviceConfig = {
        Type = "simple";
        ExecStartPre = config.dotfiles.tailscale.waitForBackend;
        TimeoutStartSec = "2min";
        ExecStart = "${tailscaleServe} serve --https=${port} http://127.0.0.1:${port}";
        ExecStop = "${tailscaleServe} serve --https=${port} off";
        Restart = "on-failure";
        RestartSec = "10s";
      };
    };
  };
}
