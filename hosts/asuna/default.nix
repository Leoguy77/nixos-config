# netcup RS 2000 G11 SE — asuna (formerly "host1")
#
# Modeled on hosts/mail/default.nix because it is the other netcup VPS running
# the same server profile. See ./README.md for what is still missing before this
# can build, and ./migration/README.md for the inventory being carried over.
#
# Differs from mail in three ways: UEFI instead of BIOS at install time, the
# disk layout has no second ESP-only partition (see
# profiles/disk/luks-btrfs-server.nix), and this host PUBLISHES nothing — it
# declares records and mail pushes them, because modules.dns.push talks to one
# zone per host.
{
  config,
  lib,
  inputs,
  mylib,
  myvars,
  ...
}:

let
  # Confirmed on the box while it still ran Debian (`ip a`, `ip route`):
  #   eth0  inet 89.58.29.141/22
  #         inet6 2a03:4000:63:4fc:3841:c1ff:fe0c:aeca/64
  #         link/ether 3a:41:c1:0c:ae:ca   (altnames enp0s3/ens3)
  #   disk  /dev/vda (virtio)
  #
  # The address itself is secret-backed: `host1_ipv4` in sops, injected at DNS
  # push time on mail. hosts/asuna/dns.nix uses those variables, so the literal
  # does not need to appear here — but systemd-networkd does need it at build
  # time, and there is no sops decryption in the initrd. Same tradeoff mail takes:
  # state the literal, keep the DNS record secret-backed.
  ipv4 = "89.58.29.141";
  ipv4Prefix = 22;
  # Provider default route is `default via 89.58.28.1 dev eth0 onlink`. Note the
  # /22 base is 89.58.28.0, not 89.58.29.0 — the gateway is outside this host's
  # /24 but inside the /22, and it is `onlink`.
  ipv4Gateway = "89.58.28.1";

  # EUI-64 address derived from the NIC MAC, so it stays stable across installs.
  ipv6 = "2a03:4000:63:4fc:3841:c1ff:fe0c:aeca";
  ipv6Prefix = 64;
  ipv6Gateway = "fe80::1";

  # One definition, reused for stage 2 and for the initrd (the initrd needs it
  # to bring the network up before the encrypted root is unlocked).
  #
  # Matching on link type instead of a name: the NIC answers to eth0, enp0s3
  # and ens3 depending on what udev decides. `Kind = "!veth"` is not decoration:
  # podman's veth is also type `ether`, and without the exclusion networkd
  # captures it, applies this WAN config, and the link never gets enslaved to
  # podman0 — which then sits at NO-CARRIER and every published container port
  # is unreachable. Measured in the VM: `networkctl status veth0` showed
  # `Network File: /etc/systemd/network/10-wan.network`.
  wan = {
    matchConfig = {
      Type = "ether";
      Kind = "!veth";
    };
    address = [
      "${ipv4}/${toString ipv4Prefix}"
      "${ipv6}/${toString ipv6Prefix}"
    ];
    routes = [
      {
        Destination = "0.0.0.0/0";
        Gateway = ipv4Gateway;
        # The provider's own route carries `onlink`, because the gateway is not
        # covered by the interface's prefix route.
        GatewayOnLink = true;
      }
      {
        Destination = "::/0";
        Gateway = ipv6Gateway;
        GatewayOnLink = true;
      }
    ];
    networkConfig = {
      DHCP = "no";
      IPv6AcceptRA = false;
      IPv6LinkLocalAddressGenerationMode = "eui64";
    };
  };
in

{
  imports = mylib.scanPaths ../../modules/nixos ++ [
    # The disk layout is part of the system closure: nixos-anywhere partitions
    # with it, and `disko.devices.disk.main.device` is what
    # `--disk main /dev/vda` overrides at install time.
    inputs.disko.nixosModules.disko
    ../../profiles/disk/luks-btrfs-server.nix
    ./hardware-configuration.nix
    # The lsinfra.de zone. Declared here, pushed from hosts/mail — this host
    # does not run modules.dns.push, so it never talks to Cloudflare.
    ./dns.nix
    # Reverse proxy. Replaces traefik + docker labels; see the header there.
    ./nginx.nix
    # Pelican panel + wings on podman. Upstream services, not containers.
    ./pelican.nix
    # Server role: composes the narrow server modules (remote LUKS unlock,
    # key-only SSH, zram, fail2ban) into a baseline.
    ../../profiles/server.nix
  ];

  # ── Server baseline (no desktop) ─────────────────────────────────────────
  modules.accounts.adminKeys = [
    # One line covers every Token2 token: the OpenPGP auth subkey. Plus the
    # legacy 1Password key as a fallback for a machine with no card reader.
    myvars.ssh.key
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFZ0JSHtQqJfwycHbi+qUTFO1CfmP5tiFIEWMeOpEP8l Github"
  ];

  # ── Local packages ────────────────
  # This repo's own packages (overlays/default.nix): jts3servermod has no
  # nixpkgs entry, so no module could reach it otherwise. NixOS applies these
  # AFTER the overlays baked into `nixpkgs.pkgs`, which profiles/server.nix
  # sets — so the server profile keeps nixpkgs-small and still gets them.
  nixpkgs.overlays = import ../../overlays;

  # ── Identity ─────────────────────────────────────────────────────────────
  networking = {
    hostName = "asuna";
    domain = "lsinfra.de";
    nameservers = [
      "9.9.9.9"
      "149.112.112.112"
      "2620:fe::fe"
    ];
  };

  systemd.network.networks."10-wan" = wan;
  boot.initrd.systemd.network.networks."10-wan" = wan;

  # ── Hardware ─────────────────────────────────────────────────────────────
  # KVM guest: nothing to import, no microcode/firmware blobs of our own.
  hardware.enableRedistributableFirmware = lib.mkDefault false;

  # ── Firewall ─────────────────────────────────────────────────────────────
  # profiles/server.nix already opens 22/80/443. Assigning here MERGES with
  # that — the effective set is the union. Restating 22/80/443 keeps the answer
  # readable in one place.
  #
  # Ports read off the live box (`ss -tulpn`), not guessed. TCP `10011`/`10022`/
  # `30033` and UDP `9987` are TeamSpeak: without the UDP half, voice connects
  # and then carries no audio.
  #
  # Deliberately NOT opened, though they listen on the Debian box: 3000
  # (grafana), 9090 (prometheus) and 51821 (wg-easy panel) are retired, and
  # there they were reachable only because docker's own chain bypasses ufw. The
  # replacements bind to the tailnet or sit behind traefik on 443.
  modules.firewall.openPorts = [
    22 # sshd
    80 # traefik: ACME http-01 + redirect
    443 # traefik
    2022 # wings SFTP
    10011 # teamspeak serverquery
    10022 # teamspeak serverquery (ssh)
    30033 # teamspeak file transfer
  ];

  # The game-port block is a RANGE, not three entries, because the panel hands
  # out allocations from one: `Allocation::pluck("port")` returned all 35 ports
  # 25565–25599 on 89.58.29.141, of which only three are assigned to servers
  # today. Opening only the assigned three would work until the next server is
  # created in the panel, which is a failure mode nobody watches for.
  #
  # Both protocols: wings publishes TCP and UDP for every allocation, and a
  # server reachable only over TCP accepts the connection then carries no
  # traffic. Keep `to` in step with the highest allocation in the panel.
  modules.firewall.openPortRanges = [
    {
      from = 25565;
      to = 25599;
    }
  ];
  modules.firewall.openPortRangesUDP = [
    {
      from = 25565;
      to = 25599;
    }
  ];

  # TeamSpeak voice, the one UDP port outside the allocation block.
  modules.firewall.openPortsUDP = [ 9987 ];

  # ── Secrets ──────────────────────────────────────────────────────────────
  # This host consumes secrets (the restic key, the storage box password, and
  # later whatever the services need), so it MUST be a recipient in .sops.yaml.
  # Its identity is the SSH host key, which `scripts/deploy.sh` mints on the
  # control machine and enrols here automatically before the install.
  modules.sops.enable = true;

  # ── Operations ───────────────────────────────────────────────────────────
  # Hourly, for the same reason as mail: one shared flake.lock, CI refreshes it
  # on its own schedule, and GitHub's scheduler is late by hours. The run that
  # finds a new commit does the switch; the other 23 are a cheap no-op.
  # allowReboot = false: a reboot means unlocking the disk over the tailnet.
  system.autoUpgrade = {
    enable = true;
    flake = "github:Leoguy77/nixos-config#asuna";
    dates = "hourly";
    persistent = true;
    allowReboot = false;
  };

  # This box upgrades unattended, so a stale flake tarball would make it rebuild
  # the commit it already has and report success.
  nix.settings.tarball-ttl = 0;

  # ── Backups ──────────────────────────────────────────────────────────────
  # Target: Storage Box sub-account `u726083-sub3`, chrooted to its own home, so
  # it cannot read or prune kirito's or mail's snapshots and deleting it revokes
  # only this machine. `scripts/backup-asuna.sh` already writes there from the
  # Debian install; the repository below is the same one, so the snapshots taken
  # before the migration stay restorable from the new host.
  #
  # The port must live in the URL; see profiles/desktop.nix for why sftp.args
  # cannot carry it. The bracketed hostNames form is the non-standard-port
  # syntax ssh actually consults.
  #
  # `enable` stays false until two things exist that cannot be declared from
  # here:
  #   1. secrets/restic/asuna.sops.yaml, holding `restic_ssh_key` and
  #      `restic_password` for sub3. modules/nixos/sops.nix points that path at
  #      the host name, so it has to exist in git BEFORE this host can evaluate —
  #      which is why it is not enabled today.
  #   2. The `&asuna` age key in .sops.yaml. `scripts/deploy.sh` mints the host
  #      key and derives it at install time; a committed placeholder would
  #      encrypt to a key nobody holds.
  # So: enable this, add the .sops.yaml rule, and run `sops updatekeys` on the
  # restic file as part of the deploy. Until then the inventory lives in
  # scripts/backup-asuna.sh (23 paths, verified by full restore).
  #
  # Once the services exist as modules, each declares its own paths here.
  # Everything below is what the old host actually ran, transcribed from
  # /srv/meshview/config/config.ini (6333 bytes, six sections). The module's
  # defaults are the upstream ones, so only the differences appear here.
  #
  # The one thing NOT here is the MQTT password: it is a credential, and an
  # option value ends up world-readable in /nix/store. modules/nixos/meshview.nix
  # rewrites it into the generated file from sops at activation time.
  modules.meshview = {
    enable = true;
    dataDir = "/srv/meshview";

    settings = {
      site = {
        title = "Mesh Hessen";
        message = "Real time data from Hessen and beyond.";
        starting = "/chat";
        netTag = "#MeshHessen";

        # 640 bytes of German text, one paragraph. Written literally rather than
        # wrapped, because the app renders it as a single block and any newline
        # here would show up on the page.
        weeklyNetMessage = "📡 Wöchentlicher MeshHessen-Check-in. Jeden Mittwoch ab 17:00 Uhr öffnen wir das Netz für unseren regelmäßigen Check-in. Ziel ist es, kurz zu melden, dass euer Knoten noch aktiv ist und wo ihr euch gerade befindet – damit wir sehen können, wie lebendig das Mesh ist. 📝 So funktioniert's: Einfach eine kurze Nachricht im folgenden Format posten: (VOLLSTÄNDIGER NICKNAME) – (STADT) #MeshHessen ➡️ Beispiel: Lena_Wetzlar – Wetzlar #MeshHessen Das hilft uns, die Reichweite und Aktivität unseres Netzes sichtbar zu machen. Auch neue Teilnehmer:innen sind herzlich willkommen! 🏷 Hashtag für alle Beiträge: #MeshHessen";
      };

      mqtt = {
        username = "Leo77-meshview";

        # 55 shared channel keys from the old config, 52 of them distinct (three
        # appear twice upstream). These are the AES keys for the channels the
        # dashboard decodes; without them it can only see unencrypted traffic.
        # Not credentials of ours — they are published in the mesh — so they are
        # ordinary config rather than sops.
        secondaryKeys = [
          "Xs5BLzGD2i3UKGc3HDwSbA=="
          "bURIRjBmcHRFWVhTd04wZ3dvTkxkTEhZMW9BNXdoTk8="
          "s3Xfzs3qaUHGSlf3V+jqcKY0g7UPoThmskZBdKVUFSw="
          "RNwKlktSygMSLx99vNeUCW2MP+L7HOBRmNidXlv/2ds="
          "iVjqjpl2tYQ4wmWANAJRx0E6oHJgDjwd+/a8I568CP0="
          "QcjOYckAZzg/jPtoviqFbwsZM7lSZWJrgBHpCKICSzA="
          "ckxUWlZkTzJubGdzYmhaNGpGUU1abndFbXluQXR5alU="
          "H35VoN792pOZTbmRaysIrt6lypn6ntDO3Wge5x5T2Y0="
          "dhhtdTPWH7B4AyGFlgEcB/whuS25T9u9BhKtZvRlgLQ="
          "MuenchensMeshtasticChA=="
          "MuenchensMeshtasticChA=="
          "K7tje6VSDdVeNhAP1jP3x3dvNFtWO4Ce3nPsooVCDKg="
          "mWV8Vci7NpGwwIoPJsBVBtZ1XqIjZZkLYYEnfC7ODDw="
          "1PG7OiApB1nwvP+rz05pgg=="
          "+uTMEaOR7hkqaXv+DROOEd5BhvAIQY/CZ/Hr4soZcOU="
          "6K4yNU4InO4aiIDON0dS8tiyMlMayUte4jBYi8vk71I="
          "oPC5HfXobma9m1erTF2KB2DgU4GMl4f7e7EKWYv55Gw="
          "lTxwXLLdEhlMNdEBg4VRw5hSsMes0QCuzFZl37ix4ik="
          "OWfiFUeGCPZ/WsvaNxXtsMERjRC/9uZRPtKcYBZIW3A="
          "P82xFAAbk1SpFSBc1nZV8ZDFJJfQlV96U64YZgtu5rA="
          "+uTMEaOR7hkqaXv+DROOEd5BhvAIQY/CZ/Hr4soZcOU="
          "kjp6baIF6IjlCzCclbazHVMscV0J7JYHMmSY4xOlVyw="
          "J89TwXUMNj9MgwB08ekFcMKNSE4J7IS6BGVlPHCK1Qs="
          "goo2pUQftBZ4M3g4nh52d/qqozS3JpBddhaDJN5y1cs="
          "alfQFLHeJHXpWDsJWBNZygquYqvCYyFItig9lNXoAUU="
          "erUcEgWkShKbD2+7cf0+QgrQTdIr7xdW+8D9RBzoUbw="
          "07O9SaycEWZlEO9oaqaUTrchuF4llT08RzP61QFerG4="
          "rMU1Bkc1CQvbC7XfGJyEtwf2jS5LKQGi+wArjd4FWhk="
          "QPZHgTF24+KOZnyVe4aOUf5W9YO71Ts7mLEA6GvrRcg="
          "ecR1T6GlRvzU6NgYQqShlJqbQpGabOwqWlBilow320A="
          "N3kQ2+3g38NEDmmcGhkqP2qcuw1bcR96rCLndALzJVE="
          "NI/x4d5qY3rcenE/Xmnx8xyYOQcShkz/Ps4OWuN62kA="
          "gkuM4lq6JjEQL8fwz7KtdMnyReHN3S56IoSN7US45Yc="
          "KoF5OXzGiMFeRlSE4zyJfw=="
          "g9g2dAmThWocoFsk2c15rFLgeXEWiQN6Y8CUhWHBP8c="
          "HZEg+rIFI0dB4p+2/AOI+HChJxPA16L1OQE1TIHXCOQ="
          "znsDnTiJi/0hWHERB0O3rct0kY33Eky2ekg9s5SjF2A="
          "f7aZgDqroCeXJEOZYjea9PZKV2/pTS2f10DRTYhNkCg="
          "eNEBivF0EjdAm8qR+q3IsA=="
          "K1lT9II+TfhKDOjyShfFnkwr7z3a7KCWue0ysVMpFUQ="
          "XIJdHt2oah2QzCeIhAcDH38u3aJqTfoldr5HdOyGwI8="
          "nXxyBG2sOh/xbptdwDPapKSCREdUy1/go1uMcArvC6k="
          "DasPasswortHierIstNurA=="
          "ECiwyPlk2U5YI5WEaXBBQvrJsucKciJMoeVDRVwjXuk="
          "g9g2dAmThWocoFsk2c15rFLgeXEWiQN6Y8CUhWHBP8c="
          "g2ee106fBsV0BCOrt/485djFYhqt0bU6+PXcOCefoxo="
          "fvby8qh62c5vv/jo3NP7LFC3aNPVvyFqTVvdeW/eYPQ="
          "J2MXe4SCsRDt+YBnKRdjdD7p19yw9lUopXuwT9584HQ="
          "+arWZkWlqENeaskjlAi8EFjyxWcixECuNaMSrWR2KXY="
          "tWB156kebS+4cwaz5K1Y7EO8G6fbRVujXnhG8KhoUo0="
          "dkdVTmExUEp2WWZqbmNzWUxRZG9saUduUTF0UjQ0TWU="
          "U5sOsXjBmEqYegFJxAHo93Qoc+oeb7iOpRI/7nLqeCk="
          "dDVDu7dVSHKV3wqfKgp6iiet2zcH0fIZ5cki1ZOMATQ="
          "xwK/qhEqbW25+jeb1L/uZRH8Uef7KdrRRarrwlS8A0o="
          "LeLnIckl5ujUpqmFYQPpOcD/yvZruWsJWrBSwNnttqE="
        ];
      };
    };
  };

  # QEMU variant for testing this config locally: `nix run .#vm-asuna`.
  # Kept out of the host's own evaluation — vmVariant only applies on demand.
  virtualisation.vmVariant = import ./vm.nix;

  # ── Services ─────────────────────────────────────────────────────────────
  modules.pelican = {
    enable = true;
    domain = "pelican.lsinfra.de";
    wingsDomain = "wing.lsinfra.de";
    # Matches the panel's node row; the restored daemon_config and every
    # server record reference it.
    wingsUuid = "0d3f8ad0-c08b-4d87-87b7-931051a82411";
  };

  # Voice server. Its data dir is contributed to the backup list by the module
  # itself, along with meshview's and pelican's.
  modules.teamspeak.enable = true;

  # TeamSpeak bot. Points at the voice server over loopback: on the Debian host
  # it used the compose service name (`ts3_server_address = teamspeak`), which
  # only resolves inside that docker network. That address lives in the restored
  # config, so it is a one-line edit after the first restore, not an option.
  # The query ports stay open (10011/10022) — the interface is used with YaTQA.
  modules.jts3servermod = {
    enable = true;
    dataDir = "/srv/jts3servermod";
  };

  # ── Backup ───────────────────────────────────────────────────────────────
  # Only what no module owns. Every service that holds state adds its own path
  # (pelican, meshview, teamspeak, tailscale), so this list is the leftovers
  # plus anything restored by hand.
  #
  # Deliberately absent, though the Debian host had them: `/etc/acme.json` and
  # `/srv/traefik/config`. Both belong to traefik, which nginx replaces, and
  # nginx gets its certificates over HTTP-01 into /var/lib/acme. Listing them
  # would abort every run — `assertPathsExist` defaults to on.
  modules.backup.enable = true;
  modules.backup.paths = [
    "/home/leoguy77/.ssh"
    "/home/leoguy77/files"
    "/home/leoguy77/ts3bot"
    "/home/leoguy77/ts3dump.sql"
    "/home/leoguy77/ts3server.sqlitedb"
    "/srv/pelican-standby"
    "/srv/torvox-brand"
  ];

  modules.backup.repository = "sftp://u726083-sub3@u726083.your-storagebox.de:23/restic-${config.networking.hostName}";
  modules.backup.knownHost = {
    hostNames = [ "[u726083.your-storagebox.de]:23" ];
    publicKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIICf9svRenC/PLKIL9nk6K/pxQgoiFC41wTNvoIncOxs";
  };
}
