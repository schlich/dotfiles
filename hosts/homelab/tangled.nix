# Where this repository lives on Tangled, and who owns it. Everything here
# is public: DIDs and hostnames are published by design. The knot and
# spindle modules (modules/nixos/builds/tangled.nix) assert that the
# hostnames match homelab's tailnet names; luvus-deliver, the switch units,
# and the workflow-status plugin read the rest. docs/delivery/tangled.md says
# how each was created.
rec {
  # The account (schlich.tngl.sh) that owns the knot, the spindle, and the
  # repository. tangled.org verifies the knot's and spindle's owner against
  # it when they are registered.
  owner = "did:plc:cnyy2sz5ddr4gls245vjgbrd";
  handle = "schlich.tngl.sh";
  # Served by the knot's and spindle's describe endpoints.
  contact = "ty.schlich@gmail.com";

  # The knot runs as its own tailnet node, so its did:web identity does not
  # depend on homelab's name. Funnel publishes its HTTPS on 443; git over
  # ssh reaches it on the tailnet only, on sshPort.
  knot = {
    node = "knot";
    host = "knot.tail338351.ts.net";
    sshPort = 2223;
  };

  # The spindle answers on homelab's own name, through Funnel on 443.
  spindle = {
    host = "homelab.tail338351.ts.net";
    url = "https://${spindle.host}";
  };

  # The dotfiles repository: its DID names it in the spindle's API, and its
  # owner-relative path names it in clone URLs.
  repo = {
    name = "dotfiles";
    did = "did:plc:3ta3pjip7mu36b7dnznhoyri";
    # Clones over HTTPS need no key: the switch units and the spindle read
    # the repository this way.
    https = "https://${knot.host}/${owner}/${repo.name}";
    # Pushes authenticate with a key published on the owner's account.
    ssh = "ssh://git@${knot.host}:${toString knot.sshPort}/${owner}/${repo.name}";
    web = "https://tangled.org/${handle}/${repo.name}";
  };

  # The workflow (.tangled/workflows/gate.yml) whose success on a commit
  # admits it to main. luvus-deliver waits for it.
  gateWorkflow = "gate";

  # GitHub keeps a read-only mirror of main, which luvus-deliver pushes after
  # each delivery. Nothing builds or gates there.
  mirror = "https://github.com/schlich/dotfiles";
}
