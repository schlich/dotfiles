{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:

# The keymap rules, checked in the configured terminal programs two ways:
#
# - Bombadil types at random and checks that the current mode stays on
#   screen, a prefix key shows the keys that follow it, and Esc returns to
#   the base mode. The specifications are in tests/bombadil.
# - ./mode-hints.nu enters each documented mode one key at a time, through
#   nu_plugin_ghostty, and checks the mode label and the hint line's keys
#   against the documentation.
#
# Both run with this home's other tooling checks in the flake's home-manager
# check.
let
  bombadil = import ../../../lib/bombadil.nix { inherit lib pkgs; };
  modeHints = import ./mode-hints.nix { inherit inputs lib pkgs; };
  fieldnotes = import ../ai/claude/fieldnotes-package.nix { inherit inputs pkgs; };
  jjShape = inputs.jj-graph.packages.${pkgs.stdenv.hostPlatform.system}.jj-shape;
  jj = lib.getExe pkgs.jujutsu;
  jjShapeSetup = ''
    export JJ_USER=Tester JJ_EMAIL=tester@example.com
    ${jj} git init --quiet .
    printf 'one\n' > a.txt
    ${jj} describe --quiet -m "first change"
    ${jj} new --quiet -m "second change"
  '';
  jjShapeCommand = [
    "${pkgs.coreutils}/bin/env"
    "JJ_SHAPE_JJ=${jj}"
    "JJ_GRAPH_JJ=${jj}"
    "PATH=${
      lib.makeBinPath [
        pkgs.jujutsu
        pkgs.git
        pkgs.gnutar
      ]
    }"
    (lib.getExe jjShape)
    "tui"
  ];
  # Offline in the build sandbox, every Fieldnotes source fails at once and
  # its panel shows the error; the modes and keys work all the same.
  fieldnotesSetup = ''
    export XDG_STATE_HOME="$HOME/.local/state" FIELDNOTES_POLL_SECONDS=600
  '';
in
{
  dotfiles.tooling.checks = lib.mkMerge [
    {
      jj-shape-keymap = bombadil.terminalCheck {
        name = "jj-shape-keymap";
        specification = "jj-shape.ts";
        command = jjShapeCommand;
        setup = jjShapeSetup;
      };

      jj-shape-mode-hints = modeHints {
        name = "jj-shape";
        case = "jj-shape";
        command = jjShapeCommand;
        setup = jjShapeSetup;
      };

      yazi-keymap = bombadil.terminalCheck {
        name = "yazi-keymap";
        specification = "yazi.ts";
        command = [
          (lib.getExe config.programs.yazi.package)
          "."
        ];
        setup = ''
          mkdir docs
          printf 'hello\n' > a.txt
          printf 'notes\n' > docs/b.txt
        '';
      };

      fieldnotes-keymap = bombadil.terminalCheck {
        name = "fieldnotes-keymap";
        specification = "fieldnotes.ts";
        command = [ (lib.getExe fieldnotes) ];
        setup = fieldnotesSetup;
      };

      fieldnotes-mode-hints = modeHints {
        name = "fieldnotes";
        case = "fieldnotes";
        command = [ (lib.getExe fieldnotes) ];
        setup = fieldnotesSetup;
      };
    }
    (lib.mkIf config.programs.helix.enable {
      helix-keymap = bombadil.terminalCheck {
        name = "helix-keymap";
        specification = "helix.ts";
        command = [
          (lib.getExe config.programs.helix.package)
          "notes.txt"
        ];
        setup = ''
          printf 'one\ntwo\nthree\n' > notes.txt
        '';
      };
    })
  ];

  dotfiles.nixpkgsWatch.bombadil = bombadil.watch;
}
