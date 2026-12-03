# foreman2 - managed by the Packages menu
#
# Factorio production planner, from the cross-platform fork's prebuilt release.
# Own presets go by hand into ~/.local/share/foreman2/Presets/.
{
  apps.foreman2 = {
    enable = true; # Packages menu toggles this
    scope = "home";
    module =
      { pkgs, ... }:
      let
        inherit (pkgs) lib coreutils;

        # dlopen'd by Avalonia and .NET, so not in NEEDED and missed by autoPatchelf.
        runtimeLibs = with pkgs; [
          libx11
          libxcb
          libice
          libsm
          libxrandr
          libxi
          libxcursor
          libxext
          libxrender
          libglvnd
          fontconfig
          icu
          openssl
        ];

        # The app writes presets, saved graphs and logs next to its executable,
        # which the read-only store cannot hold, so it runs from a copy.
        launcher = pkgs.writeShellScript "foreman2-launcher" ''
          set -eu
          src=$1
          shift
          appdir="''${XDG_DATA_HOME:-$HOME/.local/share}/foreman2"
          marker="$appdir/.nix-source"

          if [ "$(${coreutils}/bin/cat "$marker" 2>/dev/null)" != "$src" ]; then
            ${coreutils}/bin/mkdir -p "$appdir"
            # Copies over the old version without clearing it, keeping user data.
            # Store modes are read-only and would block the next update. Replacing
            # files instead of rewriting them leaves a running instance intact.
            ${coreutils}/bin/cp -rT --remove-destination --no-preserve=mode,ownership "$src" "$appdir"
            ${coreutils}/bin/chmod u+x "$appdir/Foreman" "$appdir/createdump"
            # Last, so an interrupted copy is redone on the next start.
            printf '%s\n' "$src" > "$marker"
          fi

          export LD_LIBRARY_PATH="${lib.makeLibraryPath runtimeLibs}''${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
          # Foreman runs Factorio headless for preset export. Steam's Factorio is a
          # generic-linux build behind a #!/bin/bash wrapper, so it needs the FHS env.
          exec ${lib.getExe pkgs.steam-run} "$appdir/Foreman" "$@"
        '';

        foreman2 = pkgs.stdenv.mkDerivation (finalAttrs: {
          pname = "foreman2";
          version = "2.4.0-xplat.1";

          src = pkgs.fetchurl {
            url = "https://github.com/JortVlaming/Foreman2-crossplatform/releases/download/v${finalAttrs.version}/Foreman2-v${finalAttrs.version}-linux-x64.tar.gz";
            hash = "sha256-L4+BzmEmv7aGRlVk3ipk5Ns/VcnlH00IEBpoqx+bAlA=";
          };

          nativeBuildInputs = with pkgs; [
            autoPatchelfHook
            copyDesktopItems
            makeWrapper
          ];
          buildInputs = with pkgs; [
            stdenv.cc.cc.lib
            fontconfig
          ];

          # Only the optional .NET tracing provider wants it, and the runtime
          # carries on when that fails to load.
          autoPatchelfIgnoreMissingDeps = [ "liblttng-ust.so.0" ];
          # Stripping can corrupt the .NET apphost and native runtime libraries.
          dontStrip = true;

          desktopItems = [
            (pkgs.makeDesktopItem {
              name = "foreman2";
              desktopName = "Foreman 2";
              genericName = "Factorio Production Planner";
              comment = "Factorio production flowchart planner";
              exec = "foreman2 %f";
              icon = "foreman2";
              terminal = false;
              categories = [
                "Game"
                "StrategyGame"
              ];
              mimeTypes = [ "application/x-foreman-graph" ];
              startupWMClass = "Foreman";
              keywords = [
                "factorio"
                "planner"
                "production"
                "calculator"
              ];
            })
          ];

          installPhase = ''
            runHook preInstall

            mkdir -p $out/share/foreman2
            cp -r app $out/share/foreman2/app
            install -Dm644 packaging/foreman2.png $out/share/icons/hicolor/256x256/apps/foreman2.png
            install -Dm644 packaging/foreman2-mime.xml $out/share/mime/packages/foreman2.xml
            makeWrapper ${launcher} $out/bin/foreman2 --add-flags $out/share/foreman2/app

            runHook postInstall
          '';

          meta.mainProgram = "foreman2";
        });
      in
      {
        home.packages = [ foreman2 ];
      };
  };
}
