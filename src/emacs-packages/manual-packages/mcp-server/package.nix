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

  version = "0.7.0";

  src = fetchgit {
    url = "https://github.com/rhblind/emacs-mcp-server.git";
    rev = "6509202560334fbbd6e989c600293c860ca76be0";
    hash = "sha256-yF0ojr/+CGhCA7lhzhUijQ6qcWC6jY6EbgK6+8TM7jo=";
  };

  meta = {
    description = "Pure Elisp MCP server for GNU Emacs";
    homepage = "https://github.com/rhblind/emacs-mcp-server";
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

  pname = "mcp-server";

  files = ''(:defaults "tools/*.el" "mcp-wrapper.py" "mcp-wrapper.sh")'';

  packageRequires = [ ];
}
