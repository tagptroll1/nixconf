# filmcraft - managed by the Packages menu
{
  apps.filmcraft = {
    enable = true; # Packages menu toggles this
    scope = "home";
    module =
      { pkgs, ... }:
      {
        home.packages = [ pkgs.filmcraft ];
      };
  };
}
