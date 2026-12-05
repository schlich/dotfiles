{
  lib,
  pkgs,
  ...
}:

let
  dagger = import ./dagger-package.nix { inherit lib pkgs; };
in
{
  # `dagger check` builds the flake checks in containers, on this machine or
  # on Dagger's Cloud Engines (docs/delivery/dagger.md).
  home.packages = [ dagger ];

  dotfiles.nixpkgsWatch.dagger = {
    inherit (dagger) version;
    repo = "dagger/dagger";
    reason = "replace modules/programs/vcs/dagger-package.nix with pkgs.dagger in dagger.nix and flake.nix";
  };
}
