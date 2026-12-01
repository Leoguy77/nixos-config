# Meshview: real-time Meshtastic packet viewer.
#
# The dashboard itself is the upstream image (not packaged in nixpkgs) talking
# to mqtt.meshhessen.de and writing every packet into one sqlite file. There is
# no database server and no state beyond that file, so the whole service is the
# container plus a bind mount.
{
  config,
  lib,
  ...
}:

let
  cfg = config.modules.meshview;

  # Digest, not `:latest`. Upstream pushes a moving tag, and a silent upstream
  # change would rewrite how packets are stored while the 1.2 GB database on
  # disk is the only copy of the data. Bump this deliberately, after checking
  # the upstream release notes for schema changes.
  image = "ghcr.io/pablorevilla-meshtastic/meshview@sha256:b68bb55dc2d7960915ce62b5e3d1e27adc329eaaa3844c0561d002d390b53502";

  # nginx fronts this at meshview.lsinfra.de -> 127.0.0.1:8081 (see
  # hosts/asuna/nginx.nix, which holds the other half of this contract).
  hostPort = 8081;
  containerPort = 8081;
in
{
  options.modules.meshview = {
    enable = lib.mkEnableOption "meshview Meshtastic packet viewer";

    dataDir = lib.mkOption {
      type = lib.types.path;
      default = "/var/lib/meshview";
      description = ''
        Root for the database, logs and the config.ini. The three bind mounts
        below are all subdirectories of this path.
      '';
    };

    config = lib.mkOption {
      type = lib.types.nullOr lib.types.lines;
      default = null;
      description = ''
        Contents of config.ini, which holds the MQTT broker password and the
        site settings. `null` means "expect the file to already be there" —
        correct on a host restored from backup, wrong on a fresh install, where
        the container dies with `Config file '/etc/meshview/config.ini' not
        found` (measured in the VM).

        Set this from a sops secret on a new host and the file is written with
        the right owner and mode before the container starts.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    # oci-containers defaults to podman, which is what we want: no daemon, no
    # docker group, rootless by default. Deliberately NOT setting the backend
    # here — that belongs to the host, one decision for every container.

    # The container runs as uid 10001 and writes packets.db plus its -shm/-wal
    # siblings, so the data tree has to be owned by that uid before first
    # start. systemd-tmpfiles creates it with the right owner on every boot,
    # which also covers the case where the directory was restored from a backup
    # and came back as root.
    systemd.tmpfiles.rules = [
      "d ${cfg.dataDir}/config 0750 10001 10001 -"
      "d ${cfg.dataDir}/data 0750 10001 10001 -"
      "d ${cfg.dataDir}/logs 0750 10001 10001 -"
      "d ${cfg.dataDir}/backups 0750 10001 10001 -"
    ]
    # The container binds this directory, so a missing file is not a missing
    # mount — it is an application crash two seconds into startup. Optional
    # because a restored host already has the file and would otherwise get it
    # overwritten on every boot.
    ++ lib.optional (cfg.config != null) "f ${cfg.dataDir}/config/config.ini 0640 10001 10001 -";

    # Written by tmpfiles' `f` rule above only when cfg.config is set; the
    # content comes from here because tmpfiles cannot expand a multi-line value.
    systemd.services.podman-meshview.preStart = lib.mkIf (cfg.config != null) ''
      printf '%s\n' ${lib.escapeShellArg cfg.config} > ${cfg.dataDir}/config/config.ini
      chown 10001:10001 ${cfg.dataDir}/config/config.ini
      chmod 0640 ${cfg.dataDir}/config/config.ini
    '';

    virtualisation.oci-containers.containers.meshview = {
      inherit image;

      # `--config /etc/meshview/config.ini` and mvrun.py are the upstream
      # entrypoint's own defaults, but they are spelled out because the config
      # path is a bind mount and a silent default change would boot the service
      # against the sample config instead of the real one.
      cmd = [
        "--pid_dir"
        "/tmp"
        "--py_exec"
        "/opt/venv/bin/python"
        "--config"
        "/etc/meshview/config.ini"
      ];

      ports = [ "127.0.0.1:${toString hostPort}:${toString containerPort}" ];

      volumes = [
        "${cfg.dataDir}/config:/etc/meshview:rw"
        "${cfg.dataDir}/data:/var/lib/meshview:rw"
        "${cfg.dataDir}/logs:/var/log/meshview:rw"
        "${cfg.dataDir}/backups:/var/lib/meshview/backups:rw"
      ];

      # The old container ran as `app` (uid 10001 inside the image). Keeping the
      # numeric uid means a restored database is still owned by the process that
      # opens it; a name would depend on the image's /etc/passwd staying stable.
      user = "10001:10001";

      environment.TZ = config.time.timeZone or "Europe/Berlin";

      # nginx is up before the container has bound its port, and a request in
      # that window is a 502. Not `always`: the container is expected to fail
      # loudly (bad config, missing mount) rather than spin.
      autoStart = true;
    };
  };
}
