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

  version = "0.9.0";

  src = fetchgit {
    url = "https://github.com/yibie/textui.git";
    rev = "b2a5720b72b88582e6b0d876d7bde4f7f5de50e0";
    hash = "sha256-taCd5IE9sWXbX8gf18KIc9a9y4Yy5SkZiTTDV4Ldlfo=";
  };

  meta = {
    description = "Declarative text interfaces for Emacs";
    homepage = "https://github.com/yibie/textui";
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

  pname = "textui";

  packageRequires = [ ];
}
