# effectcraft - managed by the Packages menu
{
  apps.effectcraft = {
    enable = true; # Packages menu toggles this
    scope = "home";
    module =
      { pkgs, ... }:
      {
        # Not in nixpkgs yet.
        home.packages = [
          (pkgs.callPackage ../../pkgs/craft-app.nix { } {
            pname = "effectcraft";
            version = "0.24.1";
            hash = "sha256-dtqPop1xmtd/duzJt02QCZj5zrtVtyvUI8hj4TbeSkc=";
            cargoHash = "sha256-TyxQTE247lH2Q1vUJQZudrYSHx7DS+DF5ZfbUUpB/XI=";
            description = "Motion graphics and visual effects";
            buildInputs = [ pkgs.alsa-lib ];
          })
        ];
      };
  };
}
