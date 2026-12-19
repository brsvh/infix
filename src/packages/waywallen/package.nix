{
  autoPatchelfHook,
  cargo,
  expat,
  fetchFromGitHub,
  ffmpeg,
  fontconfig,
  freetype,
  git,
  glslang,
  gnutar,
  gzip,
  harfbuzz,
  icu,
  lib,
  libgbm,
  libglvnd,
  libjxl,
  libpulseaudio,
  libva,
  libx11,
  libxcb,
  libxcursor,
  libxext,
  libxi,
  libxkbcommon,
  libxrender,
  lito,
  llvmPackages_22,
  lua5_5,
  openssl,
  pkg-config,
  protobuf,
  rustc,
  stdenv,
  vulkan-headers,
  vulkan-loader,
  wayland,
  wayland-scanner,
}:
let
  inherit (lib)
    getLib
    licenses
    maintainers
    makeLibraryPath
    ;
in
llvmPackages_22.stdenv.mkDerivation (finalAttrs: {
  pname = "waywallen";
  version = "0.7.2";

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
    hash = "sha256-pVKxecG71XsU2R+bTxj8Z9UoIqvBB82GS0MmKSb9yHM=";
  };

  sourceBundle = lito.fetchSourceBundle {
    inherit (finalAttrs)
      pname
      src
      version
      ;

    hash = "sha256-BVyz8TUfFn/WiXbwAFZVxzciuO9irlWwyZuZMqANOB8=";
  };

  disallowedReferences = [
    finalAttrs.sourceBundle
    icu
    lito
    llvmPackages_22.clang-unwrapped.dev
    llvmPackages_22.clang-unwrapped.lib
    llvmPackages_22.llvm.dev
  ];

  # Lito's C++ binaries lack the Nix runtime library search paths.
  nativeBuildInputs = [
    autoPatchelfHook
    cargo
    git
    glslang
    gnutar
    gzip
    lito
    llvmPackages_22.clang-tools
    llvmPackages_22.lld
    llvmPackages_22.llvm
    pkg-config
    protobuf
    rustc
    wayland-scanner
  ];

  buildInputs = [
    expat
    ffmpeg
    fontconfig
    freetype
    harfbuzz
    icu
    libgbm
    libglvnd
    libjxl
    libpulseaudio
    libva
    libx11
    libxcb
    libxcursor
    libxext
    libxi
    libxkbcommon
    libxrender
    lua5_5
    openssl
    vulkan-headers
    vulkan-loader
    wayland
  ];

  # Fortify wrappers become mangled C++ module symbols in rstd.
  hardeningDisable = [
    "fortify"
    "fortify3"
  ];

  dontAutoPatchelf = true;
  dontBuild = true;
  dontConfigure = true;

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
      makeLibraryPath [
        expat
        icu
        lua5_5
        openssl
        stdenv.cc.cc.lib
      ]
    }"

    # Stage a self-contained Clang/LLVM SDK prefix under $TMPDIR/clang-sdk so
    # Lito's plugin SDK containment checks (which canonicalize paths against
    # dirname(dirname($CXX))) find llvm-config, LLVM/Clang headers, CMake
    # metadata, and libclang-cpp.so inside the same prefix, while our clang++
    # wrapper still exposes GCC's libstdc++.modules.json and <strstream>.
    export CPLUS_INCLUDE_PATH="${stdenv.cc.cc}/include/c++/${stdenv.cc.cc.version}/backward''${CPLUS_INCLUDE_PATH:+:$CPLUS_INCLUDE_PATH}"
    sdk="$TMPDIR/clang-sdk"
    mkdir -p "$sdk/bin" "$sdk/include" "$sdk/lib/cmake"
    cp -r ${llvmPackages_22.llvm.dev}/include/. "$sdk/include/"
    cp -r ${llvmPackages_22.clang-unwrapped.dev}/include/. "$sdk/include/"
    cp -r ${llvmPackages_22.clang-unwrapped.dev}/lib/cmake/clang "$sdk/lib/cmake/"
    cp -L ${llvmPackages_22.clang-unwrapped.lib}/lib/libclang-cpp.so "$sdk/lib/libclang-cpp.so"
    cat > "$sdk/bin/llvm-config" <<EOF
    #!${stdenv.shell}
    if [ "\$1" = "--includedir" ]; then
      printf '%s\n' "$sdk/include"
      exit 0
    fi
    exec ${llvmPackages_22.llvm.dev}/bin/llvm-config "\$@"
    EOF
    chmod +x "$sdk/bin/llvm-config"
    cat > "$sdk/bin/clang++" <<EOF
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
    chmod +x "$sdk/bin/clang++"
    export PATH="$sdk/bin:$PATH"
    export CXX="$sdk/bin/clang++"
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

  postInstall = ''
    moveToOutput "lib/libwaywallen-bridge.so" "$lib"
    if [ -e "$out/bin/waywallen-i18n" ]; then
      moveToOutput "bin/waywallen-i18n" "$dev"
    fi
  '';

  # Run autoPatchelf before appending dlopen-only libraries so autoPatchelf
  # does not overwrite those RUNPATH entries.
  # Optional WebKitGTK dlopen in waywallen-web-helper is intentionally omitted
  # to keep the default runtime closure small.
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
        libx11
        libxcb
        libxcursor
        libxext
        libxi
        libxkbcommon
        libxrender
        vulkan-loader
        wayland
      ]
    } "$out/bin/waywallen-ui"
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
  '';

  doInstallCheck = true;

  installCheckPhase = ''
    runHook preInstallCheck
    test -f "$lib/lib/libwaywallen-bridge.so"
    test -f "$dev/lib/pkgconfig/waywallen-bridge.pc"
    test -f "$dev/bin/waywallen-i18n"
    test ! -e "$out/bin/waywallen-i18n"
    grep -Fq "libdir=$lib/lib" "$dev/lib/pkgconfig/waywallen-bridge.pc"
    grep -Fq "includedir=$dev/include" "$dev/lib/pkgconfig/waywallen-bridge.pc"
    ! grep -aFq "version https://git-lfs.github.com/spec/v1" "$out/bin/waywallen-ui"
    patchelf --print-rpath "$lib/lib/libwaywallen-bridge.so" | grep -Fq "${getLib libglvnd}/lib"
    patchelf --print-rpath "$lib/lib/libwaywallen-bridge.so" | grep -Fq "${getLib vulkan-loader}/lib"
    patchelf --print-rpath "$out/bin/waywallen" | grep -Fq "${getLib libpulseaudio}/lib"
    for dir in \
      "${getLib libx11}/lib" \
      "${getLib libxcb}/lib" \
      "${getLib libxcursor}/lib" \
      "${getLib libxext}/lib" \
      "${getLib libxi}/lib" \
      "${getLib libxkbcommon}/lib" \
      "${getLib libxrender}/lib" \
      "${getLib vulkan-loader}/lib" \
      "${getLib wayland}/lib"; do
      patchelf --print-rpath "$out/bin/waywallen-ui" | grep -Fq "$dir"
    done
    patchelf --print-rpath "$out/bin/waywallen-video-renderer" | grep -Fq "${getLib libpulseaudio}/lib"
    patchelf --print-rpath "$out/bin/waywallen-video-renderer" | grep -Fq "${getLib vulkan-loader}/lib"
    patchelf --print-rpath "$out/bin/waywallen-image-renderer" | grep -Fq "${getLib vulkan-loader}/lib"
    patchelf --print-rpath "$out/bin/waywallen-gltf-renderer" | grep -Fq "${getLib vulkan-loader}/lib"
    "$out/bin/waywallen" --help > /dev/null
    "$out/bin/waywallen-probe" --help > /dev/null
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
