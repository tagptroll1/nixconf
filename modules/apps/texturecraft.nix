# texturecraft - managed by the Packages menu
{
  apps.texturecraft = {
    enable = true; # Packages menu toggles this
    scope = "home";
    module =
      { pkgs, ... }:
      {
        # Not in nixpkgs yet.
        home.packages = [
          (pkgs.callPackage ../../pkgs/craft-app.nix { } {
            pname = "texturecraft";
            version = "0.6.1";
            hash = "sha256-XuT3TLSGO4DvChp4NB71pKdpJbul9W6kUhNy752dM1A=";
            cargoHash = "sha256-wexsot0eXfFZ2BbgZ+BywpxVKcL6e1NPjc9Tnk7iDHY=";
            description = "3D PBR texture painter";
          })
        ];
      };
  };
}
