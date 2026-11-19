# soundcraft - managed by the Packages menu
{
  apps.soundcraft = {
    enable = true; # Packages menu toggles this
    scope = "home";
    module =
      { pkgs, ... }:
      {
        home.packages = [ pkgs.soundcraft ];
      };
  };
}
