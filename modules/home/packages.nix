{
  inputs,
  lib,
  pkgs,
  ...
}:

let
  acreomApp =
    let
      pname = "acreom";
      version = "1.20.3";
      src = pkgs.fetchurl {
        url = "https://github.com/Acreom/app/releases/download/v${version}/acreom-${version}.AppImage";
        hash = "sha256-pIUZGkMw0ghn8SDkZIo6SjNRdadZ+hAiEBmrckEgXoQ=";
      };
      appimageContents = pkgs.appimageTools.extract { inherit pname version src; };
    in
    pkgs.appimageTools.wrapType2 {
      inherit pname version src;

      extraInstallCommands = ''
        install -Dm444 ${appimageContents}/acreom.desktop -t $out/share/applications/
        install -Dm444 ${appimageContents}/acreom.png -t $out/share/icons/hicolor/512x512/apps/
        substituteInPlace $out/share/applications/acreom.desktop \
          --replace-fail 'Exec=AppRun --no-sandbox %U' 'Exec=acreom --no-sandbox %U'
      '';

      meta = {
        description = "A local-first knowledge base for developers";
        homepage = "https://acreom.com";
        changelog = "https://github.com/Acreom/app/releases/tag/v${version}";
        license = pkgs.lib.licenses.gpl3Only;
        mainProgram = pname;
        platforms = [ "x86_64-linux" ];
      };
    };
  jev = import ../../jev/package.nix { inherit pkgs; };
  # marimo 0.26, whose `marimo pair` CLI the marimo-pair skill uses.
  marimo = import ../tooling/knowledge/marimo-package.nix { inherit lib pkgs; };
  # Opens a URL in Quest Browser over ADB. A localhost URL is reverse-forwarded
  # so the headset reaches this machine's port without an IP address.
  questOpen = pkgs.writeNuScriptBin "quest-open" ''
    def main [url: string = "https://localhost:8081/"] {
      let adb = "${pkgs.android-tools}/bin/adb"
      let devices = (^$adb devices | lines | skip 1 | where $it =~ '\tdevice$')
      if ($devices | is-empty) {
        error make {msg: "No headset is connected over ADB. Enable developer mode, connect it by USB, and accept the debugging prompt in the headset."}
      }
      let parsed = ($url | url parse)
      if $parsed.host in ["localhost" "127.0.0.1"] {
        let port = if ($parsed.port | is-empty) { if $parsed.scheme == "https" { "443" } else { "80" } } else { $parsed.port }
        ^$adb reverse $"tcp:($port)" $"tcp:($port)"
      }
      ^$adb shell am start -a android.intent.action.VIEW -d $url com.oculus.browser
    }
  '';
  nixOtel = pkgs.writeNuScriptBin "nix-otel" ''
    # Run the pinned Determinate Nix CLI with local trace export enabled.
    def main [...args: string] {
      if ($args | is-empty) {
        error make {msg: "Pass a Nix subcommand, for example: nix-otel build --no-link path:."}
      }
      $env.OTEL_EXPORTER_OTLP_ENDPOINT = (
        $env.OTEL_EXPORTER_OTLP_ENDPOINT? | default "http://127.0.0.1:4318"
      )
      ^nix run "https://flakehub.com/f/DeterminateSystems/nix-src/3.23.1" -- ...$args
    }
  '';
  # Pushes this machine's builds of the flake checks to the schlich Cachix
  # cache, which GitHub Actions reads, so runners download what only this
  # flake builds, such as cross.stream, instead of compiling it.
  cachixSeed = pkgs.writeShellApplication {
    name = "cachix-seed";
    runtimeInputs = [ pkgs.cachix ];
    text = ''
      exec ${lib.getExe pkgs.nushell} --no-config-file ${../../tools/cachix-seed.nu} "$@"
    '';
    meta.description = "Push this machine's builds of the flake checks to Cachix";
  };
  wland =
    let
      pname = "wland";
      version = "0.1.0-261124-3c987e5";
    in
    pkgs.stdenvNoCC.mkDerivation {
      inherit pname version;

      src = pkgs.fetchurl {
        url = "https://github.com/pithings/wland/releases/download/v${version}/wland.tgz";
        hash = "sha256-x5zrz+MEnF2aSfreR6gfgdjG8v6VRYOeejWlSKPKahE=";
      };

      nativeBuildInputs = [
        pkgs.brotli
        pkgs.makeWrapper
      ];

      installPhase = ''
        runHook preInstall

        mkdir -p "$out/lib/wland/zig-out/bin" "$out/bin"
        cp -r dist package.json LICENSE "$out/lib/wland/"

        # Decompress the statically linked baseline x86_64 wlandr relay into
        # zig-out/bin/wlandr (which dist/index.mjs checks before unpacking to
        # XDG_CACHE_HOME) and expose it on PATH too.
        brotli -dc dist/wlandr-linux-x64.br > "$out/lib/wland/zig-out/bin/wlandr"
        chmod 755 "$out/lib/wland/zig-out/bin/wlandr"
        ln -s "$out/lib/wland/zig-out/bin/wlandr" "$out/bin/wlandr"

        makeWrapper "${lib.getExe pkgs.nodejs}" "$out/bin/wland" \
          --add-flags "$out/lib/wland/dist/cli.mjs"

        runHook postInstall
      '';

      meta = {
        description = "Wayland apps, composited in the browser: a Wayland compositor in WebAssembly";
        homepage = "https://github.com/pithings/wland";
        changelog = "https://github.com/pithings/wland/releases/tag/v${version}";
        license = [
          lib.licenses.mpl20
          lib.licenses.mit
        ];
        sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
        mainProgram = "wland";
        platforms = [ "x86_64-linux" ];
      };
    };
in
{
  home.packages = with pkgs; [
    (callPackage ./openchamber/openchamber.nix { })
    xdg-user-dirs
    bubblewrap
    # The Antigravity app: once signed in, ai-usagebar reads the quota from
    # its saved Google session, which the CLI's `agy` server does not expose.
    antigravity-ide
    eilmeldung
    acreomApp
    super-productivity
    jabref
    element-desktop
    discord
    github-desktop
    zapzap
    marimo
    nodejs
    ty
    wget
    nix-tree
    nix-du
    rom
    graphviz
    systemctl-tui
    systemd-manager-tui
    mission-center
    nix-search-tv
    lsp-ai
    pixi
    uv
    glow
    gcc
    nil
    nixd
    swaylock
    pavucontrol
    vscode-json-languageserver
    xwayland-satellite
    dhall
    skills
    gcr_4
    diffedit3
    dust
    font-awesome
    fx
    monaspace
    nerd-font-patcher
    nerd-fonts.symbols-only
    pandoc
    prek
    stripe-cli
    wl-clipboard-rs
    gh-stack
    jev
    questOpen
    nixOtel
    cachix
    cachixSeed
    wland
    inputs.xs.packages.${pkgs.stdenv.hostPlatform.system}.default
    (import ../programs/desktop/ai-usagebar-package.nix { inherit inputs pkgs; })
    (import ../tooling/ai/claude/fieldnotes-package.nix { inherit inputs lib pkgs; })
  ];

  dotfiles.nixpkgsWatch = {
    acreom = {
      inherit (acreomApp) version;
      repo = "Acreom/app";
      reason = "replace acreomApp, the release AppImage modules/home/packages.nix wraps, with pkgs.acreom";
    };
    openchamber = {
      inherit (pkgs.callPackage ./openchamber/openchamber.nix { }) version;
      reason = "replace modules/home/openchamber/openchamber.nix, a build of the npm release, with pkgs.openchamber in modules/home/packages.nix";
    };
    marimo = {
      repo = "marimo-team/marimo";
      fix = "https://github.com/marimo-team/marimo/pull/12224";
      reason = "replace modules/tooling/knowledge/marimo-package.nix (marimo main with PR #12224 host API extensions and its own msgspec 0.22) with pkgs.marimo in modules/home/packages.nix and modules/tooling/terminals/rex-notebooks/default.nix";
    };
    wland = {
      inherit (wland) version;
      repo = "pithings/wland";
      reason = "replace wland, the release tarball modules/home/packages.nix wraps, with pkgs.wland";
    };
    ai-usagebar.reason = "replace modules/programs/desktop/ai-usagebar-package.nix (the ai-usagebar input's package, with sqlite added, tests skipped, and libsecret + antigravity-cli wrapped into PATH) with pkgs.ai-usagebar, and drop the ai-usagebar input";
  };
}
