# Pelican panel + wings on podman.
#
# Both are upstream nixpkgs modules (`services.pelican-panel`,
# `services.pelican-wings`), not containers. That matters here:
#   * `services.pelican-wings.containerBackend = "podman"` is a first-class
#     option. It enables `virtualisation.podman.dockerSocket.enable`, which puts
#     a Docker-compatible socket at /run/docker.sock, and makes wings depend on
#     `podman.socket` instead of `docker.service`. Wings speaks the Docker API
#     and honours DOCKER_HOST, so no docker daemon is needed anywhere.
#   * The game servers wings spawns are containers on podman, exactly as they
#     were containers on docker. Nothing about that changes.
#
# Upstream marks the podman path experimental ("not recommended for
# production"). The fallback is a one-line change to `containerBackend = "docker"`
# plus moving modules/meshview.nix to the docker backend.
#
# Data layout, read off the old box:
#   /var/lib/pelican        wings: game-server volumes, wings.db, states.json
#   /var/lib/pelican-panel  panel: sqlite DB, storage/, plugins/, .env
# The two directories are SEPARATE on purpose: both modules default to
# /var/lib/pelican, and the panel would otherwise be dropped into the middle of
# 4.4 GB of game-server data.
{ config, lib, ... }:
let
  cfg = config.modules.pelican;

  # Secrets arrive as files written by sops at activation time. With sops off
  # (the VM) there is no template to point at and no key to hand the panel, so
  # both fall back to /dev/null — the units still start and the VM still tests
  # the wiring, it just cannot decrypt anything.
  sopsOn = config.modules.sops.enable;
in
{
  options.modules.pelican = {
    enable = lib.mkEnableOption "Pelican panel and wings";

    panelStateDir = lib.mkOption {
      type = lib.types.path;
      default = "/var/lib/pelican-panel";
      description = "Panel state: sqlite database, storage, plugins, generated .env.";
    };

    wingsDataDir = lib.mkOption {
      type = lib.types.path;
      default = "/var/lib/pelican";
      description = "Wings state: game-server volumes, wings.db, states.json.";
    };

    wingsApiPort = lib.mkOption {
      type = lib.types.port;
      default = 8082;
      description = "Port wings listens on. nginx proxies wing.lsinfra.de here.";
    };

    wingsUuid = lib.mkOption {
      type = lib.types.str;
      description = ''
        This node's UUID, as the panel knows it. Not a secret, but not
        regenerable either: the panel matches the node by it, and the restored
        daemon_config and server records reference it.
      '';
    };

    domain = lib.mkOption {
      type = lib.types.str;
      default = "pelican.lsinfra.de";
      description = "Hostname the panel is served on.";
    };

    wingsDomain = lib.mkOption {
      type = lib.types.str;
      default = "wing.lsinfra.de";
      description = "Hostname wings is reachable on. Also the panel's node fqdn.";
    };
  };

  config = lib.mkIf cfg.enable {
    # ── Secrets ────────────────────────────────────────────────────────────
    # Four values, and one of them is not optional: APP_KEY decrypts every
    # encrypted column in the panel database. A freshly generated key leaves the
    # existing rows unreadable, so it must be restored, not regenerated.
    sops.secrets = lib.mkIf sopsOn {
      pelican_app_key = { };
      pelican_curseforge_api_key = { };
      pelican_wings_token = { };
      pelican_wings_token_id = { };
    };

    # The panel reads a .env; the module merges this over its own generated one
    # with these values winning, so APP_KEY here is the one that is used.
    sops.templates = lib.mkIf sopsOn {
      "pelican-panel.env".content = ''
        APP_KEY=${config.sops.placeholder.pelican_app_key}
        MODPACK_MANAGER_CURSEFORGE_API_KEY=${config.sops.placeholder.pelican_curseforge_api_key}
      '';
      "pelican-wings.yml".content = ''
        token: ${config.sops.placeholder.pelican_wings_token}
        token_id: ${config.sops.placeholder.pelican_wings_token_id}
      '';
    };

    services.pelican-panel = {
      enable = true;
      # The module asserts this is a URL, not a bare hostname.
      domain = "https://${cfg.domain}";
      # nginx owns :80/:443 on this host; the panel listens on nothing.
      webserver = "none";
      stateDir = cfg.panelStateDir;
      port = 8080;
      openFirewall = false;

      # The live panel is sqlite, so no database server is started.
      # `createLocally = false` stops the module pulling in mariadb, which is its
      # default and would be a second, empty database.
      database.createLocally = false;

      environment = {
        APP_NAME = "Pelican";
        APP_URL = "https://${cfg.domain}";
        APP_INSTALLED = true;
        APP_ENV = "production";
        APP_DEBUG = false;

        DB_CONNECTION = "sqlite";
        # Absolute, because the panel resolves a relative name under its own
        # webroot and the restore puts the file in the state dir.
        DB_DATABASE = "${cfg.panelStateDir}/database/database.sqlite";

        # The live panel uses the file/database drivers, not redis. Reproduce
        # them: switching a panel mid-migration to redis changes where queued
        # jobs and sessions live, and the queued rows in sqlite would be lost.
        CACHE_STORE = "file";
        QUEUE_CONNECTION = "database";
        SESSION_DRIVER = "file";

        MODPACK_MANAGER_EGG_TAGS = "minecraft";
        MODPACK_MANAGER_STORE_METADATA = "false";
        MODPACK_MANAGER_NAV_SORT = "50";
        MODPACK_MANAGER_REMOTE_DOWNLOAD_CONCURRENCY = "3";
      };

      secretEnvironmentFile =
        if sopsOn then config.sops.templates."pelican-panel.env".path else "/dev/null";
    };

    # webserver = "none" means the module leaves the fpm socket owned by
    # root:root — it only chowns it for caddy. nginx (uid 60) then gets EPERM
    # on connect() and every page is 502. Grant nginx the socket.
    services.phpfpm.pools.pelican.settings = {
      "listen.owner" = config.services.nginx.user;
      "listen.group" = config.services.nginx.group;
    };

    services.pelican-wings = {
      enable = true;
      domain = cfg.wingsDomain;
      apiPort = cfg.wingsApiPort;
      # The whole reason this host does not need docker. See the header.
      containerBackend = "podman";
      # nginx reaches wings on loopback; no need to open the port publicly.
      openFirewall = false;

      secretConfigurationFile =
        if sopsOn then config.sops.templates."pelican-wings.yml".path else "/dev/null";

      # Everything below is non-secret and matches the old config.yml. It is
      # written to a store file at eval time, so `nix eval` can show exactly
      # what wings will read.
      configuration = {
        uuid = cfg.wingsUuid;
        remote = "https://${cfg.domain}";
        data = cfg.wingsDataDir;

        # The bridge wings puts game servers on. The subnet is fixed because
        # the restored server records reference it, and the interface address
        # is the gateway every game container already uses.
        docker = {
          network = {
            name = "pelican_nw";
            interface = "172.31.0.1";
            dns = [
              "1.1.1.1"
              "1.0.0.1"
            ];
            driver = "bridge";
            ispn = false;
            is_internal = false;
            enable_icc = true;
            network_mtu = 1500;
            interfaces = {
              v4 = {
                subnet = "172.31.0.0/16";
                gateway = "172.31.0.1";
              };
              v6 = {
                subnet = "fdba:17c8:6c94::/64";
                gateway = "fdba:17c8:6c94::1011";
              };
            };
          };
          domainname = "";
          registries = { };
          tmpfs_size = 100;
          container_pid_limit = 512;
        };
      };
    };

    # The panel data came back from the backup owned by uid 82 (www-data in the
    # docker image), and a restore carries numeric owners with it. The module
    # creates `pelican` with no fixed uid, so pin it to 82 and the restore needs
    # no chown. Wings is unaffected: it runs as root, so the uid 988 game-server
    # volumes keep working. 82 is unused by every other account on this host.
    users.users.pelican.uid = lib.mkDefault 82;
    users.groups.pelican.gid = lib.mkDefault 82;

    systemd.tmpfiles.rules = [
      "d ${cfg.wingsDataDir} 0755 root root -"
      "d ${cfg.panelStateDir} 0755 pelican pelican -"
      "d ${cfg.panelStateDir}/database 0750 pelican pelican -"

      # The module creates storage/{app,framework,logs}/* with `d` entries for
      # the LEAVES only. tmpfiles then has to invent the parents — and it makes
      # them root-owned. The next line sees a root-owned dir inside
      # pelican-owned state and refuses: "Detected unsafe path transition …
      # during canonicalization", so cache/views/sessions are never created and
      # `pelican-setup` dies with "Please provide a valid cache path" (measured
      # on a fresh VM disk). Declaring the parents here fixes the order: this
      # file is 00-nixos.conf, which tmpfiles reads before the module's
      # 10-pelican-panel.conf.
      #
      # Harmless on a restored host where the tree already exists; required on
      # a fresh one.
      "d ${cfg.panelStateDir}/storage 0755 pelican pelican -"
      "d ${cfg.panelStateDir}/storage/app 0755 pelican pelican -"
      "d ${cfg.panelStateDir}/storage/framework 0755 pelican pelican -"
      "d ${cfg.panelStateDir}/storage/logs 0755 pelican pelican -"
    ];

    # Both trees are live state: panelStateDir holds the sqlite database and the
    # generated .env (with APP_KEY), wingsDataDir holds the game-server volumes
    # and wings.db. The module that owns them declares them, so a host cannot
    # enable pelican and forget to back it up.
    modules.backup.paths = lib.mkAfter [
      cfg.panelStateDir
      cfg.wingsDataDir
    ];
  };
}
