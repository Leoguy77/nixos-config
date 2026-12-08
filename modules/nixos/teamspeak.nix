# TeamSpeak 3 voice server.
#
# Wraps nixpkgs' services.teamspeak3 with three house decisions: where the state
# lives, the backup path it contributes, and the uid it runs as.
{
  config,
  lib,
  ...
}:

let
  cfg = config.modules.teamspeak;
in
{
  options.modules.teamspeak = {
    enable = lib.mkEnableOption "TeamSpeak 3 voice server";

    dataDir = lib.mkOption {
      type = lib.types.path;
      default = "/var/lib/teamspeak3-server";
      description = "Database, logs and the file-transfer tree.";
    };
  };

  config = lib.mkIf cfg.enable {
    # 9987 is not a preference: it is the uid the docker image used on the
    # Debian host, so the restored tree is already owned correctly. A restore
    # carries numeric owners, not names, and nixpkgs' default (124) would leave
    # the server unable to write to its own database. `mkForce` because
    # `ids.nix` states 124 at normal priority, not as a default.
    ids.uids.teamspeak = lib.mkForce 9987;
    ids.gids.teamspeak = lib.mkForce 9987;

    # Required, not cosmetic: `users-groups.nix:1167` treats a user as a system
    # user only when `isSystemUser` is true OR the uid is below 1000. 9987 is in
    # the normal-user range, so without this the assertion
    # "Exactly one of … isSystemUser and … isNormalUser must be set" fails.
    users.users.teamspeak.isSystemUser = true;

    services.teamspeak3 = {
      enable = true;
      inherit (cfg) dataDir;

      # Ports are modules.firewall's business on this host. The upstream option
      # would open them a second way (and a UDP 9987-9997 range), so two owners
      # of the same list drift apart.
      openFirewall = false;
    };

    # The module that owns the state declares its own backup path. This is
    # appended to whatever the host names, and the list type concatenates.
    modules.backup.paths = lib.mkAfter [ cfg.dataDir ];
  };
}
