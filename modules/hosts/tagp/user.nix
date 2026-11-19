{ self, ... }:
let
  user = "tagp";
in
{
  flake.nixosModules.tagpUser =
    { pkgs, config, ... }:
    {
      programs.fish.enable = true;
      # the checkout lives in this user's home; NH_FLAKE lets `nh os switch` omit it
      programs.nh.flake = "${config.users.users.${user}.home}/nixos-dotfiles";
      users.users.${user} = {
        isNormalUser = true;
        description = user;
        shell = pkgs.fish;
        extraGroups = [
          # gamemode.rules skips polkit prompts for governor/split-lock changes
          "gamemode"
          "networkmanager"
          "wheel"
        ];
      };
      home-manager.users.${user} = self.homeModules.tagpHome;
    };
}
