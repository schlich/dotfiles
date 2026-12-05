{ ... }:

{
  imports = [
    ../base/base.nix
    ./codex.nix
    ./desktop.nix
    ../base/user
    ./docker.nix
    ../base/files.nix
  ];
}
