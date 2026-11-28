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
    rev = "9dc95fd19ed06642ed34849d2bfa7323809633f7";
    hash = "sha256-jlAh0jgS8xrPvp9pqrjbozuPvSheGd9lNcwo+f4ItHk=";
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
