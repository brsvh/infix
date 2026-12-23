{
  cache,
  hci-effects,
  packages,
  pkgs,
  rev,
}:
let
  inherit (pkgs.lib)
    attrValues
    mapAttrs
    toJSON
    ;

  request =
    pkgs.writeText "publish-request.json"
      (toJSON {
        inherit
          cache
          rev
          ;

        # Keep the output contexts so the Effect depends on every output.
        packages = mapAttrs (
          _: outputs: map toString (attrValues outputs)
        ) packages;
      });
in
hci-effects.mkEffect {
  name = "publish-packages";
  dontUnpack = true;

  inputs = with pkgs; [
    nix
    nodejs
  ];

  secretsMap = {
    git = {
      type = "GitToken";
    };

    public-cache = "public-cache-upload";
  };

  NIX_CONFIG = ''
    experimental-features = nix-command
  '';

  effectScript = ''
    node ${./publish.mjs} ${request}
  '';
}
