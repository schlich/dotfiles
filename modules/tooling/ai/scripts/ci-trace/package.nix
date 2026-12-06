# ci-trace: the live trace timeline of job status reports, an http-nu
# Datastar app (serve.nu, trace.nu, trace.css) and the command that serves it.
# trace.nu reads jobs with watch-job's job-files.nu, which it finds at
# ../watch-job/, so the two keep that layout under share/.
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
    root = ./..;
    fileset = lib.fileset.unions [
      ./ci-trace.nu
      ./serve.nu
      ./trace.nu
      ./trace.css
      ../watch-job/job-files.nu
    ];
  };
  dontBuild = true;
  installPhase = ''
    runHook preInstall
    mkdir -p $out/share/ci-trace $out/share/watch-job $out/bin
    cp ci-trace/serve.nu ci-trace/trace.nu ci-trace/trace.css $out/share/ci-trace/
    cp watch-job/job-files.nu $out/share/watch-job/
    substitute ci-trace/ci-trace.nu $out/bin/ci-trace \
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
