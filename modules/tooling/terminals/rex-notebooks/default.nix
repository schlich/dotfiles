{
  config,
  lib,
  pkgs,
  ...
}:

# `notebook`: marimo notebooks that keep running in Rex terminals, on this
# machine or on a Rex host, opened in this machine's browser (notebook.nu);
# and `notebook-serve`, which starts marimo in the project's Python
# environment on the host that holds the files (notebook-serve.nu). Every
# home with Rex gets both, so a workstation serves its own notebooks and opens
# a server's: dotfiles.rex.hosts names the hosts it reaches, at the same
# tailnet addresses as `rex -S`. A host's marimo stays on that host's
# loopback, and reaches this machine through `rex forward open` — wrapped by
# `notebook-bridge` for edit servers so local marimo host-protocol clients
# (`marimo pair`, `@marimo-team/client`) discover and talk to the remote host
# via `$XDG_STATE_HOME/marimo/hosts-v1`.
let
  rex = lib.getExe config.programs.rex.package;
  pythonWithPsutil = pkgs.python3.withPackages (ps: [ ps.psutil ]);

  # Lookup helper invoked by Rex's server-side `marimo_host_record` action.
  hostRecordLookup = pkgs.writers.writePython3Bin "marimo-host-record" {
    libraries = [ pkgs.python3Packages.psutil ];
    flakeIgnore = [
      "E501"
      "W503"
    ];
  } (builtins.readFile ./host-record-lookup.py);

  hostRecordLua = pkgs.writeText "rex-marimo-host-record.lua" (
    lib.replaceStrings [ "@lookup@" ] [ (lib.getExe hostRecordLookup) ] (
      builtins.readFile ./host-record.lua
    )
  );

  # Local loopback proxy + hosts-v1 publisher around `rex forward open`.
  notebookBridge = pkgs.writers.writePython3Bin "notebook-bridge" {
    libraries = [ pkgs.python3Packages.psutil ];
    flakeIgnore = [
      "E501"
      "W503"
    ];
  } (builtins.readFile ./notebook-bridge.py);

  # notebook-serve around a marimo: the home's marimo (upstream main with host
  # protocol extensions), which agents pair with through `marimo pair`, here;
  # a stand-in in the check.
  serveWith =
    marimo:
    pkgs.writeNuScriptBin "notebook-serve" (
      lib.replaceStrings [ "@marimo@" ] [ marimo ] (builtins.readFile ./notebook-serve.nu)
    );
  serve = serveWith (lib.getExe (import ../../knowledge/marimo-package.nix { inherit lib pkgs; }));

  notebookConfig = (pkgs.formats.json { }).generate "notebook.json" {
    inherit rex;
    session = "notebooks";
    inherit (config.dotfiles.rex) hosts;
    serve = "${serve}/bin/notebook-serve";
    bridge = lib.getExe notebookBridge;
    setsid = lib.getExe' pkgs.util-linux "setsid";
  };
  notebook = pkgs.writeText "notebook.nu" ''
    $env.NOTEBOOK_CONFIG = "${notebookConfig}"
    ${builtins.readFile ./notebook.nu}
  '';

  # Stands in for marimo in the check: serves the target's folder on a free
  # loopback port, prints marimo's URL line, and in edit mode publishes a real
  # `hosts-v1` discovery record and enforces `Host` + `Authorization: Bearer`
  # on `/api/marimo/v1/*` just like marimo's HostApiMiddleware.
  marimoStandIn = pkgs.writeScript "marimo-stand-in" ''
    #!${pythonWithPsutil.interpreter}
    import atexit, datetime, http.server, json, os, pathlib, secrets, signal, sys, tempfile, uuid
    import psutil

    is_edit = len(sys.argv) > 1 and sys.argv[1] == "edit"
    target = sys.argv[-1]
    os.chdir(target if os.path.isdir(target) else os.path.dirname(target))

    host_token = secrets.token_urlsafe(24)
    record_path = None

    def cleanup_record():
        global record_path
        if record_path is not None:
            try:
                record_path.unlink(missing_ok=True)
            except OSError:
                pass
            record_path = None

    atexit.register(cleanup_record)

    def handle_sig(signum, frame):
        cleanup_record()
        raise SystemExit(0)

    signal.signal(signal.SIGINT, handle_sig)
    signal.signal(signal.SIGTERM, handle_sig)


    class Quiet(http.server.SimpleHTTPRequestHandler):
        def log_message(self, *args):
            pass

        def do_GET(self):
            if self.path == "/api/marimo/v1" or self.path.startswith("/api/marimo/v1/"):
                if not is_edit:
                    self.send_response(404)
                    self.end_headers()
                    return
                expected_host = f"127.0.0.1:{self.server.server_address[1]}"
                if self.headers.get("Host") != expected_host:
                    body = json.dumps({"title": "forbidden", "seen_host": self.headers.get("Host")}).encode()
                    self.send_response(403)
                    self.send_header("Content-Type", "application/json")
                    self.send_header("Content-Length", str(len(body)))
                    self.end_headers()
                    self.wfile.write(body)
                    return
                if self.headers.get("Authorization") != f"Bearer {host_token}":
                    body = json.dumps({"title": "unauthorized"}).encode()
                    self.send_response(401)
                    self.send_header("Content-Type", "application/json")
                    self.send_header("Content-Length", str(len(body)))
                    self.end_headers()
                    self.wfile.write(body)
                    return
                body = json.dumps(
                    {
                        "ok": True,
                        "port": self.server.server_address[1],
                        "host_header": self.headers.get("Host"),
                    }
                ).encode()
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)
                return
            super().do_GET()

        def end_headers(self):
            self.send_header("X-Seen-Host", self.headers.get("Host") or "")
            super().end_headers()


    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Quiet)
    port = server.server_address[1]
    print(f"URL: http://localhost:{port}?access_token={secrets.token_urlsafe(8)}", flush=True)

    if is_edit:
        xdg = os.environ.get("XDG_STATE_HOME", "").strip()
        base = pathlib.Path(xdg) if xdg else pathlib.Path.home() / ".local" / "state"
        hosts_dir = base / "marimo" / "hosts-v1"
        hosts_dir.mkdir(parents=True, mode=0o700, exist_ok=True)
        os.chmod(hosts_dir, 0o700)
        pid = os.getpid()
        started_at = datetime.datetime.fromtimestamp(
            psutil.Process(pid).create_time(), tz=datetime.timezone.utc
        ).isoformat()
        payload = json.dumps(
            {
                "version": 1,
                "process": {"pid": pid, "started_at": started_at},
                "name": "marimo",
                "url": f"http://127.0.0.1:{port}/api/marimo/v1",
                "token": host_token,
            }
        ).encode()
        target_file = hosts_dir / f"{uuid.uuid4()}.json"
        fd, tmp = tempfile.mkstemp(dir=str(hosts_dir), suffix=".tmp")
        try:
            os.write(fd, payload)
        finally:
            os.close(fd)
        os.chmod(tmp, 0o600)
        os.replace(tmp, target_file)
        record_path = target_file

    server.serve_forever()
  '';
in
{
  home.packages = [ serve ];
  dotfiles.nushellAutoload.notebook = notebook;
  dotfiles.rex.initLuaFiles = [ hostRecordLua ];

  # The commands against two private Rex servers, one of them standing in for
  # a Rex host, with the stand-in marimo.
  dotfiles.tooling.checks.rex-notebooks =
    pkgs.runCommand "rex-notebooks-check"
      {
        nativeBuildInputs = [
          pkgs.nushell
          config.programs.rex.package
          (serveWith "${marimoStandIn}")
          notebookBridge
          pythonWithPsutil
        ];
        REX_HOST_RECORD_LUA = hostRecordLua;
      }
      ''
        export HOME="$TMPDIR/home" SHELL=${pkgs.runtimeShell}
        mkdir -p "$HOME"
        cat ${./notebook.nu} ${./test.nu} > check.nu
        nu check.nu
        touch "$out"
      '';
}
