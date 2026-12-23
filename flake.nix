{
  description = "My main baby";
  inputs = {
    nixpkgs.url = "nixpkgs/nixos-unstable";
    # only for xdg-desktop-portal-wlr 0.7.1: 0.8.x ext_image_copy_capture path breaks
    # screencast on mango+nvidia (frozen first frame); drop when fixed upstream
    nixpkgs-xdpw.url = "github:NixOS/nixpkgs/nixos-24.11";
    # only for proton-ge-bin: bump it alone, ahead of nixos-unstable, with
    # `nix flake update nixpkgs-proton`
    nixpkgs-proton.url = "github:NixOS/nixpkgs/master";
    # only for vencord: Discord's rspack bundle crashes vencord < 1.15.16 (black vesktop);
    # drop when nixos-unstable catches up
    nixpkgs-vencord.url = "github:NixOS/nixpkgs/master";
    # only for claude-code: Opus/Sonnet 5.6 need >= 2.1.354. Bump it alone with
    # `nix flake update nixpkgs-claude`; drop when nixos-unstable catches up
    nixpkgs-claude.url = "github:NixOS/nixpkgs/master";
    # only for the nixpkgs *craft apps: held at their versions while nixpkgs moves on
    # (vectorcraft 0.25.1 in later nixpkgs fails its patchPhase); bump by editing the rev
    nixpkgs-craft.url = "github:NixOS/nixpkgs/e713fda5ec9fad59317d86214b1ee646a11896ea";
    # only for modules/apps/wowup-cf.nix: nixpkgs lags the release; drop when it catches up
    wowup-cf-appimage = {
      url = "file+https://github.com/WowUp/WowUp.CF/releases/download/v2.25.5/WowUp-CF-2.25.5.AppImage";
      flake = false;
    };
    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Collector behind the network panel; see modules/features/networker.nix.
    networker = {
      url = "github:tagptroll1/networker";
      flake = false;
    };
    # Claude Hub (package + hubd service, modules/apps/claude-hub.nix).
    # git+file sees only committed/staged files; `nix flake update hub` after hub commits.
    hub = {
      url = "git+file:///mnt/bigboi/dev/home";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Foreskin (Rust Foreman2 port, modules/apps/foreskin.nix).
    # Built locally from GitHub main: push foreskin, then `nix flake update foreskin`.
    foreskin = {
      url = "github:tagptroll1/foreskin";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # mango upstream plus the stage layout
    mangowm = {
      url = "github:tagptroll1/mango";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # master for 18c95fae4a (lock emits lockStateChanged on unlock; 0.3.2 can't relock
    # after first unlock); back to nixpkgs once it ships a newer release
    quickshell = {
      url = "github:quickshell-mirror/quickshell";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # bwrap sandbox builder for modules/apps/freetube.nix
    nixpak = {
      url = "github:nixpak/nixpak";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.flake-parts.follows = "flake-parts";
    };

    flake-parts.url = "github:hercules-ci/flake-parts";
    import-tree.url = "github:vic/import-tree";
  };

  outputs = inputs: inputs.flake-parts.lib.mkFlake { inherit inputs; } (inputs.import-tree ./modules);
}
