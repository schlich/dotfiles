{
  description = "Honeycomb input group: Den and the libraries it evaluates with";

  inputs = {
    den.url = "github:denful/den/v0.18.0";
    # Den reads nix-effects and gen-schema from the consuming flake's inputs
    # (den nix/lib/fx.nix and schema.nix), and gen-schema reads gen-algebra
    # from its own. Without them each fetches the revision its CI lock pins
    # as a GitHub .zip archive with builtins.fetchTarball, which iets, the
    # `nix` on PATH, cannot unpack (issue #255). Pinned to those same
    # revisions: move them with Den.
    nix-effects = {
      url = "github:denful/nix-effects/c3c68a45deb892d028711eeff8b80937e30a90dd";
      # Only its checks use nix-unit; Den needs `lib`.
      inputs.nix-unit.follows = "";
    };
    # Sources only: gen-schema's flake `lib` never passes gen-algebra in, so
    # the root flake builds that `lib` from these two (flake.nix).
    gen-schema = {
      url = "github:sini/gen-schema/4bd0f6eb1799bf3c38eb3707419157b1f70eb1f5";
      flake = false;
    };
    gen-algebra = {
      url = "github:sini/gen-algebra/dd682674edad388c439c6f2b08f84c31feec1b68";
      flake = false;
    };
  };

  # `sources` are this group's inputs, with those of the groups inside it,
  # by name; `paths` say where each sits, as `nix flake update` names it.
  outputs =
    inputs:
    let
      own = removeAttrs inputs [ "self" ];
    in
    {
      sources = own;
      paths = builtins.mapAttrs (name: _: name) own;
    };
}
