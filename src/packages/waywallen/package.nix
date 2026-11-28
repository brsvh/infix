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

    hash = "sha256-3edp0zbWdUD136J7LYglTkYNy/K5RHF5dOz3q06dnoc=";
  };

  disallowedReferences = [
    finalAttrs.sourceBundle
    lito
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

  dontConfigure = true;

  preBuild = ''
    # Lito links host build tools with ld.lld directly, bypassing ld-wrapper RPATHs.
    export NIX_LDFLAGS="''${NIX_LDFLAGS:-} -rpath ${
      makeLibraryPath [ stdenv.cc.cc.lib ]
    }"

    # Clang's wrapper omits GCC's lib and backward include directories,
    # hiding libstdc++.modules.json and <strstream> (used by GCC's std module).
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

  buildPhase = ''
    runHook preBuild
    export HOME="$TMPDIR/home"
    export XDG_DATA_HOME="$TMPDIR/lito"
    mkdir -p "$HOME"
    # Build from temporary sources so diagnostics do not retain the store cache.
    sourceBundleDir="$TMPDIR/lito-sources"
    mkdir -p "$sourceBundleDir"
    tar -xzf ${finalAttrs.sourceBundle} -C "$sourceBundleDir"
    ln -s "$sourceBundleDir/v1/cargo/"*/vendor "$sourceBundleDir/v1/cargo/vendor"
    lito build \
      --locked \
      --offline \
      --source-bundle "$sourceBundleDir" \
      --profile release \
      -j "$NIX_BUILD_CORES"
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    lito install \
      --locked \
      --offline \
      --source-bundle "$sourceBundleDir" \
      --profile release \
      --prefix "$out" \
      --force
    runHook postInstall
  '';

  qtWrapperArgs = [
    "--prefix"
    "LD_LIBRARY_PATH"
    ":"
    (makeLibraryPath [
      ffmpeg
      libpulseaudio
    ])
  ];

  meta = {
    inherit (lito.meta) platforms;

    description = "Wallpaper manager for Linux";
    homepage = "https://github.com/waywallen/waywallen";
    license = licenses.mit;
    mainProgram = "waywallen";
    maintainers = with maintainers; [ brsvh ];
  };
})
