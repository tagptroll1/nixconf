# vesktop - managed by the Packages menu
#
# Its pnpm build dep is flagged insecure; the permit is build plumbing and lives
# in modules/hosts/tagp/configuration.nix.
{ inputs, ... }:
{
  apps.vesktop = {
    enable = true; # Packages menu toggles this
    scope = "home";
    module =
      { pkgs, ... }:
      let
        configPath = ../../config;
        # Vencord built with our userplugins (shell mention shelf). From nixpkgs-vencord
        # (see flake.nix); back to pkgs.vencord when unstable ships >= 1.15.16.
        vencordPkgs = inputs.nixpkgs-vencord.legacyPackages.${pkgs.stdenv.hostPlatform.system};
        vencord = vencordPkgs.vencord.overrideAttrs (old: {
          # preBuild, not postPatch: postPatch feeds the pnpmDeps FOD.
          preBuild = (old.preBuild or "") + ''
            cp -r ${configPath + /vesktop/userplugins} src/userplugins
            chmod -R u+w src/userplugins
          '';
        });
      in
      {
        home.packages = [
          (pkgs.vesktop.override {
            withSystemVencord = true;
            inherit vencord;
          })
        ];
        home.file.".config/discord/settings.json".source = (configPath + /discord/settings.json);
      };
  };
}
