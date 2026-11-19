# lightcraft - managed by the Packages menu
{
  apps.lightcraft = {
    enable = true; # Packages menu toggles this
    scope = "home";
    module =
      { pkgs, ... }:
      {
        home.packages = [ pkgs.lightcraft ];
      };
  };
}
