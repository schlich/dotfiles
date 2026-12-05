{ lib, pkgs }:

# marimo 0.26 ships the Pair CLI (`marimo pair`) that the marimo-pair skill
# drives; nixpkgs still has 0.25. 0.26 drops loro with the retired real-time
# collaboration, and needs msgspec 0.22, newer than nixpkgs' 0.21, so marimo
# gets its own msgspec rather than the whole package set taking it. Its sdist
# also moved the uv_build upper bound that nixpkgs' postPatch relaxes. Bump
# `version` and `hash` together; drop this file for pkgs.marimo once nixpkgs
# ships 0.26.
let
  python3Packages = pkgs.python3Packages;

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

  marimo = (python3Packages.marimo.override { inherit msgspec; }).overridePythonAttrs (old: rec {
    version = "0.26.1";
    src = pkgs.fetchPypi {
      pname = "marimo";
      inherit version;
      hash = "sha256-XCQB5HO4SXV5wdTI/48Y23zQ8ENPTRHg30wB9lh3ndY=";
    };
    postPatch = ''
      substituteInPlace pyproject.toml \
        --replace-fail 'uv_build>=0.8.3,<0.14.0' 'uv_build>=0.8.3'
    '';
    dependencies = lib.filter (dep: (dep.pname or "") != "loro") old.dependencies;
    meta = old.meta // {
      changelog = "https://github.com/marimo-team/marimo/releases/tag/${version}";
    };
  });
in
python3Packages.toPythonApplication marimo
