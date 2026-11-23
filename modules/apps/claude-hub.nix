# claude-hub - managed by the Packages menu
#
# Package and service come from the hub repo (flake input `hub`, see flake.nix).
# `git+file` sees only committed or staged files: commit hub changes, then
# `nix flake update hub` here, or this keeps building the old revision.
#
# One-time setup the module cannot do (no sops on the desktop): run
# `claude setup-token` and write the token, one line, to
# ~/.config/hubd/claude-token (chmod 600). hubd refuses a group/world-readable
# file. Never run hub sessions with --bare: it does not read the token.
{ inputs, ... }:
{
  apps.claude-hub = {
    enable = true; # Packages menu toggles this
    scope = "home";
    module =
      { pkgs, ... }:
      let
        # hubd + hubctl + the `hub` command. The package wraps hubd's runtime
        # PATH (bwrap, git, tmux, nix, go, claude), so the unit sets none.
        hubPkg = inputs.hub.packages.${pkgs.stdenv.hostPlatform.system}.default;
        dataDir = "/mnt/bigboi/dev/home";
        stateDir = "${dataDir}/state";

        # /mnt/bigboi is a nofail disk and the user manager sees no mount unit
        # for it, so wait for the state dir here. Failing after the wait lets
        # Restart=on-failure retry; hubd itself never creates a missing state dir.
        waitState = pkgs.writeShellScript "hubd-wait-state" ''
          for _ in $(seq 60); do
            [ -d ${stateDir} ] && exit 0
            sleep 1
          done
          echo "hubd: ${stateDir} missing (data disk not mounted?)" >&2
          exit 1
        '';
      in
      {
        # `hub` = CLI subcommands (task, status, ...) or the tmux hub session.
        home.packages = [ hubPkg ];

        systemd.user.services.hubd = {
          Unit = {
            Description = "Claude Hub daemon (loopback 127.0.0.1:8390)";
          };
          Service = {
            ExecStartPre = waitState;
            # Loopback only; the token file lives outside the store.
            ExecStart = builtins.concatStringsSep " " [
              "${hubPkg}/bin/hubd"
              "-addr 127.0.0.1:8390"
              "-state ${stateDir}"
              "-projects ${dataDir}/projects.json"
              "-claude-token-file %h/.config/hubd/claude-token"
            ];
            # The user's default tmux server socket (/tmp/tmux-<uid>), for the UI "Open" button.
            Environment = [ "TMUX_TMPDIR=/tmp" ];
            Restart = "on-failure";
            RestartSec = 5;
          };
          Install.WantedBy = [ "default.target" ];
        };
      };
  };
}
