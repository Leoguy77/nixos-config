# asuna (formerly `host1`) — netcup RS 2000 G11 SE

Buildable: `nix eval .#nixosConfigurations.asuna.config.system.system` works, and
the flake auto-discovers this directory. It is **not yet deployable** — see
"What is still missing" below, and `./migration/README.md` for the inventory and
the state of the data being carried over.

## Layout

| File | What it is |
|---|---|
| `default.nix` | the host: WAN config, identity, secrets, autoUpgrade, backup target |
| `hardware-configuration.nix` | KVM guest facts: virtio + dm_crypt in the initrd, no `fileSystems` |
| `dns.nix` | asuna's records in the `lsinfra.de` zone |
| `migration/README.md` | the pre-migration inventory: what runs, where its data lives, how it was backed up |

`profiles/disk/luks-btrfs-server.nix` supplies the layout (LUKS + btrfs). It is
shared with `mail`, so the disk structure is identical by construction.

## Why it differs from `hosts/mail`

Both are netcup KVM boxes running `profiles/server.nix`, so most of this file is
copied deliberately. Three things differ:

1. **This host publishes nothing.** `modules.dns.push` talks to one zone per
   host and `mail` already does it. `dns.nix` here only declares records; `mail`
   imports it and pushes. That is why there is no `modules.dns.push` block.
2. **No mail stack**, so no `modules.mail`, no postgres, and no
   `backupPrepareCommand` that dumps a database.
3. **`modules.backup.enable` is still false.** See below.

## What is still missing

| Missing | Why it cannot be declared from here |
|---|---|
| `secrets/restic/asuna.sops.yaml` | `modules/nixos/sops.nix` points `restic_ssh_key` at `secrets/restic/${hostName}.sops.yaml`, so the FILE must exist in git before `modules.backup.enable = true` will evaluate. It needs the sub3 `restic_ssh_key` and `restic_password`. |
| `&asuna` age key in `.sops.yaml` | `scripts/deploy.sh` mints the host key at install time and derives the age recipient from it. A committed placeholder would encrypt to a key nobody holds. `deploy.sh` adds the `keys:` line AND the `- *asuna` entry in the shared rule automatically — but it does not create the restic file, so that is a manual step. |
| `&asuna` in the shared rule | Needed for `sops updatekeys` to re-encrypt `secrets.sops.yaml` to this host. `deploy.sh` handles it. |
| per-service modules | Nothing on asuna is declared in Nix yet. `scripts/backup-asuna.sh` is the authoritative inventory (23 paths) until each service becomes a module. |

## Firewall

`profiles/server.nix` opens 22/80/443; `default.nix` adds the rest, read off the
live box rather than guessed.

| TCP | Service |
|---|---|
| 22, 80, 443 | sshd, traefik (ACME + redirect), traefik |
| 2022 | wings SFTP |
| 10011, 10022, 30033 | TeamSpeak serverquery, serverquery-over-ssh, file transfer |
| 25565–25599 | game-server allocations (range, both protocols) |

| UDP | Service |
|---|---|
| 9987 | TeamSpeak voice — without it voice connects and carries no audio |
| 25565–25599 | the UDP half of every game-server allocation (range) |

The game-port block is a **range**, matching the panel rather than the three
servers that exist today. Measured in the panel:

```
Allocation::pluck("port")  count=35  min=25565  max=25599  contiguous=yes
```

35 contiguous ports on `89.58.29.141`, of which only three (`25565` ATM10,
`25566` standby-test, `25567` falcon) are assigned. Opening only the assigned
three would work until the next server is created in the panel — a failure mode
nobody watches for. Keep `to = 25599` in step with the highest allocation.

Not opened, though they listen on the Debian box: 3000 (grafana), 9090
(prometheus), 51821 (wg-easy panel) and 40000/udp (a stale docker-proxy from a
removed container). They were reachable there only because docker's own chain
bypasses ufw — the security finding in `./migration/README.md`. Their
replacements bind to the tailnet or sit behind traefik on 443.

## Install order

1. In the netcup SCP: **Settings → UEFI Boot → enable**. The disk today is
   MBR/BIOS-booted (`vda1` is a 1 MiB "BIOS boot" partition, no ESP), which
   conflicts with `profiles/server.nix` (systemd-boot, UEFI only). Enabling UEFI
   makes the ESP that `profiles/disk/luks-btrfs-server.nix` creates usable with no
   GRUB path added to the repo. Note: netcup does not offer online snapshots
   while UEFI boot is enabled — take an offline snapshot first.
2. Create `secrets/restic/asuna.sops.yaml` with `restic_ssh_key` +
   `restic_password` (the sub3 key pair from the pre-migration backups), add the
   `path_regex` rule in `.sops.yaml`, then set `modules.backup.enable = true`.
3. `scripts/deploy.sh asuna leoguy77@89.58.29.141 /dev/vda` — mints the host key,
   enrols the `&asuna` recipient, plants the initrd tailscale key, and runs
   nixos-anywhere. Requires a Token2 card for `sops updatekeys`.
4. After first boot, restore from the pre-migration snapshot — see
   `./migration/README.md` §Restore.

## Current addresses

| | |
|---|---|
| IPv4 | in sops as `host1_ipv4` (stated literally in `default.nix` — systemd-networkd needs it in the initrd) |
| IPv6 | in sops as `host1_ipv6` |
| gateway | `89.58.28.1` — note this is the `/22` base, not the `/24`; `onlink` |
| PTR | `host1.aero-gaming.de` |
| provider | netcup RS 2000 G11 SE, id `v2202505277042346043` |
| hardware | AMD EPYC 9634, 8 vCPU, 15 GiB RAM, `/dev/vda` (virtio) |

Records it owns: apex `A`, `meshview`, `pelican`, `wing`. See `./dns.nix`.
