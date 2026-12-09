{
  autoPatchelfHook,
  cargo,
  cmake,
  fetchFromGitHub,
  ffmpeg,
  git,
  glslang,
  gnutar,
  gzip,
  lib,
  libgbm,
  libglvnd,
  libpulseaudio,
  libva,
  libxml2,
  lito,
  llvmPackages_22,
  lua5_5,
  ninja,
  pkg-config,
  protobuf,
  qt6,
  rustc,
  stdenv,
  stdenvNoCC,
  vulkan-headers,
  vulkan-loader,
}:
let
  inherit (lib)
    licenses
    maintainers
    makeLibraryPath
    ;

  wrapProtocConfig = stdenvNoCC.mkDerivation {
    pname = "wrap-protoc-config";
    version = qt6.qtgrpc.version;

    dontUnpack = true;

    installPhase = ''
      runHook preInstall
      mkdir -p "$out/lib/cmake/WrapProtoc"
      cp \
        ${qt6.qtgrpc}/lib/cmake/Qt6/FindWrapProtoc.cmake \
        "$out/lib/cmake/WrapProtoc/WrapProtocConfig.cmake"
      runHook postInstall
    '';
  };
in
llvmPackages_22.stdenv.mkDerivation (finalAttrs: {
  pname = "waywallen";
  version = "0.6.3";

  outputs = [
    "out"
    "lib"
    "dev"
  ];

  propagatedBuildOutputs = [
    "lib"
  ];

  src = fetchFromGitHub {
    owner = "waywallen";
    repo = "waywallen";
    tag = "v${finalAttrs.version}";
    fetchLFS = true;
    hash = "sha256-xxyc/VyonP/+ghu4S1sqWahMNT1Ngth7yba0wu8CLc4=";
  };

  sourceBundle = lito.fetchSourceBundle {
    inherit (finalAttrs)
      pname
      src
      version
      ;

    hash = "sha256-ToxHjv+xmdPBSEB714oi2fjbhZNRFxD0GCYt2ydBZyc=";
  };

  disallowedReferences = [
    finalAttrs.sourceBundle
    lito
    qt6.qttools
  ];

  # Lito's C++ binaries lack the Nix runtime library search paths.
  nativeBuildInputs = [
    autoPatchelfHook
    cargo
    cmake
    git
    glslang
    gnutar
    gzip
    lito
    llvmPackages_22.clang-tools
    llvmPackages_22.lld
    llvmPackages_22.llvm
    ninja
    pkg-config
    protobuf
    qt6.qttools
    qt6.wrapQtAppsHook
    rustc
    wrapProtocConfig
  ];

  buildInputs = [
    ffmpeg
    libgbm
    libglvnd
    libpulseaudio
    libva
    libxml2
    lua5_5
    qt6.qtbase
    qt6.qtdeclarative
    qt6.qtgrpc
    qt6.qtshadertools
    qt6.qtwayland
    qt6.qtwebsockets
    vulkan-headers
    vulkan-loader
  ];

  # Fortify wrappers become mangled C++ module symbols in rstd.
  hardeningDisable = [
    "fortify"
    "fortify3"
  ];

  dontAutoPatchelf = true;
  dontBuild = true;
  dontConfigure = true;
  dontWrapQtApps = true;

  # Lito's built-in release profile disables stripping and LTO, and overrides
  # Cargo's profile settings for the Rust daemon.
  postPatch = ''
    cat >> lito.toml <<'EOF'

    [profile.release]
    strip = "symbols"
    lto = "thin"
    EOF
  '';

  preInstall = ''
    export LITO_ALLOWED_ROOTS="${builtins.storeDir}"

    # Lito links host build tools with ld.lld directly, bypassing ld-wrapper RPATHs.
    export NIX_LDFLAGS="''${NIX_LDFLAGS:-} -rpath ${
      makeLibraryPath [ stdenv.cc.cc.lib ]
    }"

    # Clang's wrapper omits GCC's lib and backward include directories,
    # hiding libstdc++.modules.json and <strstream> (used by GCC's std module).
    # Export CPLUS_INCLUDE_PATH so clang-scan-deps (invoked directly by CMake)
    # also resolves <strstream> when scanning libstdc++'s std.cc module.
    export CPLUS_INCLUDE_PATH="${stdenv.cc.cc}/include/c++/${stdenv.cc.cc.version}/backward''${CPLUS_INCLUDE_PATH:+:$CPLUS_INCLUDE_PATH}"
    mkdir -p "$TMPDIR/bin"
    cat > "$TMPDIR/bin/clang++" <<EOF
    #!${stdenv.shell}
    for arg in "\$@"; do
      case "\$arg" in
        -print-file-name=*)
          exec ${llvmPackages_22.stdenv.cc}/bin/clang++ \
            -B${stdenv.cc.cc}/lib \
            -B${stdenv.cc.cc.lib}/lib \
            "\$@"
          ;;
        -E|-c|--precompile|-fsyntax-only)
          exec ${llvmPackages_22.stdenv.cc}/bin/clang++ \
            -cxx-isystem ${stdenv.cc.cc}/include/c++/${stdenv.cc.cc.version}/backward \
            "\$@"
          ;;
      esac
    done
    exec ${llvmPackages_22.stdenv.cc}/bin/clang++ "\$@"
    EOF
    chmod +x "$TMPDIR/bin/clang++"
    export PATH="$TMPDIR/bin:$PATH"
    export CXX="$TMPDIR/bin/clang++"
  '';

  installPhase = ''
    runHook preInstall
    export HOME="$TMPDIR/home"
    export XDG_DATA_HOME="$TMPDIR/lito"
    mkdir -p "$HOME"
    # Build from temporary sources so diagnostics do not retain the store cache.
    sourceBundleDir="$TMPDIR/lito-sources"
    mkdir -p "$sourceBundleDir"
    tar -xzf ${finalAttrs.sourceBundle} -C "$sourceBundleDir"
    ln -s "$sourceBundleDir/v1/cargo/"*/vendor "$sourceBundleDir/v1/cargo/vendor"
    lito install \
      --locked \
      --offline \
      --source-bundle "$sourceBundleDir" \
      --profile release \
      --no-default-features \
      -j "$NIX_BUILD_CORES" \
      --prefix "$out" \
      --force
    runHook postInstall
  '';

  # waywallen-ui uses the QML copy compiled into the binary; share/qml and
  # waywallen-i18n are only for external consumers and development.
  postInstall = ''
    moveToOutput "lib/libwaywallen-bridge.so" "$lib"
    moveToOutput "share/qml" "$dev"
    moveToOutput "bin/waywallen-i18n" "$dev"
  '';

  # Run autoPatchelf before appending dlopen-only libraries so autoPatchelf
  # does not overwrite those RUNPATH entries.  Only waywallen-ui links Qt6.
  postFixup = ''
    autoPatchelf "$out" "$lib" "$dev"
    substituteInPlace "$dev/lib/pkgconfig/waywallen-bridge.pc" \
      --replace-fail 'libdir=''${prefix}/lib' "libdir=$lib/lib"
    patchelf --add-rpath ${
      makeLibraryPath [
        libglvnd
        vulkan-loader
      ]
    } "$lib/lib/libwaywallen-bridge.so"
    patchelf --add-rpath ${
      makeLibraryPath [
        libpulseaudio
      ]
    } "$out/bin/waywallen"
    patchelf --add-rpath ${
      makeLibraryPath [
        libpulseaudio
        vulkan-loader
      ]
    } "$out/bin/waywallen-video-renderer"
    patchelf --add-rpath ${
      makeLibraryPath [
        vulkan-loader
      ]
    } "$out/bin/waywallen-image-renderer"
    patchelf --add-rpath ${
      makeLibraryPath [
        vulkan-loader
      ]
    } "$out/bin/waywallen-gltf-renderer"
    # qttools is only needed for lrelease at build time, not as a runtime Qt plugin path.
    filteredQtWrapperArgs=()
    for (( i = 0; i < ''${#qtWrapperArgs[@]}; i += 1 )); do
      if [[ "''${qtWrapperArgs[i]}" == "--prefix" && "''${qtWrapperArgs[i + 3]:-}" == *${qt6.qttools}* ]]; then
        i=$((i + 3))
        continue
      fi
      filteredQtWrapperArgs+=("''${qtWrapperArgs[i]}")
    done
    qtWrapperArgs=("''${filteredQtWrapperArgs[@]}")
    wrapQtApp "$out/bin/waywallen-ui"
  '';

  doInstallCheck = true;

  installCheckPhase = ''
    runHook preInstallCheck
    ! grep -aFq "version https://git-lfs.github.com/spec/v1" \
      "$out/bin/.waywallen-ui-wrapped"
    test -f "$lib/lib/libwaywallen-bridge.so"
    test -f "$dev/lib/pkgconfig/waywallen-bridge.pc"
    grep -Fq "libdir=$lib/lib" "$dev/lib/pkgconfig/waywallen-bridge.pc"
    grep -Fq "includedir=$dev/include" "$dev/lib/pkgconfig/waywallen-bridge.pc"
    patchelf --print-rpath "$lib/lib/libwaywallen-bridge.so" | grep -Fq "${makeLibraryPath [ libglvnd ]}"
    patchelf --print-rpath "$lib/lib/libwaywallen-bridge.so" | grep -Fq "${
      makeLibraryPath [ vulkan-loader ]
    }"
    patchelf --print-rpath "$out/bin/waywallen" | grep -Fq "${
      makeLibraryPath [ libpulseaudio ]
    }"
    patchelf --print-rpath "$out/bin/waywallen-video-renderer" | grep -Fq "${
      makeLibraryPath [ libpulseaudio ]
    }"
    patchelf --print-rpath "$out/bin/waywallen-video-renderer" | grep -Fq "${
      makeLibraryPath [ vulkan-loader ]
    }"
    patchelf --print-rpath "$out/bin/waywallen-image-renderer" | grep -Fq "${
      makeLibraryPath [ vulkan-loader ]
    }"
    patchelf --print-rpath "$out/bin/waywallen-gltf-renderer" | grep -Fq "${
      makeLibraryPath [ vulkan-loader ]
    }"
    test -f "$dev/bin/waywallen-i18n"
    test -d "$dev/share/qml/waywallen/ui"
    test ! -e "$out/bin/waywallen-i18n"
    test ! -e "$out/share/qml"
    "$out/bin/waywallen" --help > /dev/null
    "$out/bin/waywallen-switch" --help > /dev/null
    runHook postInstallCheck
  '';

  meta = {
    inherit (lito.meta) platforms;

    description = "Wallpaper manager for Linux";
    homepage = "https://github.com/waywallen/waywallen";
    license = licenses.mit;
    mainProgram = "waywallen";
    maintainers = with maintainers; [ brsvh ];
  };
})
