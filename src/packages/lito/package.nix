{
  cacert,
  cargo,
  cmake,
  curl,
  fetchFromGitHub,
  git,
  git-lfs,
  gnutar,
  gzip,
  lib,
  llvmPackages_22,
  lua5_5,
  ninja,
  python3,
  stdenvNoCC,
  versionCheckHook,
  zstd,
}:
let
  inherit (lib)
    cmakeBool
    cmakeFeature
    licenses
    maintainers
    makeLibraryPath
    ;

  inherit (lib.fetchers)
    proxyImpureEnvVars
    ;

  clangTools =
    llvmPackages_22.clang-tools.override
      {
        enableLibcxx = true;
      };

  rstdSrc = fetchFromGitHub {
    owner = "litocpp";
    repo = "rstd";
    rev = "28a4be1dba939dbf830ff2b3628770d81a5ac5e5";
    hash = "sha256-z8MKP6Xo0tVwBDOQAfaJCFy+a9iJJHOvNLqI+Q6Xd4Q=";
  };

  ligraphSrc = fetchFromGitHub {
    owner = "litocpp";
    repo = "ligraph";
    rev = "9df4a627d4286a91ef21d0316af96e65926b76d1";
    hash = "sha256-0quA8uQ7KIddQWaCwFRtm6FjZo3ZEq6M66F4HGlbGn0=";
  };

  luatoSrc = fetchFromGitHub {
    owner = "litocpp";
    repo = "luato";
    rev = "ff2f2cd4a39848b730e9dce6916f0dbbf632784b";
    hash = "sha256-nbHbsK/fbYtdz3WxmksgYVh69WVwsDpakvqrVuHlCaI=";
  };

  licryptoSrc = fetchFromGitHub {
    owner = "litocpp";
    repo = "licrypto";
    rev = "dc7c686a3659b5708abe38b4b682a3108fd887c6";
    hash = "sha256-jq+J96Dl+tklbx71O+2wpOiYHOTEGkYKfmoqD7fTnW0=";
  };

  lirestoSrc = fetchFromGitHub {
    owner = "litocpp";
    repo = "liresto";
    rev = "f5edd2cd78f5efccee9ff68b0e89197cc8269d3c";
    hash = "sha256-2hx9bhk0Ogkkz2lgHUSK+yMNhVJCMx2DvBk8ql20SzU=";
  };
in
llvmPackages_22.libcxxStdenv.mkDerivation
  (finalAttrs: {
    pname = "lito";
    version = "0.8.23";

    src = fetchFromGitHub {
      owner = "litocpp";
      repo = "lito";
      tag = "v${finalAttrs.version}";
      hash = "sha256-tN1Lfohg/KZkBmC2uo8Y7X89Zqqeuzoj49Jl5ygAb8s=";
    };

    nativeBuildInputs = [
      cmake
      llvmPackages_22.lld
      llvmPackages_22.llvm
      ninja
    ];

    buildInputs = [
      lua5_5
      zstd
    ];

    # Keep source locations in diagnostics from retaining dependency sources.
    postUnpack = ''
      mkdir -p "$sourceRoot/deps"
      cp -R ${rstdSrc} "$sourceRoot/deps/rstd"
      cp -R ${ligraphSrc} "$sourceRoot/deps/ligraph"
      cp -R ${luatoSrc} "$sourceRoot/deps/luato"
      cp -R ${licryptoSrc} "$sourceRoot/deps/licrypto"
      cp -R ${lirestoSrc} "$sourceRoot/deps/liresto"
      chmod -R u+w "$sourceRoot/deps"
    '';

    # Use nixpkgs' Lua 5.5 instead of downloading a particular patch release.
    postPatch = ''
      substituteInPlace deps/luato/src/lua/CMakeLists.txt \
        --replace-fail \
        "find_package(Lua 5.5.1 QUIET)" \
        "find_package(Lua 5.5 REQUIRED)"
    '';

    preConfigure = ''
      cmakeFlagsArray+=(
        "-DFETCHCONTENT_SOURCE_DIR_RSTD=$PWD/deps/rstd"
        "-DFETCHCONTENT_SOURCE_DIR_LIGRAPH=$PWD/deps/ligraph"
        "-DFETCHCONTENT_SOURCE_DIR_LUATO=$PWD/deps/luato"
        "-DFETCHCONTENT_SOURCE_DIR_LICRYPTO=$PWD/deps/licrypto"
        "-DFETCHCONTENT_SOURCE_DIR_LIRESTO=$PWD/deps/liresto"
      )
    '';

    cmakeFlags = [
      # Build-time helpers also need to locate the shared system libraries.
      (cmakeFeature "CMAKE_BUILD_RPATH" (
        makeLibraryPath finalAttrs.buildInputs
      ))
      (cmakeFeature "CMAKE_INSTALL_RPATH" (
        makeLibraryPath finalAttrs.buildInputs
      ))
      (cmakeFeature "CMAKE_CXX_COMPILER_CLANG_SCAN_DEPS" "${clangTools}/bin/clang-scan-deps")
      (cmakeBool "FETCHCONTENT_FULLY_DISCONNECTED" true)
      (cmakeBool "LITO_USE_SYSTEM_ZSTD" true)
    ];

    # Fortify wrappers become mangled C++ module symbols in rstd.
    hardeningDisable = [
      "fortify"
      "fortify3"
    ];

    # Strip local symbol tables from the release binary; upstream CPack strips it too.
    stripAllList = [
      "bin"
    ];

    doInstallCheck = true;

    nativeInstallCheckInputs = [
      versionCheckHook
    ];

    disallowedReferences = [
      licryptoSrc
      ligraphSrc
      lirestoSrc
      luatoSrc
      rstdSrc
    ];

    passthru = {
      fetchSourceBundle =
        {
          hash,
          pname,
          src,
          version,
        }:
        stdenvNoCC.mkDerivation {
          inherit
            src
            version
            ;

          pname = "${pname}-source-bundle";

          # Project preparation probes clang++ and lld even during `lito fetch`.
          nativeBuildInputs = [
            cacert
            cargo
            curl
            git
            git-lfs
            gnutar
            gzip
            finalAttrs.finalPackage
            llvmPackages_22.clang
            llvmPackages_22.lld
            python3
          ];

          dontConfigure = true;

          buildPhase = ''
            runHook preBuild
            export HOME="$TMPDIR/home"
            export XDG_DATA_HOME="$TMPDIR/lito"
            mkdir -p "$HOME"
            git lfs install --skip-repo
            # Lito needs an unlocked fetch to populate the offline registry cache.
            cp lito.lock "$TMPDIR/lito.lock"
            lito fetch --output bundle
            cmp lito.lock "$TMPDIR/lito.lock"
            for repo in bundle/v1/git/*; do
              if [ -d "$repo/.git" ]; then
                git -C "$repo" lfs pull
              fi
            done
            # Git hook samples embed the build platform's shell store paths.
            # Keep only stable checkout metadata and locked registry releases.
            rm -rf bundle/v1/git/*/.git/{hooks,index,lfs,logs}
            python3 <<'PY'
            import json
            import tomllib
            from pathlib import Path

            with open("lito.lock", "rb") as lock_file:
                packages = tomllib.load(lock_file)["packages"]
            locked = {
                (package["source"].removeprefix("registry+"), package["name"]): package
                for package in packages
                if package.get("source", "").startswith("registry+")
            }
            for path in Path("bundle/v1/registry/index").glob("*/*.json"):
                cache = json.loads(path.read_text())
                package = locked[(cache["registry"], cache["package"])]
                body = json.loads(cache["body"])
                body["releases"] = [
                    release
                    for release in body["releases"]
                    if release["version"] == package["version"]
                ]
                assert len(body["releases"]) == 1, path
                assert body["releases"][0]["checksum"] == package["checksum"], path
                cache["body"] = json.dumps(body, sort_keys=True, separators=(",", ":"))
                cache["etag"] = None
                path.write_text(
                    json.dumps(cache, sort_keys=True, separators=(",", ":")) + "\n"
                )
            PY
            find bundle -exec touch -h -d @1 {} +
            tar \
              --sort=name \
              --mtime=@1 \
              --owner=0 \
              --group=0 \
              --numeric-owner \
              -cf - \
              -C bundle \
              . \
              | gzip -n > "$out"
            runHook postBuild
          '';

          dontInstall = true;
          dontFixup = true;

          impureEnvVars = proxyImpureEnvVars;

          outputHashMode = "flat";
          outputHashAlgo = "sha256";
          outputHash = hash;
        };
    };

    meta = {
      description = "Module-first C++ build tool";
      homepage = "https://github.com/litocpp/lito";
      license = with licenses; [
        mit
        asl20
      ];
      mainProgram = "lito";
      maintainers = with maintainers; [ brsvh ];
      platforms = [
        "aarch64-linux"
        "x86_64-linux"
      ];
    };
  })
