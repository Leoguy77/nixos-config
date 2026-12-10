# Run asuna in a local QEMU VM.
#
# Fed to `virtualisation.vmVariant`, so `nixos-rebuild build-vm --flake .#asuna`
# and `nix run .#nixosConfigurations.asuna.config.system.build.vm` both pick it
# up. Nothing here affects the real host — vmVariant only applies on demand.
#
# What this tests: that the service modules start, that podman pulls and runs
# meshview, and that nginx routes to it. What it cannot test: any secret-backed
# path (no sops keyring), ACME (no public name), and the real restored data.
#
# Three host settings have to be neutralised, each for a measured reason:
#
# 1. Remote unlock. profiles/server.nix enables it, which loads an initrd sshd
#    whose host key lands in `boot.initrd.secrets`. qemu-vm.nix forces
#    `boot.loader.supportsInitrdSecrets = false` unless a bootloader is used,
#    and stage-1 then asserts every initrd secret is an unquoted path. Turning
#    the initrd sshd off removes the secret entirely — a VM has no tailnet to
#    unlock the disk from anyway.
#
# 2. LUKS. The disko profile declares an encrypted root; the VM's own root is a
#    9p store plus (optionally) an ext4 image, so cryptsetup would try to open a
#    device that isn't there and drop to an emergency shell.
#
# 3. sops. `modules.sops.enable` installs the activation step that decrypts
#    secrets.sops.yaml against the host's age key. The VM has no key, so the
#    step fails and takes the boot transaction with it.
{ lib, pkgs, ... }:

{
  # 1. No initrd sshd, therefore no initrd secret, therefore no assertion.
  modules.remoteUnlock.initrdSsh = lib.mkForce false;

  # 2. Unencrypted VM root. `mkForce` because the disko module sets this with
  #    plain assignment from the host config.
  boot.initrd.luks.devices = lib.mkForce { };

  # 3. No secret store in the VM. Every consumer of a sops secret on this host
  #    is a service that is either disabled (backup, dns push) or replaced here.
  modules.sops.enable = lib.mkForce false;

  # 3b. The panel and wings read their credentials from sops templates, so with
  #    sops off the host config points both at /dev/null and they get no APP_KEY
  #    and no wings token. Both then fail in ways that look like config bugs but
  #    are only missing secrets: the panel answers /up with 200 and every page
  #    with 500 (Laravel cannot encrypt a session without APP_KEY), and wings
  #    panics `jwt: HMAC key is empty`.
  #
  #    Fake, obviously-invalid values keep the services booting so the rest of
  #    the stack (php-fpm socket ownership, nginx fastcgi, panel DB, wings API)
  #    is what gets tested. Nothing here is a real credential; these files
  #    replace the sops templates only inside the VM.
  #
  #    APP_KEY must be `base64:` + 32 bytes base64: 44 chars total, the shape
  #    Laravel validates.
  services.pelican-panel.secretEnvironmentFile = lib.mkForce (
    pkgs.writeText "vm-panel.env" ''
      APP_KEY=base64:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=
    ''
  );
  services.pelican-wings.secretConfigurationFile = lib.mkForce (
    pkgs.writeText "vm-wings.yml" ''
      token: vm-test-token
      token_id: vm-test
    ''
  );

  # 4b. Resolve this host's own vhosts locally. Without this the guest asks
  #    public DNS and reaches the LIVE production servers through Cloudflare:
  #    wings then loads server configs from a panel that is not the restored one
  #    and dies with a 404 that looks like a config bug (measured). Pinning the
  #    names also keeps a test VM from ever writing to production by accident.
  networking.extraHosts = lib.mkForce ''
    127.0.0.1 pelican.lsinfra.de wing.lsinfra.de meshview.lsinfra.de meshview.aero-gaming.de
  '';

  # 5. The network. hosts/asuna/default.nix assigns the production address
  #    89.58.29.141/22 statically with DHCP=no, which is correct for netcup and
  #    useless in QEMU: user-mode networking hands out 10.0.2.15 over DHCP and
  #    nothing routes to 89.58.28.0/22. Without this override the guest comes up
  #    with no default route, so podman cannot reach the registry and the
  #    forwarded ports have nothing to talk to — which looks exactly like a
  #    broken service.
  systemd.network.networks."10-wan" = {
    matchConfig.Type = lib.mkForce "ether";
    address = lib.mkForce [ ];
    routes = lib.mkForce [ ];
    networkConfig = {
      DHCP = lib.mkForce "yes";
      IPv6AcceptRA = lib.mkForce true;
      IPv6LinkLocalAddressGenerationMode = lib.mkForce "stable-privacy";
    };
  };

  # asuna has 15 GiB; the VM does not need to match. 4 GiB fits this laptop with
  # room to spare and is enough for a container runtime plus the panel, which is
  # the heaviest service here. The 1.2 GB packets.db lives on the disk image
  # rather than in RAM.
  # Override per run when testing something heavier:
  #   QEMU_OPTS="-m 8192" ./result/bin/run-asuna-vm
  virtualisation.memorySize = 4096;

  # Ephemeral: the VM's writes are discarded, so a rebuild always starts from
  # the same state. Drop this to keep /var between runs when debugging.
  virtualisation.diskSize = 8192;

  # A VM has no RTC worth trusting, and a wildly wrong clock makes TLS
  # handshakes fail in ways that look like network bugs.
  services.timesyncd.enable = lib.mkForce false;
  networking.timeServers = lib.mkForce [ ];

  # Reach the VM's services from the host, which is the point of running it:
  #   curl -k https://localhost:8443/          -> nginx -> meshview
  #   ssh -p 2222 localhost
  # ACME cannot issue, so nginx serves a self-signed intermediate — hence -k.
  #
  # There is deliberately no forward to 8081. meshview publishes on
  # 127.0.0.1:8081 (see modules/nixos/meshview.nix), and QEMU's hostfwd dials the
  # guest's NIC address 10.0.2.15, not the loopback — so a hostfwd to 8081 can
  # never connect no matter what is running. Verify the backend from inside the
  # VM instead (`curl 127.0.0.1:8081`), which distinguishes "container down"
  # from "nginx broken" just as well.
  virtualisation.forwardPorts = [
    {
      from = "host";
      host.port = 8443;
      guest.port = 443;
    }
    {
      from = "host";
      host.port = 2222;
      guest.port = 22;
    }
  ];

  # SSH into the VM to inspect services. The production config sets
  # modules.accounts.adminKeys (the hardware key), which is useless here — the
  # host does not have that card. A throwaway key is inline below. Its private
  # half is not in the repo: keep a copy or generate a new pair when you need
  # to get in.
  modules.accounts.adminKeys = lib.mkForce [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGCpyGGMal3tR2g10oCq5dcdclkOkTyb5AMxnSW8a1/w asuna-vm-test2"
  ];

  # A console login is the fallback when SSH is not up yet: `root` with no
  # password on a serial console only reachable from this host's stdio.
  services.getty.autologinUser = lib.mkForce "root";
  users.users.root.password = lib.mkForce "";

  # 5. meshview's config.ini. The host expects the file to be restored from
  #    backup, so the container dies with `Config file '/etc/meshview/config.ini'
  #    not found` on a fresh install (measured here). Feed it an obviously fake
  #    config so the write path itself is what gets tested: the file appears,
  #    the container starts, port 8081 binds, nginx proxies.
  #
  #    MQTT points at 127.0.0.1 where nothing listens, so the reader logs
  #    connection errors while the web UI still serves. That is deliberate —
  #    the goal is proving the plumbing, not ingesting real mesh traffic, and
  #    no real broker credentials belong in a committed file.
  # 5. meshview's settings. The module generates config.ini from these, so the
  #    VM exercises the same rendering path the real host will use.
  #
  #    mkForce, not a plain assignment: the host now sets its own production
  #    values, and two equal-priority definitions of the same option are a
  #    conflict, not an override. Only what must differ from production is
  #    overridden; everything else (features, map bounds, cleanup schedule)
  #    stays inherited so the VM renders the same file shape the host will.
  #
  #    The MQTT password comes from sops, which is disabled here — so the
  #    placeholder stays unresolved in the file and the reader fails to
  #    authenticate while the web UI serves. Deliberate: proving the plumbing,
  #    not ingesting traffic, and no real credentials in a committed file.
  modules.meshview.settings = {
    site = {
      domain = lib.mkForce "localhost";
      title = lib.mkForce "asuna VM test";
      message = lib.mkForce "local test instance";
    };
    mqtt = {
      server = lib.mkForce "127.0.0.1";
      username = lib.mkForce "vm-test";
    };
    cleanup.enabled = lib.mkForce false;
  };
}
