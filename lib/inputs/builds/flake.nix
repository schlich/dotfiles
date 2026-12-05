{
  description = "Honeycomb input group: building, caching and inspecting Nix";

  inputs = {
    # Numtide's Rust reimplementation of the Nix client, which nixpkgs lacks.
    iets.url = "github:numtide/iets";
    # grpc:// stores: homelab's daemon and every remote host's client plugin.
    nix-grpc-store.url = "github:Mic92/nix-grpc-store";
    # Tangled's knot (the forge that holds this repository) and spindle (its
    # CI), both run on homelab (docs/delivery/tangled.md).
    tangled.url = "git+https://tangled.org/@tangled.org/core";
    # nixbot builds gateChecks for luvus-deliver until the spindle's gate is
    # live (docs/delivery/nixbot.md, docs/delivery/tangled.md).
    nixbot.url = "github:Mic92/nixbot";
    # Local binary-cache routing proxy (EMA latency + SQLite route cache).
    ncro.url = "github:manic-systems/ncro";
    gen-inspect.url = "github:sini/gen-inspect";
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
