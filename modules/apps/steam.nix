# steam - managed by the Packages menu
#
# System scope: steam, gamescope and gamemode are NixOS options (wrappers, a
# firewall hole, a setcap'd binary), none of which home-manager can set.
{
  apps.steam = {
    enable = true; # Packages menu toggles this
    scope = "system";
    module =
      {
        pkgs,
        lib,
        config,
        ...
      }:
      let
        gs = config.programs.gamescope;
        # shared by fullscreen and windowed; the wrapper's args can't be undone per call
        baseArgs = [
          "--backend sdl"
          "-r 240"
          "-S fit"
        ];
      in
      {
        programs.steam = {
          enable = true;
          package = pkgs.steam.override { extraArgs = "-pipewire"; };
          remotePlay.openFirewall = true;
          dedicatedServer.openFirewall = true;
          extraCompatPackages = with pkgs; [
            proton-ge-bin
          ];
        };

        programs.gamemode.enable = true;

        # switch restarts gamemoded before /run/wrappers is regenerated, so it keeps
        # pkexec'ing the old build's helpers, which the new policy doesn't annotate
        security.polkit.extraConfig = ''
          polkit.addRule(function (action, subject) {
            if (action.id == "org.freedesktop.policykit.exec" &&
                subject.isInGroup("gamemode") &&
                /^\/nix\/store\/[a-z0-9]{32}-gamemode-[^\/]+\/libexec\/(cpucorectl|cpugovctl|gpuclockctl|procsysctl)$/
                  .test(action.lookup("program"))) {
              return polkit.Result.YES;
            }
          });
        '';

        # steam shader pre-compile (fossilize_replay) saturates all cores even at nice 19;
        # SCHED_IDLE + idle io = only runs on cycles game doesn't want
        services.ananicy = {
          enable = true;
          package = pkgs.ananicy-cpp;
          # empty provider: skip community ruleset, apply extraRules only
          rulesProvider = pkgs.runCommand "ananicy-no-default-rules" { } ''
            mkdir -p $out/etc/ananicy.d/00-default
          '';
          extraRules = [
            {
              name = "fossilize_replay";
              sched = "idle";
              ioclass = "idle";
            }
          ];
        };

        programs.gamescope = {
          enable = true;
          enableWsi = true;
          capSysNice = false;
          # Steam's LD_LIBRARY_PATH swaps in its runtime's old libSDL2, which the sdl
          # backend can't start on. DT_RPATH outranks LD_LIBRARY_PATH (RUNPATH doesn't),
          # so gamescope keeps its own libs while the game still inherits Steam's env.
          package =
            (pkgs.gamescope.override {
              # Gamescope-only SDL3, so the patch doesn't rebuild everything else on SDL
              SDL2 = pkgs.sdl2-compat.override {
                sdl3 = pkgs.sdl3.overrideAttrs (old: {
                  patches = (old.patches or [ ]) ++ [ ../../patches/sdl3-x11-focus-clipboard.patch ];
                });
              };
            }).overrideAttrs
              (old: {
                postFixup = (old.postFixup or "") + ''
                  bin=$out/bin/.gamescope-wrapped
                  ${pkgs.lib.getExe pkgs.patchelfUnstable} --force-rpath \
                    --set-rpath "$(${pkgs.lib.getExe pkgs.patchelfUnstable} --print-rpath $bin)" $bin
                '';
              });
          # gamescope never gets mango's keymap and falls back to us
          env = {
            XKB_DEFAULT_LAYOUT = "no";
            XKB_DEFAULT_VARIANT = "nodeadkeys";
            SDL_VIDEODRIVER = "x11";
          };
          # sdl: only backend that syncs host clipboard into the game (needs the SDL3
          # patch above for copies made outside the game).
          # output side matches the main monitor; games add only -w/-h
          args = baseArgs ++ [
            "-f"
            "-W 3440"
            "-H 1440"
            "--force-grab-cursor"
          ];
        };

        # 16:9 on the ultrawide; default -S fit adds the black bars
        environment.systemPackages = [
          (pkgs.writeShellScriptBin "gamescope169" ''
            exec gamescope -w 2560 -h 1440 -- gamemoderun "$@"
          '')
          # windowed for tiling: bypasses the wrapper's -f/--force-grab-cursor, keeps its env
          (pkgs.writeShellScriptBin "gamescopew" ''
            ${lib.concatMapAttrsStringSep "\n" (k: v: '': "''${${k}:=${v}}"; export ${k}'') gs.env}
            exec ${lib.getExe' gs.package "gamescope"} ${toString baseArgs} \
              -W 1920 -H 1080 -- gamemoderun "$@"
          '')
        ];
      };
  };
}
