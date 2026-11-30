# Nix daemon settings + GC.
#
# Single purpose: the Nix store/daemon configuration every NixOS box needs —
# experimental features, trusted users, automatic GC. Shared by desktops and
# servers (both previously re-declared this identical block).
{
  config,
  lib,
  myvars,
  ...
}:

let
  cfg = config.modules.nix;
in

{
  options.modules.nix = {
    enable = lib.mkEnableOption "nix daemon settings and GC";

    mainUser = lib.mkOption {
      type = lib.types.str;
      default = myvars.username;
      description = "User trusted to control the nix daemon.";
    };
  };

  config = lib.mkIf cfg.enable {
    nix.settings = {
      experimental-features = [
        "nix-command"
        "flakes"
      ];
      # This is what the daemon actually reads (/etc/nix/nix.conf). The
      # equivalent block in flake.nix only applies to `nix` commands run inside
      # a checkout and only with --accept-flake-config, so on its own it left
      # every host substituting from cache.nixos.org alone.
      #
      # numtide carries the non-nixpkgs half of this tree: of 200 sampled output
      # paths it had 122, including 61% of everything cache.nixos.org did not.
      # Its key is published at https://cache.numtide.com/index.html.
      # mkForce: the NixOS default is ["https://cache.nixos.org/"], which would
      # be concatenated onto this list and leave the same cache listed twice.
      substituters = lib.mkForce [
        "https://cache.nixos.org"
        "https://nix-community.cachix.org"
        "https://cache.numtide.com"
      ];
      trusted-public-keys = lib.mkForce [
        "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY="
        "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
        "niks3.numtide.com-1:DTx8wZduET09hRmMtKdQDxNNthLQETkc/yaX7M4qK0g="
      ];
      # Deduplicate identical store paths after every nix command. Each
      # command takes a bit longer; GC still runs on the weekly timer below.
      auto-optimise-store = true;
      # mkForce: the NixOS default is ["root"], which would otherwise be
      # concatenated into this list and write `trusted-users = root root …`.
      trusted-users = lib.mkForce [
        "root"
        cfg.mainUser
      ];
    };

    nix.gc = {
      automatic = true;
      dates = "weekly";
      options = "--delete-older-than 14d";
    };
  };
}
