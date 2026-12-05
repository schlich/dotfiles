{ lib, pkgs }:

# Track upstream marimo `main` for the host protocol extensions from
# marimo-team/marimo#12224 (and its merged stack, including marimo.breakpoints),
# which landed after 0.26.1. Like 0.26, it drops loro and needs msgspec 0.22
# (newer than nixpkgs' 0.21), so marimo gets its own msgspec rather than the
# whole package set taking it. Because the GitHub archive omits the prebuilt
# frontend (`marimo/_static`) and Copilot LSP bundle (`marimo/_lsp`) that PyPI
# sdists include, build them in `marimoFrontend` and copy them in before
# `uv_build`. Drop this file for pkgs.marimo once nixpkgs ships a release
# containing #12224.
let
  python3Packages = pkgs.python3Packages;

  version = "0.26.1-unstable-2026-12-05";
  rev = "748136961df0b38703f1306b815d152c49d29582";

  src = pkgs.fetchFromGitHub {
    owner = "marimo-team";
    repo = "marimo";
    inherit rev;
    hash = "sha256-8iycG7OKkOhfkjBH9gbeDKEw9PzeRDMRGGHgyfKqLJE=";
  };

  pnpm = pkgs.pnpm_12;
  pnpmWorkspaces = [
    "@marimo-team/frontend..."
    "@marimo-team/lsp"
  ];

  marimoFrontend = pkgs.stdenvNoCC.mkDerivation (finalAttrs: {
    pname = "marimo-frontend";
    inherit version src pnpmWorkspaces;

    pnpmDeps = pkgs.fetchPnpmDeps {
      inherit (finalAttrs)
        pname
        version
        src
        pnpmWorkspaces
        ;
      inherit pnpm;
      fetcherVersion = 5;
      hash = "sha256-/rqlCavS94X1XkCcvcVSdgQW1Yy1eKf5Rvzjon3WO+8=";
    };

    nativeBuildInputs = [
      pkgs.nodejs_26
      pnpm
      pkgs.pnpmConfigHook
    ];

    buildPhase = ''
      runHook preBuild

      export pnpm_config_verify_deps_before_run=false
      pnpm --offline --filter @marimo-team/llm-info codegen
      pnpm --offline --filter @marimo-team/client build
      NODE_ENV=production pnpm --offline --filter @marimo-team/frontend build
      pnpm --offline --filter @marimo-team/lsp build

      runHook postBuild
    '';

    installPhase = ''
      runHook preInstall

      mkdir -p $out/_static $out/_lsp/copilot
      cp -R frontend/dist/* $out/_static/
      rm -rf $out/_static/export_demos
      cp docs/_static/CLAUDE.md $out/_static/CLAUDE.md

      cp packages/lsp/dist/index.cjs $out/_lsp/
      if [ -d packages/lsp/dist/copilot/dist ]; then
        cp -R packages/lsp/dist/copilot/dist/. $out/_lsp/copilot/
      elif [ -d packages/lsp/dist/dist ]; then
        cp -R packages/lsp/dist/dist/. $out/_lsp/copilot/
      else
        cp -R packages/lsp/dist/. $out/_lsp/copilot/
      fi
      cp packages/lsp/node_modules/@github/copilot-language-server/LICENSE $out/_lsp/copilot/LICENSE

      runHook postInstall
    '';
  });

  msgspec = python3Packages.msgspec.overridePythonAttrs (_: rec {
    version = "0.22.0";
    src = pkgs.fetchFromGitHub {
      owner = "msgspec";
      repo = "msgspec";
      tag = version;
      hash = "sha256-ZCimTcAcFLWtmX0c8AqlkFD8KEgciHoNH63qvwArzak=";
    };
    # nixpkgs' big-endian Ext.code patch is part of 0.22.0.
    patches = [ ];
  });

  marimo = (python3Packages.marimo.override { inherit msgspec; }).overridePythonAttrs (old: {
    inherit version src;
    postPatch = ''
      substituteInPlace pyproject.toml \
        --replace-fail 'uv_build>=0.8.3,<0.14.0' 'uv_build>=0.8.3'
    '';
    preBuild = ''
      rm -rf marimo/_static marimo/_lsp
      cp -R ${marimoFrontend}/_static marimo/_static
      cp -R ${marimoFrontend}/_lsp marimo/_lsp
      chmod -R u+w marimo/_static marimo/_lsp
    '';
    # `marimo --version` reports pyproject.toml's 0.26.1 rather than our
    # unstable snapshot suffix, so skip nixpkgs' versionCheckHook and verify
    # the host-protocol modules import instead.
    nativeCheckInputs = [ ];
    pythonImportsCheck = [
      "marimo"
      "marimo._server.host"
      "marimo._server.extensions.breakpoints"
    ];
    dependencies = lib.filter (dep: (dep.pname or "") != "loro") old.dependencies;
    meta = old.meta // {
      changelog = "https://github.com/marimo-team/marimo/commits/${rev}";
    };
  });
in
python3Packages.toPythonApplication marimo
