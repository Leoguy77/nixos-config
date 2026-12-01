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
{ lib, ... }:

{
  # 1. No initrd sshd, therefore no initrd secret, therefore no assertion.
  modules.remoteUnlock.initrdSsh = lib.mkForce false;

  # 2. Unencrypted VM root. `mkForce` because the disko module sets this with
  #    plain assignment from the host config.
  boot.initrd.luks.devices = lib.mkForce { };

  # 3. No secret store in the VM. Every consumer of a sops secret on this host
  #    is a service that is either disabled (backup, dns push) or replaced here.
  modules.sops.enable = lib.mkForce false;

  # Deliberately small. This box has 15 GiB total, and the VM only needs to
  # prove that services start and route — not to carry asuna's real workload.
  # meshview's memory footprint is one python process reading MQTT; the 1.2 GB
  # packets.db is on a disk image, not in RAM.
  # Override per run when testing something heavier:
  #   NIX_DISK_IMAGE=./asuna.qcow2  QEMU_OPTS="-m 8192" ...
  virtualisation.memorySize = 2048;

  # Ephemeral: the VM's writes are discarded, so a rebuild always starts from
  # the same state. Drop this to keep /var between runs when debugging.
  virtualisation.diskSize = 8192;

  # A VM has no RTC worth trusting, and a wildly wrong clock makes TLS
  # handshakes fail in ways that look like network bugs.
  services.timesyncd.enable = lib.mkForce false;
  networking.timeServers = lib.mkForce [ ];

  # Reach the VM's services from the host, which is the point of running it:
  #   curl -k https://localhost:8443/          -> nginx -> meshview
  #   curl -s http://localhost:8080/api/...    -> podman backend directly
  # ACME cannot issue, so nginx serves a self-signed intermediate — hence -k.
  virtualisation.forwardPorts = [
    {
      from = "host";
      host.port = 8443;
      guest.port = 443;
    }
    {
      from = "host";
      host.port = 8080;
      guest.port = 8081;
    }
    {
      from = "host";
      host.port = 2222;
      guest.port = 22;
    }
  ];
}
