# ci-trace: the live trace timeline of job status reports, an http-nu
# Datastar app (serve.nu, trace.nu, trace.css) and the command that serves it.
{
  lib,
  stdenvNoCC,
  http-nu,
  nushell,
}:
stdenvNoCC.mkDerivation {
  pname = "ci-trace";
  version = "0.1.0";
  src = lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.unions [
      ./ci-trace.nu
      ./serve.nu
      ./trace.nu
      ./trace.css
    ];
  };
  dontBuild = true;
  installPhase = ''
    runHook preInstall
    mkdir -p $out/share/ci-trace $out/bin
    cp serve.nu trace.nu trace.css $out/share/ci-trace/
    substitute ci-trace.nu $out/bin/ci-trace \
      --subst-var-by nu ${lib.getExe nushell} \
      --subst-var-by httpNu ${lib.getExe http-nu} \
      --subst-var-by share $out/share/ci-trace
    chmod +x $out/bin/ci-trace
    runHook postInstall
  '';
  meta = {
    description = "Live trace timeline of OSC 7501 job status reports";
    mainProgram = "ci-trace";
    platforms = lib.platforms.linux;
  };
}
