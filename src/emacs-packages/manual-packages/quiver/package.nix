{
  cairo,
  emacs,
  fetchgit,
  gtk3,
  lib,
  libx11,
  libxcb,
  libxdamage,
  libxext,
  libxfixes,
  libxrender,
  melpaBuild,
  pkg-config,
  stdenv,
  ...
}:
let
  inherit (lib)
    licenses
    maintainers
    optionals
    ;

  ext =
    stdenv.hostPlatform.extensions.sharedLibrary;

  version = "0.6.1";

  src = fetchgit {
    url = "https://github.com/vidjuheffex/quiver.git";
    rev = "692164976ccd7206ab52a977db14c338def56e5b";
    hash = "sha256-2ArTFc23v9UQi6Cd90s9mOBWf39lGXuue1R5hWT9YN0=";
  };

  meta = {
    description = "DrRacket-style semantic binding arrows for GNU Emacs";
    homepage = "https://github.com/vidjuheffex/quiver";
    license = licenses.gpl3Plus;
    maintainers = with maintainers; [ brsvh ];
  };
in
melpaBuild {
  inherit
    meta
    src
    version
    ;

  buildInputs =
    optionals stdenv.hostPlatform.isLinux
      [
        cairo
        gtk3
        libx11
        libxcb
        libxdamage
        libxext
        libxfixes
        libxrender
      ];

  nativeBuildInputs =
    optionals stdenv.hostPlatform.isLinux
      [
        pkg-config
      ];

  packageRequires = [ ];
  pname = "quiver";

  # Precompile the matching native renderer beside the package so the
  # read-only Nix store does not require interactive quiver-build-native.
  postBuild = ''
    backend="$(
      "${emacs}/bin/emacs" -Q --batch --eval '
        (let ((features (split-string system-configuration-features)))
          (princ
           (cond
            ((not (member "MODULES" features)) "none")
            ((member "PGTK" features) "pgtk")
            ((member "X11" features) "x11")
            (t "none"))))
      '
    )"

    case "$backend" in
      pgtk)
        read -r -a cflags <<< "$("$PKG_CONFIG" --cflags gtk+-3.0 cairo)"
        read -r -a libs <<< "$("$PKG_CONFIG" --libs gtk+-3.0 cairo)"

        "$CC" -std=c11 -Wall -Wextra -O2 -fPIC -shared \
          -I"${emacs}/include" \
          "''${cflags[@]}" \
          native/quiver-pgtk.c \
          -o "quiver-pgtk${ext}" \
          "''${libs[@]}" -lm
        ;;
      x11)
        read -r -a cflags <<< "$("$PKG_CONFIG" --cflags cairo xcb xcb-shape xcb-damage xcb-xfixes)"
        read -r -a libs <<< "$("$PKG_CONFIG" --libs cairo xcb xcb-shape xcb-damage xcb-xfixes)"

        "$CC" -std=c11 -Wall -Wextra -O2 -fPIC -shared \
          -I"${emacs}/include" \
          "''${cflags[@]}" \
          native/quiver-x11.c \
          -o "quiver-x11${ext}" \
          "''${libs[@]}" -lm

        read -r -a alpha_cflags <<< "$("$PKG_CONFIG" --cflags cairo x11 xext xrender xfixes xdamage)"
        read -r -a alpha_libs <<< "$("$PKG_CONFIG" --libs cairo x11 xext xrender xfixes xdamage)"

        "$CC" -std=c11 -Wall -Wextra -O2 \
          "''${alpha_cflags[@]}" \
          native/quiver-x11-alpha.c \
          -o quiver-x11-alpha-helper \
          "''${alpha_libs[@]}" -lm
        ;;
      none)
        ;;
    esac
  '';

  postInstall = ''
    outd="$out/share/emacs/site-lisp/elpa/$ename-$melpaVersion"

    for artifact in "quiver-pgtk${ext}" "quiver-x11${ext}" quiver-x11-alpha-helper; do
      if [ -f "$artifact" ]; then
        install -m 755 "$artifact" "$outd/$artifact"
      fi
    done
  '';
}
