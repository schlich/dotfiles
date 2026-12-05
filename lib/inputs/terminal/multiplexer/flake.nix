{
  description = "Honeycomb input group: Rex terminal multiplexer and integrations";

  inputs = {
    # Terminal multiplexer with a server and CLI; not in nixpkgs.
    rex.url = "https://pkgs.superlogical.com/rex/nix/stable.tar.gz";
    # Interactive terminal attach client for local Rex servers; not in nixpkgs.
    rex-attach.url = "github:nivox/rex-attach";
    # Helix (Steel) plugin and companion Rex Lua module for Rex terminal
    # workspace integration.
    rex-hx.url = "github:schlich/rex-hx";
    # Nushell hooks for Rex: command timing, OSC 7501 status, and nurx picker.
    nu-rex-integration = {
      url = "github:fdncred/nu-rex-integration";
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
