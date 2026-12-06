{ ... }:

{
  imports = [
    ./shell/cli.nix
    ./vcs/dagger.nix
    ./desktop/desktop.nix
    ./shell/devenv.nix
    ./desktop/dicta.nix
    ./desktop/hex.nix
    ./desktop/input-stack.nix
    ./vcs/jj-hunk/jj-hunk.nix
    ./multiplexers/luvus.nix
    ./shell/nu-plugin-ghostty
    ./shell/shell.nix
    ./ssh/ssh.nix
    ./vcs/vcs.nix
    ./shell/yazi.nix
  ];
}
