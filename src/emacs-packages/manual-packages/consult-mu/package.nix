{
  consult,
  embark,
  embark-consult,
  fetchgit,
  goto-chg,
  lib,
  melpaBuild,
  mu4e,
  ...
}:
let
  inherit (lib)
    licenses
    maintainers
    ;

  version = "1.0";

  src = fetchgit {
    url = "https://github.com/armindarvish/consult-mu.git";
    rev = "50c05548082160f825ff8feaa244cd615dc9c838";
    hash = "sha256-zEBIem+0b8uZzI0c1wEkPiOPbXID/SSqi/gruqjomdI=";
  };

  meta = {
    description = "Consult Mu4e asynchronously in GNU Emacs";
    homepage = "https://github.com/armindarvish/consult-mu";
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

  pname = "consult-mu";

  packageRequires = [
    consult
    embark
    embark-consult
    goto-chg
    mu4e
  ];
}
