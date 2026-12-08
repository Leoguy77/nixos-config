# JTS3ServerMod, a TeamSpeak 3 bot.
#
# The bot is java, so it is packaged in pkgs/jts3servermod rather than fetched as
# a container. What a module has to add is the parts java does not do for
# itself: a working directory, a user, a systemd unit, and a backup path.
#
# The config is NOT modelled as options. It is 148 KB across 13 files — 90
# channel IDs in one away list, group IDs, per-function message files — and the
# bot rewrites its own `.cfg.lock`. That is restored state, like a world file,
# so the package ships stock copies only to seed an empty data dir.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.modules.jts3servermod;
in
{
  options.modules.jts3servermod = {
    enable = lib.mkEnableOption "JTS3ServerMod TeamSpeak 3 bot";

    dataDir = lib.mkOption {
      type = lib.types.path;
      default = "/var/lib/jts3servermod";
      description = ''
        Working directory: `config/`, `log/` and the per-instance logs and CSV
        files all live here, because the bot resolves `%apphome%` in its own
        config to the working directory.
      '';
    };

    user = lib.mkOption {
      type = lib.types.str;
      default = "jts3servermod";
      description = "Unprivileged account the bot runs as.";
    };
  };

  config = lib.mkIf cfg.enable {
    users.users.${cfg.user} = {
      isSystemUser = true;
      group = cfg.user;
      home = cfg.dataDir;
      description = "JTS3ServerMod TeamSpeak 3 bot";
    };
    users.groups.${cfg.user} = { };

    # Stock config and plugins are copied in only when absent, so a restored
    # tree always wins over the package's copies. Not tmpfiles' `C`/`C+`: those
    # preserve the store's 0444, and the bot rewrites its own config and writes
    # a `.cfg.lock` next to it — a read-only tree fails on first start.
    systemd.tmpfiles.rules = [
      "d ${cfg.dataDir} 0750 ${cfg.user} ${cfg.user} -"
      "d ${cfg.dataDir}/log 0750 ${cfg.user} ${cfg.user} -"
      # Upper-case Z: recursive. A restore comes back root-owned (restic runs as
      # root and carries numeric ids), and the bot writes its config and lock
      # files as its own user. Mode is "-" on purpose: the recursive form would
      # otherwise stamp 0750 onto the .cfg files too and make them executable.
      # Runs at boot, so a restore wants `systemd-tmpfiles --create` before the
      # unit is started.
      "Z ${cfg.dataDir} - ${cfg.user} ${cfg.user} -"
    ];

    systemd.services.jts3servermod = {
      description = "JTS3ServerMod TeamSpeak 3 bot";
      wantedBy = [ "multi-user.target" ];

      # The bot retries its own TS3 connection forever, so a restart here is
      # only for a crash or an upgrade — never a fight with the voice server.
      after = [ "network-online.target" ];
      wants = [ "network-online.target" ];

      serviceConfig = {
        Type = "simple";
        User = cfg.user;
        Group = cfg.user;
        # Seed an empty data dir. `--no-preserve=mode` is the point: the store
        # copy is 0444 and the bot has to rewrite its config.
        ExecStartPre = pkgs.writeShellScript "jts3servermod-seed" ''
          set -eu
          for tree in config plugins; do
            if [ ! -e "${cfg.dataDir}/$tree" ]; then
              cp -r --no-preserve=mode "${pkgs.jts3servermod}/share/jts3servermod/$tree" \
                "${cfg.dataDir}/$tree"
              chmod -R u+w "${cfg.dataDir}/$tree"
            fi
          done
        '';
        # `%apphome%` — the built-in placeholder for the bot's own paths — is
        # the working directory, verified by running it: with cwd=/tmp/x it
        # looked for /tmp/x/config/JTS3ServerMod_InstanceManager.cfg.
        WorkingDirectory = cfg.dataDir;
        ExecStart = "${pkgs.jts3servermod}/bin/jts3servermod -log log/JTS3ServerMod_InstanceManager.log";
        Restart = "on-failure";
        RestartSec = 15;

        # The bot only talks to the TS3 query port on localhost and writes under
        # its own data dir.
        NoNewPrivileges = true;
        PrivateTmp = true;
        ProtectSystem = "strict";
        ProtectHome = true;
        ReadWritePaths = [ cfg.dataDir ];
      };
    };

    # Same contract as every other service module: whoever owns the state
    # declares where it is. The live config and the instance log/CSV files are
    # the whole state of this bot.
    modules.backup.paths = lib.mkAfter [ cfg.dataDir ];
  };
}
