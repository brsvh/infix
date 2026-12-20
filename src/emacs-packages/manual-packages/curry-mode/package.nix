{
  fetchgit,
  lib,
  melpaBuild,
  ...
}:
let
  inherit (lib)
    licenses
    maintainers
    ;

  version = "0.1.0";

  src = fetchgit {
    url = "https://github.com/tmcgilchrist/curry-mode.git";
    rev = "129143152c55b65e152996c46ce30f45fc4da9cc";
    hash = "sha256-NJRocTtSHnhrWt3DnmvKiN/1BE6kKs1+AVts3gAUQuw=";
  };

  meta = {
    description = "Tree-sitter powered Haskell major mode for Emacs";
    homepage = "https://github.com/tmcgilchrist/curry-mode";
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

  packageRequires = [ ];
  pname = "curry-mode";
}
