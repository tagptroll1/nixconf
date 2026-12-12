# foreskin - managed by the Packages menu
#
# Rust port of Foreman2, built locally from GitHub (flake input `foreskin`, see flake.nix).
# Push foreskin changes, then `nix flake update foreskin` here, or this keeps building
# the old revision.
# The package wraps LD_LIBRARY_PATH (winit dlopens wayland/X11/GL) and ships the
# .desktop entry + icon.
{ inputs, ... }:
{
  apps.foreskin = {
    enable = true; # Packages menu toggles this
    scope = "home";
    module =
      { pkgs, ... }:
      {
        home.packages = [ inputs.foreskin.packages.${pkgs.stdenv.hostPlatform.system}.default ];
      };
  };
}
