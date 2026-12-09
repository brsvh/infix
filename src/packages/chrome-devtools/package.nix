{
  buildNpmPackage,
  chromium,
  esbuild,
  fetchFromGitHub,
  fetchFromGitiles,
  fetchurl,
  gn,
  lib,
  ninja,
  nodejs_24,
  npm-lockfile-fix,
  python3,
  typescript,
  browser ? chromium,
  ...
}:
let
  inherit (lib)
    getExe
    intersectLists
    licenses
    maintainers
    ;

  # devtools-frontend's bundled JS wrapper enforces an exact esbuild version match.
  esbuildPinned = esbuild.overrideAttrs (
    finalAttrs: _: {
      version = "0.28.2";

      src = fetchFromGitHub {
        owner = "evanw";
        repo = "esbuild";
        rev = "v${finalAttrs.version}";
        hash = "sha256-I1u+9U5Oj/KzxSjCxwyitwSuDKimatkbC3R2OtaUsfM=";
      };
    }
  );

  # devtools-frontend requires GN's public_inputs support from its pinned revision.
  gnPinned =
    (gn.override {
      version = "0-unstable-8bd5f7a";
      rev = "8bd5f7a61c5b59296a1826b1a1062cd7d9eb78ae";
      hash = "sha256-fiuyMKNfzlBwQF0ttOO+pPtDbopFaDswykCbZXybT2Y=";
    }).overrideAttrs
      {
        # Newer GN invokes $LD with compiler driver flags (-Wl,...) unless unset.
        preConfigure = ''
          unset LD
        '';
      };

  devtoolsFrontend = fetchFromGitHub {
    owner = "ChromeDevTools";
    repo = "devtools-frontend";
    rev = "7f11eaf713bd15f733cc967e20df5dedd4485a24";
    hash = "sha256-7uVbqc3xABsRbCXzhtSdoa9zRdTHE6sbucD93Am/Jn0=";
  };

  devtoolsFrontendNodeModules = fetchurl {
    name = "devtools-frontend-node-modules.tar.gz";
    url = "https://storage.googleapis.com/chromium-nodejs/devtools-frontend/c67f72622077f8d20a0d641e63f95772120577b846ace3e3d434db9f13188350";
    hash = "sha256-xn9yYiB3+NIKDWQeY/lXchIFd7hGrOPj1DTbnxMYg1A=";
  };

  chromiumBuild = fetchFromGitiles {
    url = "https://chromium.googlesource.com/chromium/src/build";
    rev = "075a86879493459a32a7348168b607ac9d16585c";
    hash = "sha256-ngg/oiOpcwAoHyTbi7DOR5Stc8XuwdZkRbi+ZlYWFCU=";
  };

  inspectorProtocol = fetchFromGitiles {
    url = "https://chromium.googlesource.com/deps/inspector_protocol";
    rev = "6fc5ab2adb44e3c093aafa77ad4cb42291ffe7ea";
    hash = "sha256-fpQ9AchFoD4YxFShpkuVkTLgofYKKqSF8QvXGWqafcs=";
  };
in
buildNpmPackage (finalAttrs: {
  pname = "chrome-devtools";
  version = "1.16.0";

  src = fetchFromGitHub {
    owner = "ChromeDevTools";
    repo = "chrome-devtools-mcp";
    tag = "chrome-devtools-mcp-v${finalAttrs.version}";
    hash = "sha256-Fe2zMthANAi+NOJg05RB4eNFzmglQc/aJRNWTz+SW28=";

    postFetch = ''
      ${getExe npm-lockfile-fix} "$out/package-lock.json"
    '';
  };

  nodejs = nodejs_24;
  npmDepsHash = "sha256-rgwJ4JyytBSwnPLPLn5qsYABGES9bW6kIN64xQtso+c=";

  # Populate the devtools-frontend checkout and wire Nixpkgs build tools in place of gclient/CIPD.
  postUnpack = ''
    devtoolsDir="$TMPDIR/devtools-frontend"
    cp -R ${devtoolsFrontend}/. "$devtoolsDir"
    chmod -R u+w "$devtoolsDir"

    mkdir -p "$devtoolsDir/node_modules"
    tar -xzf ${devtoolsFrontendNodeModules} -C "$devtoolsDir/node_modules"

    mkdir -p "$devtoolsDir/build"
    cp -R ${chromiumBuild}/. "$devtoolsDir/build"
    chmod -R u+w "$devtoolsDir/build"
    touch "$devtoolsDir/build/config/gclient_args.gni"
    printf 'LASTCHANGE=0-0\nLASTCHANGE_YEAR=2026\n' > "$devtoolsDir/build/util/LASTCHANGE"
    printf '1796860800\n' > "$devtoolsDir/build/util/LASTCHANGE.committime"

    mkdir -p "$devtoolsDir/third_party/inspector_protocol"
    cp -R ${inspectorProtocol}/. "$devtoolsDir/third_party/inspector_protocol"
    chmod -R u+w "$devtoolsDir/third_party/inspector_protocol"

    mkdir -p \
      "$devtoolsDir/buildtools/linux64" \
      "$devtoolsDir/third_party/cpython3/host/bin" \
      "$devtoolsDir/third_party/esbuild" \
      "$devtoolsDir/third_party/ninja" \
      "$devtoolsDir/third_party/node/linux/node-linux-x64/bin" \
      "$devtoolsDir/third_party/typescript/linux-amd64/src"

    ln -s ${getExe gnPinned} "$devtoolsDir/buildtools/linux64/gn"
    ln -s ${getExe python3} "$devtoolsDir/third_party/cpython3/host/bin/python3"
    ln -s ${getExe esbuildPinned} "$devtoolsDir/third_party/esbuild/esbuild"
    ln -s ${getExe ninja} "$devtoolsDir/third_party/ninja/ninja"
    ln -s ${getExe nodejs_24} "$devtoolsDir/third_party/node/linux/node-linux-x64/bin/node"
    ln -s ${typescript}/lib/typescript "$devtoolsDir/third_party/typescript/linux-amd64/src/lib"
  '';

  patches = [
    ./browser-executable-path.patch
  ];

  env = {
    PUPPETEER_SKIP_DOWNLOAD = "true";
  };

  # npmConfigHook skips the root prepare script, which fixes trace-engine types.
  preBuild = ''
    node scripts/prepare.ts
  '';

  buildPhase = ''
    runHook preBuild
    devtoolsDir="$TMPDIR/devtools-frontend"
    rm -rf "$devtoolsDir/for_agents"
    mkdir -p "$devtoolsDir/for_agents"
    cp -al "$PWD/." "$devtoolsDir/for_agents"
    (
      cd "$devtoolsDir"
      export NODE_OPTIONS="''${NODE_OPTIONS:-} --max_old_space_size=4096"
      ./buildtools/linux64/gn gen out/Default --args=is_debug=false
      ./third_party/ninja/ninja -C out/Default -j "$NIX_BUILD_CORES" for_agents/src:all
    )
    node scripts/stage-npm-package.ts \
      --devtools-dir "$devtoolsDir" \
      --out-dir out/Default \
      --dest "$PWD"
    runHook postBuild
  '';

  npmPackFlags = [
    "--ignore-scripts"
  ];

  # Updates are managed by Nix, not the upstream npm update checker.
  makeWrapperArgs = [
    "--set CHROME_DEVTOOLS_MCP_NO_UPDATE_CHECKS 1"
    "--set-default PUPPETEER_EXECUTABLE_PATH ${getExe browser}"
  ];

  doInstallCheck = true;

  installCheckPhase = ''
    runHook preInstallCheck

    for command in chrome-devtools chrome-devtools-mcp; do
      test -x "$out/bin/$command"
      PATH= "$out/bin/$command" --help > /dev/null
      test "$(PATH= "$out/bin/$command" --version)" = "${finalAttrs.version}"
    done

    runHook postInstallCheck
  '';

  meta = {
    changelog = "https://github.com/ChromeDevTools/chrome-devtools-mcp/releases/tag/chrome-devtools-mcp-v${finalAttrs.version}";
    description = "Chrome DevTools CLI and MCP server for coding agents";
    homepage = "https://github.com/ChromeDevTools/chrome-devtools-mcp";
    license = licenses.asl20;
    mainProgram = "chrome-devtools";
    maintainers = with maintainers; [ brsvh ];
    platforms = intersectLists nodejs_24.meta.platforms browser.meta.platforms;
  };
})
