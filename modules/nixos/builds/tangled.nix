# The forge and CI this repository delivers through: a Tangled knot that
# holds the repository, and a spindle that runs .tangled/workflows/ on each
# push. The spindle's `gate` workflow builds gateChecks, and luvus-deliver
# moves main only to a commit it passed (docs/delivery/tangled.md).
#
# Both are published privately to the tailnet through Tailscale Serve: the
# knot on its own tailnet node, the spindle on homelab's name.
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
  # tables, which the first tailscaled owns; it proxies tailnet HTTPS (Serve)
  # and inbound tailnet SSH connections to loopback, so no firewall port opens.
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
      (
        { config, ... }:
        {
          # The staged switch evaluates homelab with --impure and
          # NIXOS_LABEL set to the generation's label, which NixOS reads into
          # system.nixos.label of every system evaluated in that run, this
          # guest included. Its image then changed with every landing, the
          # spindle's unit with it, and each switch restarted the spindle and
          # killed the gate it was running. Pinned, the image changes only
          # with the guest itself.
          system.nixos.label = lib.mkForce config.system.nixos.version;
        }
      )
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
      message = "hosts/homelab/tangled.nix: spindle.host must be ${config.dotfiles.fleet.fqdn}, where its Serve endpoint publishes it.";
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
        # The first admin is the owner the knot advertises.
        admins = [ tangled.owner ];
        listen_addr = knotListen;
        ssh_listen_addr = knotSsh;
      };
      atproto.plc_directory = "https://plc.directory";
      contact.email = tangled.contact;
      # The spindle's MagicDNS address is in 100.64.0.0/10, which knot-rs
      # blocks by default.
      http.block_private_addresses = false;
      # jj's Git backend cannot read SHA-256 repositories, and the GitHub
      # mirror cannot receive them.
      git.object_format = "sha1";
      # Tailscale Serve terminates TLS and proxies from loopback.
      xrpc = {
        trusted_proxy_header = "x-forwarded-for";
        trusted_proxies = [
          "127.0.0.1"
          "::1"
        ];
      };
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
  # afterwards) and serves the knot privately on https://${tangled.knot.host}.
  # When the node still needs login and no auth key exists yet, skip cleanly
  # so homelab's staged canary switch never reverts on a missing key.
  systemd.services.tailscale-knot-serve = {
    description = "Tailscale Serve for the Tangled knot";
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
      ExecStop = "${knotTailscale} serve reset";
    };
    script = ''
      until [ -S "${knotSocket}" ]; do
        sleep 0.5
      done
      state=""
      for _ in $(seq 1 20); do
        state=$(${knotTailscale} status --json 2>/dev/null | ${pkgs.jq}/bin/jq -r '.BackendState // empty' || true)
        case "$state" in
          "" | "NoState" | "Starting") sleep 0.5 ;;
          *) break ;;
        esac
      done
      key=${knotSecrets}/tailscale-authkey
      if [ "$state" = "NeedsLogin" ] || [ "$state" = "NoState" ] || [ -z "$state" ]; then
        if [ -e "$key" ]; then
          ${knotTailscale} up --hostname=${tangled.knot.node} --accept-dns=false --auth-key="file:$key"
        else
          echo "tailscale-knot needs login (state: ''${state:-unknown}) and $key is absent; skipping Serve setup" >&2
          exit 0
        fi
      else
        ${knotTailscale} up --hostname=${tangled.knot.node} --accept-dns=false
      fi
      ${knotTailscale} funnel reset >/dev/null 2>&1 || true
      ${knotTailscale} serve --bg --https=443 http://${knotListen}
    '';
  };

  services.tangled.spindle = {
    enable = true;
    # The microVM DNS proxy strips 100.64.0.0/10 answers even in dev mode,
    # blocking guest clones from knot.tail338351.ts.net over MagicDNS.
    # nixpkgs-watch: not a workaround: tailnet-only Serve requires microVMs to resolve MagicDNS (100.64.0.0/10) when server.dev is enabled
    package = inputs.tangled.packages.${system}.spindle.overrideAttrs (old: {
      postPatch = (old.postPatch or "") + ''
        substituteInPlace spindle/engines/microvm/dns_proxy.go \
          --replace-fail '"net"' $'"net"\n\t"os"' \
          --replace-fail 'filterDNSResponse(resp)' 'if os.Getenv("SPINDLE_SERVER_DEV") != "true" { filterDNSResponse(resp) }'
      '';
    });
    keyPath = spindleKey;
    contact.email = tangled.contact;
    server = {
      inherit (tangled) owner;
      hostname = tangled.spindle.host;
      listenAddr = "127.0.0.1:${toString spindlePort}";
      # Reaching the knot's MagicDNS address (100.64.0.0/10) requires dev mode
      # in the pinned spindle, which also relaxes microVM network restrictions;
      # admission stays closed to the owner's DID.
      dev = true;
      # Only the owner's repositories run here.
      admission = "closed";
      # One guest at a time: it takes 10 GiB of homelab's 15.
      maxJobCount = 1;
      priorityKnots = [ tangled.knot.host ];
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
        # maxJobCount limits concurrent pipelines, not concurrent workflows in a
        # pipeline; cap total guest memory/vCPUs to one guest (10240 MiB guest +
        # spindle's 96 MiB runnerBufferMiB overhead) so gate.yml and
        # checkmate.yml serialize on homelab's 15 GiB / 8 cores.
        limits.total = {
          memoryMiB = 10496;
          vcpus = 6;
        };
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

  # Service authentication resolves the knot's did:web through idresolver,
  # whose SSRF dialer lifts its private-IP block only with IDRESOLVER_DEV=1.
  systemd.services.spindle.environment.IDRESOLVER_DEV = "1";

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

  # Serve, not Funnel: only tailnet devices (including the knot and
  # luvus-deliver) reach https://${tangled.spindle.host}. Clear any leftover
  # Funnel rule on 443 from nixbot before publishing privately.
  dotfiles.tailscale.https.spindle = {
    port = 443;
    funnel = false;
  };
  systemd.services.spindle-serve = {
    description = "Tailscale Serve for the Tangled spindle";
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
      ExecStartPre = [
        config.dotfiles.tailscale.waitForBackend
        "-${config.dotfiles.tailscale.serve} funnel --https=${toString config.dotfiles.tailscale.https.spindle.port} off"
      ];
      ExecStart = "${config.dotfiles.tailscale.serve} serve --bg --https=${toString config.dotfiles.tailscale.https.spindle.port} ${toString spindlePort}";
      ExecStop = "${config.dotfiles.tailscale.serve} serve --https=${toString config.dotfiles.tailscale.https.spindle.port} off";
    };
  };
}
