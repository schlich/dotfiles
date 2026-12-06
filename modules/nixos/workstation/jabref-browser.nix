# One-click "add to library" from Google Chrome, the way Zotero Connector
# works: the JabRef browser extension runs Zotero's site translators on the
# page (Alt+Shift+J or its toolbar button) and hands the BibTeX, with PDF
# links, to JabRef over Chrome native messaging. The jabrefHost.py that
# nixpkgs' jabref ships passes it on as `JabRef --importBibtex`, and JabRef's
# remote operation (Preferences > Network, on by default) drops it into the
# window that is already open.
{ pkgs, ... }:
let
  # The JabRef browser extension's ID in the Chrome Web Store.
  extensionId = "bifehkofibaamoeaopjglfkddgkijdlh";

  # nixpkgs installs only Firefox's host manifest; Chrome's names the
  # extension by origin instead of by add-on ID.
  hostManifest = pkgs.writeText "org.jabref.jabref.json" (
    builtins.toJSON {
      name = "org.jabref.jabref";
      description = "JabRef";
      path = "${pkgs.jabref}/lib/jabrefHost.py";
      type = "stdio";
      allowed_origins = [ "chrome-extension://${extensionId}/" ];
    }
  );
in
{
  environment.etc = {
    "opt/chrome/native-messaging-hosts/org.jabref.jabref.json".source = hostManifest;

    # Chrome reads every file in this directory, so this stays apart from
    # programs.chromium's default.json.
    "opt/chrome/policies/managed/jabref.json".text = builtins.toJSON {
      ExtensionInstallForcelist = [
        "${extensionId};https://clients2.google.com/service/update2/crx"
      ];
    };
  };
}
