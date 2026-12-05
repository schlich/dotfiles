{ config, ... }:
{
  den.aspects.asus-platform = {
    meta = config.myConfig.aspectPolicy.storage;
    nixos.imports = [ ../../../hosts/asus/default.nix ];
  };

  den.aspects.asus-storage = {
    meta = config.myConfig.aspectPolicy.storage;
    nixos.imports = [ ../../../hosts/asus/storage-internal.nix ];
  };

  den.aspects.asus-usb-hardware = {
    meta = config.myConfig.aspectPolicy.storage;
    nixos.imports = [ ../../../hosts/asus/hardware-configuration.nix ];
  };

  den.aspects.homelab-platform = {
    meta = config.myConfig.aspectPolicy.server;
    nixos.imports = [
      ../../../hosts/homelab/default.nix
      ../../../modules/nixos/homelab/homelab.nix
      ../../../modules/nixos/homelab/homelab-cache.nix
      ../../../modules/nixos/homelab/homelab-builder.nix
      ../../../modules/nixos/homelab/homelab-grpc-store.nix
      ../../../modules/nixos/builds/forge/tangled.nix
      # The gate luvus-deliver waits for until the spindle's is live.
      ../../../modules/nixos/builds/forge/nixbot.nix
    ];
  };

  den.aspects.headless = {
    meta = config.myConfig.aspectPolicy.server;
    nixos.imports = [ ../../../modules/nixos/base/headless.nix ];
  };
}
