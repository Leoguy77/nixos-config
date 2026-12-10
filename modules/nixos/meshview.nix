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

  # Every NON-SECRET setting of config.ini, transcribed from the file the old
  # host ran (6333 bytes, six sections). Defaults are the upstream values, so a
  # host only states what it changes.
  #
  # This is the whole reason the file is generated rather than restored: a
  # config that lives in the repository can be read, diffed and reviewed, and a
  # fresh install gets a working service without anyone copying a file off a
  # dying disk.
  siteOptions = {
    server = {
      bind = lib.mkOption {
        type = lib.types.str;
        default = "*";
        description = "Address the web server binds to.";
      };
      port = lib.mkOption {
        type = lib.types.port;
        default = containerPort;
        description = "Port the web server listens on inside the container.";
      };
    };

    site = {
      domain = lib.mkOption {
        type = lib.types.str;
        default = "meshview.lsinfra.de";
        description = "Public domain, used for absolute links.";
      };
      title = lib.mkOption {
        type = lib.types.str;
        default = "Meshview";
        description = "Title shown in the browser tab and page header.";
      };
      message = lib.mkOption {
        type = lib.types.str;
        default = "";
        description = "One-line message shown on the homepage.";
      };
      starting = lib.mkOption {
        type = lib.types.str;
        default = "/";
        description = "Page the index route redirects to.";
      };
      netTag = lib.mkOption {
        type = lib.types.str;
        default = "";
        description = "Hashtag the weekly-net page filters on.";
      };
      weeklyNetMessage = lib.mkOption {
        type = lib.types.str;
        default = "";
        description = "Text shown on the weekly-net page.";
      };
      # Feature switches. Upstream wants the literal strings True/False, not
      # booleans, so they stay bools here and are rendered below.
      features = lib.mkOption {
        type = lib.types.attrsOf lib.types.bool;
        default = {
          nodes = true;
          conversations = true;
          everything = true;
          graphs = true;
          stats = true;
          net = true;
          map = true;
          top = true;
        };
        description = "Which views the site offers.";
      };
      mapTopLeftLat = lib.mkOption {
        type = lib.types.float;
        default = 55.0;
        description = "Latitude of the map's top-left corner.";
      };
      mapTopLeftLon = lib.mkOption {
        type = lib.types.float;
        default = -3.0;
        description = "Longitude of the map's top-left corner.";
      };
      mapBottomRightLat = lib.mkOption {
        type = lib.types.float;
        default = 45.0;
        description = "Latitude of the map's bottom-right corner.";
      };
      mapBottomRightLon = lib.mkOption {
        type = lib.types.float;
        default = 16.0;
        description = "Longitude of the map's bottom-right corner.";
      };
      mapInterval = lib.mkOption {
        type = lib.types.int;
        default = 3;
        description = "Seconds between map refreshes. Zero or negative disables.";
      };
      firehoseInterval = lib.mkOption {
        type = lib.types.int;
        default = 3;
        description = "Seconds between firehose refreshes.";
      };
    };

    mqtt = {
      server = lib.mkOption {
        type = lib.types.str;
        default = "mqtt.meshhessen.de";
        description = "MQTT broker hostname.";
      };
      port = lib.mkOption {
        type = lib.types.port;
        default = 1883;
        description = "MQTT broker port. 1883 is plaintext.";
      };
      topics = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ "msh/EU_868/#" ];
        description = "Topics to subscribe to.";
      };
      username = lib.mkOption {
        type = lib.types.str;
        default = "";
        description = ''
          Broker username. Not a secret in practice (it appears in the broker's
          logs), so it lives here next to the hostname, and only the password is
          encrypted.
        '';
      };
      skipNodeIds = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ ];
        description = "Node IDs to ignore entirely.";
      };
      secondaryKeys = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ ];
        description = ''
          Additional AES keys for channels the primary key cannot read. These
          are shared channel keys published in the mesh, not credentials of
          ours, so they are ordinary config.
        '';
      };
    };

    cleanup = {
      enabled = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Delete old packets on a timer.";
      };
      daysToKeep = lib.mkOption {
        type = lib.types.int;
        default = 56;
        description = "Age at which a packet is deleted.";
      };
      hour = lib.mkOption {
        type = lib.types.int;
        default = 2;
        description = "Hour the cleanup runs.";
      };
      minute = lib.mkOption {
        type = lib.types.int;
        default = 0;
        description = "Minute the cleanup runs.";
      };
      vacuum = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "VACUUM after cleanup. Slow, and needs double the space.";
      };
      backupEnabled = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = ''
          meshview's own sqlite backup, independent of the restic snapshot.
          Off because restic already captures the database through its sqlite
          backup API, and two mechanisms writing the same file is one too many.
        '';
      };
      backupDir = lib.mkOption {
        type = lib.types.str;
        default = "./backups";
        description = "Where meshview writes its own backups, if enabled.";
      };
    };

    logging = {
      accessLog = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "HTTP access log. Off: one line per request fills the disk.";
      };
      dbCleanupLogfile = lib.mkOption {
        type = lib.types.str;
        default = "dbcleanup.log";
        description = "Cleanup log file name, relative to the log directory.";
      };
    };
  };

  # Renders a number without trailing zeros: `55` rather than `55.000000`.
  # The app parses either, but the config is meant to be human-readable and
  # diffable against what the old host ran, and 55.000000 is noise.
  num =
    n: if builtins.isInt n || n == builtins.floor n then toString (builtins.floor n) else toString n;

  # Renders the settings above into the ini format upstream expects.
  #
  # Values are written verbatim: upstream parses booleans as the literal strings
  # `True`/`False`, and lists as a Python-style list inside a string, so a
  # "nicer" rendering would produce a config the app cannot read.
  #
  # On the list values: the inner quotes are part of the string, so upstream
  # sees `["msh/EU_868/#"]`. Rendering with `builtins.toJSON` after quoting each
  # element produced `["\"msh/...#\""]` — a topic wrapped in literal quotes
  # that matches nothing — which is why the brackets are assembled by hand.
  #
  # Comments here must stay OUT of the string: anything inside `''…''` is
  # written to the generated file verbatim, and Nix-side rationale in the
  # host's config.ini is noise for whoever reads it on the box.
  configFile = ''
    [server]
    bind = ${cfg.settings.server.bind}
    port = ${toString cfg.settings.server.port}
    tls_cert =
    acme_challenge =

    [site]
    domain = ${cfg.settings.site.domain}
    title = ${cfg.settings.site.title}
    message = ${cfg.settings.site.message}
    starting = ${cfg.settings.site.starting}
    ${
      lib.concatStrings (
        lib.mapAttrsToList (
          name: on: "${name} = ${if on then "True" else "False"}\n"
        ) cfg.settings.site.features
      )
    }map_top_left_lat = ${num cfg.settings.site.mapTopLeftLat}
    map_top_left_lon = ${num cfg.settings.site.mapTopLeftLon}
    map_bottom_right_lat = ${num cfg.settings.site.mapBottomRightLat}
    map_bottom_right_lon = ${num cfg.settings.site.mapBottomRightLon}
    map_interval = ${toString cfg.settings.site.mapInterval}
    firehose_interval = ${toString cfg.settings.site.firehoseInterval}
    weekly_net_message = ${cfg.settings.site.weeklyNetMessage}
    net_tag = ${cfg.settings.site.netTag}

    [mqtt]
    server = ${cfg.settings.mqtt.server}
    topics = [${lib.concatMapStringsSep "," (t: ''"${t}"'') cfg.settings.mqtt.topics}]
    port = ${toString cfg.settings.mqtt.port}
    username = ${cfg.settings.mqtt.username}
    password = %MQTT_PASSWORD%
    skip_node_ids = ${lib.concatStringsSep "," cfg.settings.mqtt.skipNodeIds}
    secondary_keys = [${lib.concatMapStringsSep "," (k: ''"${k}"'') cfg.settings.mqtt.secondaryKeys}]

    [database]
    connection_string = sqlite+aiosqlite:////var/lib/meshview/packets.db

    [cleanup]
    enabled = ${if cfg.settings.cleanup.enabled then "True" else "False"}
    days_to_keep = ${toString cfg.settings.cleanup.daysToKeep}
    hour = ${toString cfg.settings.cleanup.hour}
    minute = ${toString cfg.settings.cleanup.minute}
    vacuum = ${if cfg.settings.cleanup.vacuum then "True" else "False"}
    backup_enabled = ${if cfg.settings.cleanup.backupEnabled then "True" else "False"}
    backup_dir = ${cfg.settings.cleanup.backupDir}
    backup_hour = ${toString cfg.settings.cleanup.hour}
    backup_minute = ${toString cfg.settings.cleanup.minute}

    [logging]
    access_log = ${if cfg.settings.logging.accessLog then "True" else "False"}
    db_cleanup_logfile = ${cfg.settings.logging.dbCleanupLogfile}
  '';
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

    settings = lib.mkOption {
      type = lib.types.submodule { options = siteOptions; };
      default = { };
      description = ''
        Everything in config.ini that is not a credential, as Nix options.

        The file itself is generated, because the alternative — copying one in
        from the old host's backup — is the thing this option exists to avoid:
        a replaced host would carry a config nobody can read or diff, and a
        fresh install would have none at all.

        The MQTT password is deliberately NOT here. Options land in
        /nix/store, which is world-readable, so a password written as an option
        would be readable by every process on the machine. It comes from a sops
        secret that the module pastes into the generated file instead.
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
    ];

    # The module that owns the state declares its own backup path; the host's
    # list and this one concatenate. packets.db is the only copy of the mesh
    # archive, and its 1 GB WAL is checkpointed by the script's sqlite dump.
    modules.backup.paths = lib.mkAfter [ cfg.dataDir ];

    # The MQTT password, injected at activation time rather than at build time.
    #
    # sops.templates writes a file whose content is rendered when the secrets
    # are decrypted, so the password never enters /nix/store. The rest of
    # config.ini is NOT templated: it holds nothing secret, and keeping it in a
    # Nix string means `nix eval` can show exactly what the service will read.
    #
    # Gated on the secret store actually being on. A host with sops disabled
    # (the VM) has no placeholder to read and no activation service to write the
    # template, so declaring one there fails evaluation — measured, not assumed.
    sops.templates = lib.mkIf config.modules.sops.enable {
      "meshview-config.ini" = {
        content =
          lib.replaceStrings
            [ "%MQTT_PASSWORD%" ]
            [
              config.sops.placeholder.meshview_mqtt_password
            ]
            configFile;
        path = "${cfg.dataDir}/config/config.ini";
        # The container's uid, set here rather than by a post-hoc chown so the
        # file is never briefly readable by anyone else.
        owner = "10001";
        group = "10001";
        mode = "0640";
      };
    };

    # Declared unconditionally: sops-nix only starts its activation service when
    # the secret set is non-empty, and meshview is the only consumer on this
    # host, so declaring it here cannot wake a dormant secret store elsewhere.
    sops.secrets = lib.mkIf config.modules.sops.enable {
      meshview_mqtt_password = { };
    };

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

    # `dependsOn` on the container cannot express this: the module resolves it
    # through `cfg.containers`, so only other containers are accepted, and a
    # bare "sops-install-secrets.service" fails with a missing-attribute error.
    #
    # The ordering still matters. The generated config.ini is written by the sops
    # activation service, so without it the unit starts against a missing file
    # on first boot and against the PREVIOUS file on every rebuild — the second
    # being the dangerous one, because the container would come up happily on
    # stale settings. `wants` (not `requires`) keeps a meshview failure from
    # taking the secret store down with it, and sops already orders itself before
    # network-online, which is what the container unit waits for.
    #
    # Both statements are merged into one attribute set: two separate
    # `systemd.services.podman-meshview = ...` definitions conflict outright
    # (`already defined at …`), even when one of them is gated on mkIf.
    systemd.services.podman-meshview = {
      after = lib.mkIf config.modules.sops.enable [ "sops-install-secrets.service" ];
      wants = lib.mkIf config.modules.sops.enable [ "sops-install-secrets.service" ];

      # Without sops there is no template writer, so the file is written
      # directly. This is the VM path: same content, same rendering, just a
      # throwaway password. It exists so the config-generation code is exercised
      # in tests rather than only on the one machine where it matters.
      #
      # The placeholder MUST be substituted here, not left literal. Python's
      # configparser reads `%` as an interpolation marker, so a file containing
      # `%MQTT_PASSWORD%` raises InterpolationSyntaxError while PARSING and the
      # container dies before it ever tries to log in (measured in the VM).
      preStart = lib.mkIf (!config.modules.sops.enable) ''
        printf '%s\n' ${
          lib.escapeShellArg (lib.replaceStrings [ "%MQTT_PASSWORD%" ] [ "vm-test-password" ] configFile)
        } > ${cfg.dataDir}/config/config.ini
        chown 10001:10001 ${cfg.dataDir}/config/config.ini
        chmod 0640 ${cfg.dataDir}/config/config.ini
      '';
    };
  };
}
