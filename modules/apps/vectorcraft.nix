# vectorcraft - managed by the Packages menu
{
  apps.vectorcraft = {
    enable = true; # Packages menu toggles this
    scope = "home";
    module =
      { pkgs, ... }:
      {
        home.packages = [ pkgs.vectorcraft ];
      };
  };
}
