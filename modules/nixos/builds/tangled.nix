# The forge and CI this repository delivers through: a Tangled knot that
# holds the repository, and a spindle that runs .tangled/workflows/ on each
# push. The spindle's `gate` workflow builds gateChecks, and luvus-deliver
# moves main only to a commit it passed (docs/delivery/tangled.md).
#
# Both register on tangled.org under the owner in hosts/homelab/tangled.nix,
# which verifies them over HTTPS, so each is published through Tailscale
# Funnel: the knot on its own tailnet node, the spindle on homelab's name.
{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:

let
  tangled = import ../../../hosts/homelab/tangled.nix;
  cache = import ../../../hosts/homelab/cache.nix;
  system = pkgs.stdenv.hostPlatform.system;

  # ── Knot ──────────────────────────────────────────────────────────────
  knotListen = "127.0.0.1:5555";
  # homelab's OpenSSH holds 22 and 2222, and the knot's tailscaled forwards
  # each tailnet port to the same loopback port, so git over ssh gets its own.
  knotSsh = "127.0.0.1:${toString tangled.knot.sshPort}";
  # A second tailscaled beside homelab's own, so the knot's did:web identity
  # is its own name. Userspace networking keeps it off the kernel's routing
  # tables, which the first tailscaled owns; it proxies Funnel traffic and
  # inbound tailnet connections to loopback, so no firewall port opens.
  knotTailscaleState = "/var/lib/tailscale-knot";
  knotSocket = "/run/tailscale-knot/tailscaled.sock";
  knotTailscale = "${pkgs.tailscale}/bin/tailscale --socket=${knotSocket}";
  # Created on homelab and never in the repository or the store:
  #   knot.env           KNOT_MASTER_KEY, which unseals the knot's signing keys.
  #                      knot-master-key writes one on the first start; back
  #                      it up off the host.
  #   tailscale-authkey  an auth key for the `knot` node, needed only until
  #                      its first login.
  knotSecrets = "/var/lib/knot-secrets";
  knotState = config.services.tangled.knot-rs.stateDir;

  # ── Spindle ───────────────────────────────────────────────────────────
  spindlePort = 6555;
  # The did:web key behind the spindle; spindle-key writes one on the first
  # start. Losing it means registering the spindle again.
  spindleKey = "/var/lib/spindle-secrets/spindle-key.pem";
  # Tangled's NixOS guest, larger than the stock 2 vCPU, 4 GiB, 24 GiB one:
  # nix-eval-jobs runs that out of memory on this repository's hosts, and
  # building the system checks fills its writable store. homelab has 8 cores
  # and 15 GiB and runs one workflow at a time. The persist image is sparse,
  # so it grows on homelab's root disk only as far as a run needs.
  guest = inputs.tangled.inputs.nixpkgs.lib.nixosSystem {
    inherit system;
    modules = [
      inputs.tangled.nixosModules.spindle-nixos
      {
        microvm.mem = lib.mkForce 10240;
        microvm.vcpu = lib.mkForce 6;
        microvm.volumes = lib.mkForce [
          {
            image = "persist.img";
            mountPoint = "/persist";
            size = 96 * 1024;
            fsType = "ext4";
          }
        ];
      }
    ];
  };
  nixosImage = inputs.tangled.packages.${system}.spindle-nixos-image.override {
    nixosSystem = guest;
  };
  harmonia = "http://127.0.0.1:${toString cache.port}";
in
{
  imports = [
    inputs.tangled.nixosModules.knot-rs
    inputs.tangled.nixosModules.spindle
    ../fleet/tailscale-https.nix
  ];

  assertions = [
    {
      assertion = tangled.knot.host == "${tangled.knot.node}.${config.dotfiles.fleet.tailnet}";
      message = "hosts/homelab/tangled.nix: knot.host must be ${tangled.knot.node}.${config.dotfiles.fleet.tailnet}, the name its tailscaled node gets.";
    }
    {
      assertion = tangled.spindle.host == config.dotfiles.fleet.fqdn;
      message = "hosts/homelab/tangled.nix: spindle.host must be ${config.dotfiles.fleet.fqdn}, where its Funnel publishes it.";
    }
  ];

  services.tangled.knot-rs = {
    enable = true;
    environmentFile = "${knotSecrets}/knot.env";
    # Reached only through the knot's tailscaled, on loopback.
    openFirewall = false;
    settings = {
      server = {
        hostname = tangled.knot.host;
        # The first admin is the owner the knot advertises; it must be the
        # account that registers the knot on tangled.org.
        admins = [ tangled.owner ];
        listen_addr = knotListen;
        ssh_listen_addr = knotSsh;
      };
      atproto.plc_directory = "https://plc.directory";
      contact.email = tangled.contact;
      # jj's Git backend cannot read SHA-256 repositories, and the GitHub
      # mirror cannot receive them.
      git.object_format = "sha1";
    };
  };

  systemd.tmpfiles.rules = [
    "d ${knotSecrets} 0700 root root -"
    "d ${dirOf spindleKey} 0700 root root -"
  ];

  # A first master key, only on a host that has never run a knot: an existing
  # sealed-keys file needs the key that sealed it, which only its backup has.
  systemd.services.knot-master-key = {
    description = "Create the Tangled knot's master key";
    wantedBy = [ "knot-rs.service" ];
    before = [ "knot-rs.service" ];
    unitConfig = {
      ConditionPathExists = [
        "!${knotSecrets}/knot.env"
        "!${knotState}/sealed-keys"
      ];
    };
    serviceConfig = {
      Type = "oneshot";
      UMask = "0077";
    };
    script = ''
      printf 'KNOT_MASTER_KEY=%s\n' "$(${pkgs.openssl}/bin/openssl rand -base64 32)" > ${knotSecrets}/knot.env
    '';
  };

  systemd.services.tailscaled-knot = {
    description = "Tailscale node for the Tangled knot";
    wantedBy = [ "multi-user.target" ];
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    serviceConfig = {
      ExecStart = "${pkgs.tailscale}/bin/tailscaled --tun=userspace-networking --statedir=${knotTailscaleState} --socket=${knotSocket} --port=0";
      StateDirectory = "tailscale-knot";
      RuntimeDirectory = "tailscale-knot";
      Restart = "on-failure";
    };
  };

  # Logs the node in (with the auth key while it exists, from saved state
  # afterwards) and publishes the knot on https://${tangled.knot.host}.
  # Funnel needs the tailnet's funnel node attribute for this node; until the
  # key and the attribute exist this unit fails without affecting the knot.
  systemd.services.tailscale-knot-funnel = {
    description = "Tailscale Funnel for the Tangled knot";
    wantedBy = [ "multi-user.target" ];
    after = [
      "tailscaled-knot.service"
      "knot-rs.service"
    ];
    requires = [ "tailscaled-knot.service" ];
    startLimitIntervalSec = 0;
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      Restart = "on-failure";
      RestartSec = "10s";
      TimeoutStartSec = "2min";
      ExecStop = "${knotTailscale} funnel reset";
    };
    script = ''
      key=${knotSecrets}/tailscale-authkey
      if [ -e "$key" ]; then
        ${knotTailscale} up --hostname=${tangled.knot.node} --accept-dns=false --auth-key="file:$key"
      else
        ${knotTailscale} up --hostname=${tangled.knot.node} --accept-dns=false
      fi
      ${knotTailscale} funnel --bg http://${knotListen}
    '';
  };

  services.tangled.spindle = {
    enable = true;
    keyPath = spindleKey;
    contact.email = tangled.contact;
    server = {
      inherit (tangled) owner;
      hostname = tangled.spindle.host;
      listenAddr = "127.0.0.1:${toString spindlePort}";
      # Only the owner's repositories run here.
      admission = "closed";
      # One guest at a time: it takes 10 GiB of homelab's 15.
      maxJobCount = 1;
    };
    # Logs stay on homelab's disk.
    artifactStores.s3.bucket = "";
    # Its uploads land in homelab's store, which the default per-user cache
    # quota would cut short.
    quota.user.cacheStorageMiB = 0;
    pipelines = {
      # The gate builds asus's system and home; after a flake.lock change
      # that is hours of work the caches lack. Every path a run finishes is
      # kept (below), so a run that times out leaves the next one less to do.
      workflowTimeout = "3h";
      nixCache = {
        # The guest reads these through the spindle's proxy; operator caches
        # bypass its private-address guard, so loopback works. homelab's
        # store already holds what earlier runs and the fleet's offloaded
        # builds made, and cache.nixos.org stays listed so the proxy never
        # narrows the guest's caches.
        readUrls = [
          harmonia
          "https://cache.nixos.org"
        ];
        trustedPublicKeys = [
          cache.publicKey
          "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY="
        ];
        # Import each path a guest builds into homelab's store as the guest
        # commits it. Spindle runs as root, which the daemon trusts with the
        # guest's unsigned paths; Harmonia signs them when serving. Only the
        # owner's repositories run here (admission above), as this requires.
        uploadUrl = "daemon";
      };
      microvm = {
        defaultImage = "nixos";
        # Spindle resolves an image name to <imageDir>/<name>/spec.json, so
        # the guest comes from the store rather than files installed by hand.
        imageDir = "${pkgs.linkFarm "spindle-images" [
          {
            name = "nixos";
            path = nixosImage;
          }
        ]}";
      };
    };
  };

  systemd.services.spindle-key = {
    description = "Create the Tangled spindle's did:web key";
    wantedBy = [ "spindle.service" ];
    before = [ "spindle.service" ];
    unitConfig.ConditionPathExists = "!${spindleKey}";
    serviceConfig = {
      Type = "oneshot";
      UMask = "0077";
    };
    script = ''
      ${pkgs.openssl}/bin/openssl ecparam -name prime256v1 -genkey -noout -out ${spindleKey}
    '';
  };

  # tangled.org verifies the spindle and the knot notifies it of pushes at
  # https://${tangled.spindle.host}, which only this Funnel publishes. It
  # waits for tailscaled's backend, which a switch that changes the tailscale
  # package restarts, and retries if that wait times out at boot.
  dotfiles.tailscale.https.spindle = {
    port = 443;
    funnel = true;
  };
  systemd.services.spindle-funnel = {
    description = "Tailscale Funnel for the Tangled spindle";
    wantedBy = [ "multi-user.target" ];
    after = [
      "network-online.target"
      "tailscaled.service"
    ];
    wants = [
      "network-online.target"
      "tailscaled.service"
    ];
    startLimitIntervalSec = 0;
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      Restart = "on-failure";
      RestartSec = "10s";
      TimeoutStartSec = "2min";
      ExecStartPre = config.dotfiles.tailscale.waitForBackend;
      ExecStart = "${config.dotfiles.tailscale.serve} funnel --bg --https=${toString config.dotfiles.tailscale.https.spindle.port} ${toString spindlePort}";
      ExecStop = "${config.dotfiles.tailscale.serve} funnel --https=${toString config.dotfiles.tailscale.https.spindle.port} off";
    };
  };
}
