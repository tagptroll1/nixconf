# claude-hub - managed by the Packages menu
{
  apps.claude-hub = {
    enable = true; # Packages menu toggles this
    scope = "home";
    module =
      { pkgs, ... }:
      let
        hubDir = "/mnt/bigboi/dev/home";
        # Separate command so plain `claude` keeps opening in the current project.
        hub = pkgs.writeShellApplication {
          name = "hub";
          runtimeInputs = [ pkgs.tmux ];
          text = ''
            if [ -n "''${TMUX:-}" ]; then
              exec tmux new-window -n hub -c ${hubDir} claude "$@"
            fi
            # Outside tmux (keybind): reattach the hub session instead of stacking new ones.
            exec tmux new-session -A -s hub -c ${hubDir} claude "$@"
          '';
        };
      in
      {
        home.packages = [ hub ];
      };
  };
}
