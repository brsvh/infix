{
  fetchFromGitHub,
  git,
  lib,
  pkg-config,
  runtimeShell,
  rustPlatform,
  sqlite,
  ...
}:
let
  inherit (lib)
    licenses
    maintainers
    ;
in
rustPlatform.buildRustPackage (finalAttrs: {
  pname = "org-tools";
  version = "0.3.0";

  src = fetchFromGitHub {
    owner = "lino";
    repo = "org-tools";
    tag = "v${finalAttrs.version}";
    hash = "sha256-pl1bDrAbTB8+17CWU2DcqS6spM+vyHxDfFQedYYmpQs=";
  };

  cargoHash = "sha256-KtepG6q0TPQB7X54I2TMJEE2VbnCEGjrbH+bFT3+h/0=";

  nativeBuildInputs = [
    pkg-config
  ];

  buildInputs = [
    sqlite
  ];

  nativeCheckInputs = [
    git
  ];

  # The Nix build sandbox lacks /usr/bin/env for test scripts and shims.
  postPatch = ''
    patchShebangs --build scripts
    substituteInPlace \
      crates/org/tests/release_config_tests.rs \
      crates/org/tests/release_workflow_tests.rs \
      --replace-fail "#!/usr/bin/env bash" "#!${runtimeShell}"
  '';

  meta = {
    description = "Implementation of some things org-mode in rust";
    homepage = "https://github.com/lino/org-tools";
    license = licenses.gpl3Plus;
    mainProgram = "org";
    maintainers = with maintainers; [ brsvh ];
  };
})
