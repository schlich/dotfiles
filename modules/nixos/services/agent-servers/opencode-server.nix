# The one OpenCode server, on the host that enables services.opencodeServer
# (homelab). It runs as OpenCode's shared background service
# (`serve --service`), so the host's own clients (the TUI over ssh, agents'
# `opencode run`) reuse it instead of starting another, and its password and
# pairing live in OpenCode's service state (~/.config/opencode/service.json)
# rather than in the repository. Tailscale Serve publishes its loopback
# listener to the tailnet only, over HTTPS on the host's tailnet name, where
# the desktop app on a workstation connects to it: run `opencode pair` on the
# host and open the printed link with the host part replaced by
# https://HOST.TAILNET:PORT. Workstations run no server of their own
# (modules/home/session/services.nix).
{
  config,
  lib,
  pkgs,
  ...
}:

let
  port = 4096;
  tailscaleServe = config.dotfiles.tailscale.serve;
in
{
  imports = [ ../../fleet/tailscale-https.nix ];

  assertions = [
    {
      assertion = config.services.tailscale.enable;
      message = "opencode-server publishes the OpenCode server through Tailscale Serve; enable services.tailscale.";
    }
  ];

  environment.systemPackages = [ pkgs.opencode ];

  systemd.services.opencode-server = {
    description = "OpenCode HTTP server";
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    wantedBy = [ "multi-user.target" ];
    environment = {
      HOME = "/home/schlich";
      XDG_CONFIG_HOME = "/home/schlich/.config";
      # programs.opencode.mutableSettings writes Home Manager's declarative
      # defaults (MCP servers, permissions, providers) here; this system unit
      # does not inherit home.sessionVariables.
      OPENCODE_CONFIG = "/home/schlich/.config/opencode/home-manager.json";
      # The claude-agent provider runs this claude as schlich, so it bills
      # schlich's Claude Code login; PATH here has no claude of its own.
      OPENCODE_CLAUDE_PATH = lib.getExe pkgs.claude-code;
    };
    serviceConfig = {
      # --service registers it as the user's shared service; the flags fix
      # where it listens whatever `opencode service set` saved.
      ExecStart = "${pkgs.opencode}/bin/opencode serve --service --hostname 127.0.0.1 --port ${toString port}";
      User = "schlich";
      Group = "users";
      WorkingDirectory = "/home/schlich";
      Restart = "on-failure";
      RestartSec = "5s";
      NoNewPrivileges = true;
      PrivateTmp = true;
    };
  };

  # Serve, not Funnel: only tailnet devices reach the server, and they still
  # need its password or a pairing link.
  dotfiles.tailscale.https.opencode.port = port;

  systemd.services.opencode-tailscale-serve = {
    description = "Publish the OpenCode server privately on the tailnet";
    wantedBy = [ "multi-user.target" ];
    requires = [ "tailscaled.service" ];
    after = [ "tailscaled.service" ];
    serviceConfig = {
      Type = "simple";
      ExecStartPre = config.dotfiles.tailscale.waitForBackend;
      TimeoutStartSec = "2min";
      ExecStart = "${tailscaleServe} serve --https=${toString port} http://127.0.0.1:${toString port}";
      ExecStop = "${tailscaleServe} serve --https=${toString port} off";
      Restart = "on-failure";
      RestartSec = "10s";
    };
  };
}
