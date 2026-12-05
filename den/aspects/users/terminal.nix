{

  # Every Home Manager host: the Nushell configuration and the command-line
  # tools it hooks (Starship, Atuin, zoxide, carapace, direnv), git, jj, ssh.
  # interface.nix only declares the dotfiles.primary options here; its
  # launchers and checks need the desktop tooling below.
  den.aspects.user-shell.homeManager.imports = [
    ../../../modules/home
    ../../../modules/tooling/interface.nix
    ../../../modules/programs/shell/cli.nix
    ../../../modules/programs/shell/shell.nix
    ../../../modules/programs/ssh/ssh.nix
    ../../../modules/programs/vcs/vcs.nix
    ../../../modules/programs/shell/yazi.nix
    # Agents enter devenv projects on servers too, such as T3 Code's on
    # homelab, whose `.envrc` needs the devenv command.
    ../../../modules/programs/shell/devenv.nix
    # Luvus and its server, which run this repository's task board on every
    # host an agent works from.
    ../../../modules/programs/multiplexers/luvus.nix
    # The knowledge base CLI + sync timer and headless AI CLIs (Claude Code,
    # Codex, OpenCode, Antigravity CLI) with shared skills and MCP servers.
    ../../../modules/tooling/knowledge/iwe.nix
    ../../../modules/tooling/ai/claude/claude-code.nix
    ../../../modules/tooling/ai/clients/codex.nix
    ../../../modules/tooling/ai/clients/opencode.nix
  ];

  # Servers with a Home Manager user: remote editor helpers without pulling in
  # desktop GUI closures, and a high-contrast hostname badge so server shells
  # stand out from local workstation panes.
  den.aspects.user-server.homeManager = {
    imports = [
      ../../../modules/tooling/editors/zed-remote-server.nix
    ];
    dotfiles.shell.hostBadge.enable = true;
  };

  # Workstations only: terminals, editors, agent clients, desktop apps and
  # the user services that go with them. modules/programs repeats the shell
  # files above, which the module system imports once.
  den.aspects.user-desktop.homeManager.imports = [
    ../../../modules/tooling/terminals/kitty.nix
    ../../../modules/tooling/terminals/ghostty.nix
    ../../../modules/tooling/terminals/rex.nix
    ../../../modules/tooling/terminals/taskers
    ../../../modules/tooling/terminals/webterm
    ../../../modules/tooling/editors/helix.nix
    ../../../modules/tooling/editors/zed.nix
    ../../../modules/tooling/keymap-checks
    ../../../modules/tooling/ai/shared/plugins.nix
    ../../../modules/tooling/ai/clients/t3code/t3code.nix
    ../../../modules/tooling/ai/clients/continuum-ide.nix
    ../../../modules/tooling/ai/clients/opencode-desktop.nix
    ../../../modules/tooling/ai/claude/claude-desktop.nix
    ../../../modules/tooling/ai/clients/copilot.nix
    ../../../modules/home/files.nix
    ../../../modules/home/packages.nix
    ../../../modules/home/session/services.nix
    ../../../modules/programs
  ];

  den.aspects.user-desktop.homeManager.dotfiles = {
    codex.desktop.enable = true;
    opencode.desktop.enable = true;
  };
}
