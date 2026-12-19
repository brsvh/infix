{
  fetchgit,
  lib,
  melpaBuild,
  org,
  textui,
  ...
}:
let
  inherit (lib)
    licenses
    maintainers
    ;

  version = "0.3.1";

  src = fetchgit {
    url = "https://github.com/yibie/org-table-widget.git";
    rev = "f18d93761924c4cbd4e91e1d6bd7058fa866e3b1";
    hash = "sha256-VxlR47ysxtkAIxTs+spDYKYTOzUNIjpM5GF3Cspi0T4=";
  };

  meta = {
    description = "Responsive pixel-aligned Org tables";
    homepage = "https://github.com/yibie/org-table-widget";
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

  pname = "org-table-widget";

  packageRequires = [
    org
    textui
  ];
}
