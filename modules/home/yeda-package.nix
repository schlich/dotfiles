# yeda, a terminal reference manager, from its x86_64-linux release binary.
# Building from source needs Tauri and the Zotero reader's npm build as a
# submodule; the release binary only needs its libraries patched in.
{
  lib,
  stdenv,
  fetchurl,
  autoPatchelfHook,
  wrapGAppsHook3,
  cairo,
  dbus,
  gdk-pixbuf,
  git,
  glib,
  glib-networking,
  gsettings-desktop-schemas,
  gtk3,
  libsoup_3,
  poppler-utils,
  webkitgtk_4_1,
}:

stdenv.mkDerivation (finalAttrs: {
  pname = "yeda";
  version = "0.1.16";

  src = fetchurl {
    url = "https://github.com/yuvve/yeda/releases/download/v${finalAttrs.version}/yeda-${finalAttrs.version}-x86_64-linux.tar.gz";
    hash = "sha256-uUipGYKoNgWkVEMYoQZv5wq/M4fJrOm6Vdw2+3Hf4FA=";
  };

  # The tarball holds the bare `yeda` binary, no directory.
  sourceRoot = ".";

  nativeBuildInputs = [
    autoPatchelfHook
    wrapGAppsHook3
  ];

  buildInputs = [
    cairo
    dbus
    gdk-pixbuf
    glib
    glib-networking
    gsettings-desktop-schemas
    gtk3
    libsoup_3
    stdenv.cc.cc.lib
    webkitgtk_4_1
  ];

  installPhase = ''
    runHook preInstall
    install -Dm755 yeda "$out/bin/yeda"
    runHook postInstall
  '';

  # poppler for full-text search, annotation extraction, and summaries; git
  # for `:sync`.
  preFixup = ''
    gappsWrapperArgs+=(--prefix PATH : ${
      lib.makeBinPath [
        git
        poppler-utils
      ]
    })
  '';

  meta = {
    description = "Terminal reference manager whose library is plain TOML and Markdown in git";
    homepage = "https://github.com/yuvve/yeda";
    changelog = "https://github.com/yuvve/yeda/releases/tag/v${finalAttrs.version}";
    license = lib.licenses.agpl3Only;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    mainProgram = "yeda";
    platforms = [ "x86_64-linux" ];
  };
})
