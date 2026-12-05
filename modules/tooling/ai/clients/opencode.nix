{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.dotfiles.opencode;
  agentSource = ../../../../copilot/plugins/jj-flake-vigilance/agents;
  skills = import ../shared/shared-skills.nix { inherit inputs; };
  adaptAgentTools =
    replacement: file:
    lib.concatMapStringsSep "\n" (line: if lib.hasPrefix "tools:" line then replacement else line) (
      lib.splitString "\n" (builtins.readFile file)
    );
  # The claude-agent provider runs Claude Code through the Agent SDK and
  # needs claude 2.1.248 or later; point it at the one installed here
  # rather than whatever `claude` comes first on PATH.
  opencodePackage = pkgs.writeNuScriptBin "opencode" (
    if cfg.desktop.enable then
      ''
        def --wrapped main [...args] {
          $env.OPENCODE_CLAUDE_PATH = "${lib.getExe config.programs.claude-code.package}"
          ^${pkgs.secretspec}/bin/secretspec run --file ${../../../secretspec.toml} --provider keyring --profile default --reason "OpenCode invocation" -- ${pkgs.opencode}/bin/opencode ...$args
        }
      ''
    else
      ''
        def --wrapped main [...args] {
          $env.OPENCODE_CLAUDE_PATH = "${lib.getExe config.programs.claude-code.package}"
          ^${pkgs.opencode}/bin/opencode ...$args
        }
      ''
  );

  # jj-graph's OpenCode plugin (github:schlich/jj-graph): its tools and the
  # jj graph, and the workflow views that were plugins/workflow-status —
  # version control, CI, background jobs, luvus tasks, and the NixOS switch,
  # in the TUI's sidebar and workflow panel and in the desktop app's composer
  # pill and Workflow tab. The workflow views run these programs by store
  # path, so they read the same Git and JJ configuration as the shell
  # whatever PATH OpenCode inherits.
  system = pkgs.stdenv.hostPlatform.system;
  jjGraphPlugin = inputs.jj-graph.packages.${system}.opencode-plugin.withWorkflowTools {
    git = "${config.programs.git.package}/bin/git";
    jj = "${config.programs.jujutsu.package}/bin/jj";
    gh = "${pkgs.gh}/bin/gh";
    xs = "${inputs.xs.packages.${system}.default}/bin/xs";
    luvus = "${
      import ../../../programs/multiplexers/luvus-package.nix { inherit inputs lib pkgs; }
    }/bin/luvus";
    xdgOpen = "${pkgs.xdg-utils}/bin/xdg-open";
    wlCopy = "${pkgs.wl-clipboard}/bin/wl-copy";
    # The repository nixos-switch-main applies (modules/nixos/fleet/system-switch.nix).
    switchRepository = "schlich/dotfiles";
  };
in
{
  imports = [ ../shared/common.nix ];

  options.dotfiles.opencode.desktop.enable =
    lib.mkEnableOption "OpenCode keyring wrapper and workstation-only MCP servers";

  config = {
    # jj-graph's package type-checks its server and desktop parts, runs its
    # tests (the workflow views' included), and builds the desktop bundle.
    # The TUI parts' OpenTUI types are not available, so they are only
    # transpiled, here, with the store-path tools.ts in place.
    dotfiles.tooling.checks.opencode-jj-graph =
      pkgs.runCommandLocal "opencode-jj-graph-check" { nativeBuildInputs = [ pkgs.bun ]; }
        ''
          export HOME="$TMPDIR/home"
          mkdir -p "$HOME"
          test -s ${jjGraphPlugin}/gui-experimental.cjs
          grep -q '"/nix/store/' ${jjGraphPlugin}/workflow/tools.ts
          for file in ${jjGraphPlugin}/tui.tsx ${jjGraphPlugin}/workflow/tui.tsx ${jjGraphPlugin}/workflow/tools.ts; do
            bun build --no-bundle "$file" --outdir "$TMPDIR/transpiled" > /dev/null
          done
          touch "$out"
        '';

    xdg.configFile = lib.mapAttrs' (
      _: plugin: lib.nameValuePair "opencode/plugins/${plugin.target}" { source = plugin.source; }
    ) config.dotfiles.tooling.opencodeConfig;

    programs.opencode = {
      enable = true;
      # Keep OpenCode's own config writable while applying these defaults.
      mutableSettings = true;
      package = opencodePackage;
      enableMcpIntegration = true;
      inherit skills;
      context = ../shared/global-agent-instructions.md;
      # Copilot agents declare tools as a list, while OpenCode expects a boolean
      # map. Adapt only the copies installed in OpenCode's config.
      agents = {
        project-specialist = adaptAgentTools "" "${agentSource}/project-specialist.agent.md";
        trunk-triage = adaptAgentTools "tools: { bash: false, edit: false, write: false, patch: false, task: false }" "${agentSource}/trunk-triage.agent.md";
      };
      settings = {
        # OpenCode's built-in shell tool denylists Nushell and falls back to Bash;
        # denying it removes the tool so shell work goes through the `nushell` MCP
        # server's `evaluate` tool instead.
        permissions = [
          {
            action = "shell";
            resource = "*";
            effect = "deny";
          }
        ];
        command.init-repo = {
          description = "Initialize the current directory as a Nix, Nushell, and Jujutsu project.";
          agent = "build";
          template = ''
            Initialize a new repository in the current directory. The project requirements are:

            - Use Nix as the default environment and package-management tool. Create a flake and development shell targeting only x86_64-linux for all flake outputs unless explicitly asked for more.
            - Use Nushell for project scripts and automation rather than Bash where shell tooling is needed.
            - Use Jujutsu as the version-control interface, initialized with a Git backend for interoperability.
            - Add only the minimal repository metadata, ignores, and documentation needed for the chosen project shape.

            First inspect the directory and any supplied requirements. Do not overwrite or discard existing work. Ask one concise question only if the language, application type, or another material project decision is genuinely ambiguous.

            User requirements: $ARGUMENTS
          '';
        };
        mcp = {
          # `nix run github:utensils/mcp-nixos` takes seconds to start, and
          # OpenCode's 2026-07-28 `server/discover` probe can time out first;
          # the late reply then makes it refuse the fallback `initialize`
          # ("connection is serving the 2026-07-28 protocol"), and the
          # server drops out of the session. Skip the probe. Home Manager
          # replaces the shared entry with this one whole, so repeat its
          # command.
          nix =
            let
              server = config.programs.mcp.servers.nix;
            in
            {
              type = "local";
              command = [ server.command ] ++ server.args;
              protocol = "legacy";
              enabled = true;
            };
          github = {
            type = "remote";
            url = "https://api.githubcopilot.com/mcp/";
            enabled = true;
          };
        }
        // lib.optionalAttrs cfg.desktop.enable {
          chrome-devtools =
            let
              server = import ../mcp/chrome-devtools-mcp.nix;
            in
            {
              type = "local";
              command = [ server.command ] ++ server.args;
              enabled = true;
            };
          stitch = {
            type = "remote";
            url = "https://stitch.googleapis.com/mcp";
            enabled = true;
            oauth = false;
            headers.X-Goog-Api-Key = "{env:STITCH_API_KEY}";
          };
        };
        # jj-graph's plugin (github:schlich/jj-graph): its tools (dry_run,
        # apply_plan, verify_stack, ...) and the jj graph panel, with its own
        # jj-graph binary, and the workflow views (jjGraphPlugin above).
        # Issue workers follow it through the jj-graph-workflow skill;
        # verify_stack runs each repository's jjr.verify-command
        # (modules/programs/vcs/vcs.nix).
        plugins = [ { package = "${jjGraphPlugin}"; } ];
        server.hostname = "localhost";
        # Bill the GitHub Copilot and ChatGPT subscriptions, which sign in with
        # `opencode auth login`, and the Claude subscription through the
        # claude-agent provider, which bills the user's Claude Code login: sign
        # in with `claude`, then pick Claude Agent in `/connect`.
        enabled_providers = [
          "github-copilot"
          "openai"
          "claude-agent"
        ];
      };
    };

    dotfiles.tooling.ai.opencode = {
      command = "${config.programs.opencode.package}/bin/opencode";
      automation = ''
        let model = $env.AI_RUN_MODEL?
        if $model == null {
          ^${config.programs.opencode.package}/bin/opencode run --agent $agent --auto $prompt
        } else {
          ^${config.programs.opencode.package}/bin/opencode run --agent $agent --model $model --auto $prompt
        }
      '';
    };
  };
}
