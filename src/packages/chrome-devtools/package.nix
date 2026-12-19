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
      version = "0-unstable-3592282";
      rev = "3592282f644d1cad80a621d2789de2b6cf6ce16a";
      hash = "sha256-GY7wvhw2ACTZl5yOK+1b6kaIW8QrfxY9PI8CXPtOyyQ=";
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
    rev = "f14b7ed8316b705bad7ebb14df8ef3a85f00ac85";
    hash = "sha256-AdjZ4eMYVv3E5E8qJepmbGeGzV8lbQDDl7Am8AKOVXo=";
  };

  devtoolsFrontendNodeModules = fetchurl {
    name = "devtools-frontend-node-modules.tar.gz";
    url = "https://storage.googleapis.com/chromium-nodejs/devtools-frontend/c5a8e5ddc6825ba0af9e82183491e53640c9a4b70e590637c3ed3bd7c6e4cd21";
    hash = "sha256-xajl3caCW6CvnoIYNJHlNkDJpLcOWQY3w+0718bkzSE=";
  };

  chromiumBuild = fetchFromGitiles {
    url = "https://chromium.googlesource.com/chromium/src/build";
    rev = "14cfcb89cc7e4bf100cd7bd0a3024a21636da29a";
    hash = "sha256-GoW/kDoNygDDyBlTuyjnMIdOpckC5U+KSreknZ2Z0w4=";
  };

  inspectorProtocol = fetchFromGitiles {
    url = "https://chromium.googlesource.com/deps/inspector_protocol";
    rev = "6fc5ab2adb44e3c093aafa77ad4cb42291ffe7ea";
    hash = "sha256-fpQ9AchFoD4YxFShpkuVkTLgofYKKqSF8QvXGWqafcs=";
  };
in
buildNpmPackage (finalAttrs: {
  pname = "chrome-devtools";
  version = "1.17.0";

  src = fetchFromGitHub {
    owner = "ChromeDevTools";
    repo = "chrome-devtools-mcp";
    tag = "chrome-devtools-mcp-v${finalAttrs.version}";
    hash = "sha256-TXdvgVZ5axSRXyeS/hP80zKrNhL1RA3GgobzStT/sb0=";

    postFetch = ''
      ${getExe npm-lockfile-fix} "$out/package-lock.json"
    '';
  };

  nodejs = nodejs_24;
  npmDepsHash = "sha256-s7bUoT5hyohRfGWx9CJBoyUYHFrN8NcKN68c78w/Hy0=";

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
