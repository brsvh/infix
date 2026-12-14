{
  autoPatchelfHook,
  cmake,
  fetchFromGitHub,
  gettext,
  gjs,
  glib,
  gobject-introspection,
  gtk4,
  lib,
  libglvnd,
  makeBinaryWrapper,
  ninja,
  pkg-config,
  stdenv,
  unzip,
  vulkan-headers,
  vulkan-loader,
  wrapGAppsHook4,
  ...
}:
let
  inherit (lib)
    cmakeBool
    getExe
    licenses
    maintainers
    makeLibraryPath
    platforms
    ;

  extensionUuid = "org.waywallen.gnome@waywallen.io";
in
stdenv.mkDerivation (finalAttrs: {
  pname = "gnome-shell-extension-waywallen";
  version = "0.4.10";

  src = fetchFromGitHub {
    owner = "waywallen";
    repo = "waywallen-display";
    tag = "v${finalAttrs.version}";
    hash = "sha256-dd6mn6HZI000NVIyL87jQJrYUt2IdtiTrTzIUa4cOdI=";
  };

  cmakeFlags = [
    (cmakeBool "WAYWALLEN_DISPLAY_PLUGIN_GOBJECT" true)
    (cmakeBool "WAYWALLEN_DISPLAY_PLUGIN_GNOME" true)
  ];

  nativeBuildInputs = [
    autoPatchelfHook
    cmake
    gettext
    glib
    gobject-introspection
    makeBinaryWrapper
    ninja
    pkg-config
    unzip
    wrapGAppsHook4
  ];

  # libwaywallen_display dlopens EGL, GLESv2, and Vulkan at runtime.
  appendRunpaths = [
    (makeLibraryPath [
      libglvnd
      vulkan-loader
    ])
  ];

  buildInputs = [
    gjs
    glib
    gtk4
    libglvnd
    vulkan-headers
    vulkan-loader
  ];

  dontWrapGApps = true;

  # Test setup is inside assert(), which is compiled out in Release builds.
  doCheck = false;

  buildPhase = ''
    runHook preBuild
    cmake --build . --target package
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    archives=(waywallen-gnome-*.zip)
    (( ''${#archives[@]} == 1 ))
    extensionDir=$out/share/gnome-shell/extensions/${extensionUuid}
    install -d "$extensionDir" "$out/lib"
    unzip -q "''${archives[0]}" -d "$extensionDir"
    # Nixpkgs' g-ir-scanner records $out/lib/libwaywallen-gobject.so.0 in the typelib.
    ln -s \
      "../share/gnome-shell/extensions/${extensionUuid}/lib/libwaywallen-gobject.so.0" \
      "$out/lib/libwaywallen-gobject.so.0"
    mv "$extensionDir/renderer/renderer.js" "$extensionDir/renderer/.renderer.js"
    chmod 0644 "$extensionDir/renderer/.renderer.js"
    runHook postInstall
  '';

  postFixup = ''
    extensionDir=$out/share/gnome-shell/extensions/${extensionUuid}
    makeWrapper ${getExe gjs} "$extensionDir/renderer/renderer.js" \
      --add-flags "-m" \
      --add-flags "$extensionDir/renderer/.renderer.js" \
      --prefix GI_TYPELIB_PATH : "$extensionDir/lib/girepository-1.0" \
      --prefix LD_LIBRARY_PATH : "$extensionDir/lib" \
      "''${gappsWrapperArgs[@]}"
  '';

  doInstallCheck = true;

  installCheckPhase = ''
    runHook preInstallCheck
    extensionDir=$out/share/gnome-shell/extensions/${extensionUuid}
    test -f "$extensionDir/metadata.json"
    test -f "$extensionDir/schemas/gschemas.compiled"
    test -f "$extensionDir/lib/girepository-1.0/Waywallen-1.0.typelib"
    test -x "$extensionDir/renderer/renderer.js"
    cat > "$TMPDIR/check.mjs" <<'EOF'
    import Gdk from 'gi://Gdk?version=4.0';
    import Gtk from 'gi://Gtk?version=4.0';
    import Waywallen from 'gi://Waywallen?version=1.0';

    if (!Gdk || !Gtk)
      throw new Error('GTK 4 typelibs failed to load');
    const display = Waywallen.Display.new();
    if (!display)
      throw new Error('Waywallen.Display.new() returned null');
    EOF
    GI_TYPELIB_PATH="$extensionDir/lib/girepository-1.0''${GI_TYPELIB_PATH:+:$GI_TYPELIB_PATH}" \
      ${getExe gjs} -m "$TMPDIR/check.mjs"
    runHook postInstallCheck
  '';

  passthru = {
    inherit
      extensionUuid
      ;

    extensionPortalSlug = "waywallen";
  };

  meta = {
    description = "GNOME Shell wallpaper extension for the Waywallen daemon";
    homepage = "https://github.com/waywallen/waywallen-display";
    license = licenses.mit;
    maintainers = with maintainers; [ brsvh ];
    platforms = platforms.linux;
  };
})
