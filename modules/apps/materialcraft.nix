# materialcraft - managed by the Packages menu
{
  apps.materialcraft = {
    enable = true; # Packages menu toggles this
    scope = "home";
    module =
      { pkgs, ... }:
      {
        # Not in nixpkgs yet.
        home.packages = [
          (pkgs.callPackage ../../pkgs/craft-app.nix { } {
            pname = "materialcraft";
            version = "0.4.1";
            hash = "sha256-iEc6f1vlhhqpC1qvyiiRvMBPgUYsamUfz74MEegwxUA=";
            cargoHash = "sha256-bTeJ9q545kcNZDAn8ZCwC0RrERImNNl+uISBsLjK208=";
            description = "Node-based procedural PBR material designer";
          })
        ];
      };
  };
}
