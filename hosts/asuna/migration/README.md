# asuna (host1) — Debian → NixOS migration

This is the working document for the migration: what the box runs now, what has
been backed up, and the order the new host gets built in. Facts here were read
off the live machine on 2026-11-27, not remembered.

---

## 1. What runs today

Ubuntu 24.04.5 LTS (not Debian), no LUKS, **BIOS boot** (no ESP, `/boot` is 512 MB
`ext3`). Docker with 12 compose projects.

| Project | Image | Data | Recreate? |
|---|---|---|---|
| `traefik` | traefik:latest | `/srv/traefik/config/acme.json` | yes — acme.json must be kept |
| `meshview` | ghcr.io/pablorevilla-meshtastic/meshview | `/srv/meshview/{data,config}` | sqlite `packets.db` (2.2 GB) |
| `pelican` | ghcr.io/pelican/panel | `pelican_pelican-data` volume (sqlite) | yes |
| `pelican-wing` | ghcr.io/pelican/wings | `/var/lib/pelican/volumes` — **ATM10, standby-test, falcon** (4.4 GB) | yes |
| `teamspeak` | teamspeak | `/srv/teamspeak/ts-data` (sqlite, 17 MB) | yes |
| `jts3servermod` | built in /srv | `/srv/jts3servermod/config` | config only |
| `watchtower` | containrrr/watchtower | — | not worth migrating |

Not backed up, on purpose: `/srv/nix-cache` (attic, retired — see §4),
`/srv/traefik/logs` (4.7 GB access log), `~/.npm` (9.7 GB).

### Outside Docker (easy to miss)

| Thing | State | Verdict |
|---|---|---|
| `tailscaled` | enabled, tailnet `host1` / 100.89.31.106. State in `/var/lib/tailscale` (2454-byte `tailscaled.state` with the machine key + profile, plus `certs/`, `profile-data/`) | keep — `modules.tailscale`; **state is now in the backup** |
| `certbot` cron | every 12 h, `renew -q` | **drop** — traefik does ACME. Leftover; `/etc/letsencrypt` has no live cert for any served name |
| `vnstat` | enabled, 1.3 MB db in `/var/lib/vnstat` | keep if you want traffic history; the db is in the snapshot neither way |
| `ufw` | enabled, see rules below | becomes `modules.firewall` |
| `snapd`, `ubuntu-advantage`, `apport`, `pollinate`, `open-vm-tools`, `vgauth`, `thermald`, `ua-reboot-cmds`, `cloud-init` ×4, `ModemManager`, `multipathd`, `open-iscsi` | enabled | **all drop** — Ubuntu cloud-image baggage, none of it serves a request |
| `rsyslog`, `systemd-timesyncd` | enabled | replaced by journald + timesyncd defaults |
| `/etc/apache2`, `/etc/mysql` | config dirs present, **no data dirs, nothing listening** | drop — cloud image defaults, never used |

UFW's allow list is worth reading because it is wider than the listening sockets:

    22, 53 (tcp+udp), 1883 (tcp+udp), 49164 (tcp+udp), 8080 (tcp+udp),
    54651 (tcp+udp), 40000 (udp)

1883, 40000/49164/54651/8080 and 53 are stale — nothing listens on 1883, 49164,
8080, 54651 or 53 now (53 belonged to wg-easy, which is retired). Do **not** carry
the old list over blindly; open only what the new host actually listens on
(below), otherwise the migration widens the attack surface.

What is actually listening, and which service owns it:

| Port | Service |
|---|---|
| 22/tcp | sshd |
| 80, 443/tcp | traefik |
| 2022/tcp | pelican-wings SFTP |
| 25567 tcp+udp | a Pelican **game server** container (`81726ed4…`) |
| 9987/udp, 10011, 10022, 30033/tcp | teamspeak |

The game-server container binds 25567 and is started by wings, so on NixOS it
appears only after wings starts that server — not something to declare in the
firewall by hand.


## 2. Backup — DONE

`scripts/backup-asuna.sh`. Restic to **Hetzner Storage Box sub-account
`u726083-sub3`**, repository `sftp://u726083-sub3@u726083.your-storagebox.de:23/restic-asuna`.

Each server gets its own sub-account; that one is chrooted to its home, so it
cannot see or prune kirito's or mail's snapshots. Its `.ssh/authorized_keys`
holds only asuna's restic key (fingerprint
`SHA256:1HWUQjWEqwUOQDZNPwYRbrVnMAxVKUp/CuTd3RCSK2U`).

**Snapshot `43355742`** — 6757 files, 10.50 GiB read (the size jumped from 6.08 GiB
when `/var/lib/pelican` was finally included). Verified: `restic check
--read-data-subset=5%` passed with "no errors were found", a full restore of
`/stage` and of `/var/lib/pelican` (43091 entries, 4.407 GiB) was performed, and
every sqlite dump opened with `integrity_check = ok` and real row counts
(TS3: 112 channels; Pelican: 48 tables).

That snapshot predates the 2026-11-28 decision to retire attic, wg-easy and
MeshQTT, so it still contains them. Nothing is lost by that — the next run simply
stops uploading them.

### Retired services — what was kept and what was dropped

| Service | Data | In the backup? |
|---|---|---|
| attic (`nix-cache`) | 54 GB NARs + 2.4 GB postgres | **no** |
| wg-easy | `/srv/wg-easy`, `/root/.wg-easy/wg0.{conf,json}` | **no** — WireGuard keys gone for good |
| grafana-fs234 | `grafana-fs234_grafana_data`, `grafana-fs234_influxdb_data` | **no** |
| grafana (meshtastic project) | `meshtastic-metrics-exporter-grafana-1` | never captured |
| prometheus + meshtastic exporter | `meshtastic-metrics-exporter_postgres_data` | **no** — dump removed |
| MeshQTT | `/srv/MeshQTT` | **no** |

The second grafana lives inside `meshtastic-metrics-exporter` and is **not**
grafana-fs234. It was never in the backup set: the only grafana volume that path
list ever held was the `grafana-fs234` one, and the exporter's own captures are
`/srv/meshtastic-metrics-exporter` (just the `.env`) plus its postgres volume.
Nothing to remove for it.

`meshtastic-metrics-exporter_prometheus_data` (2.1 MB) and `pelican_pelican-logs`
were also never captured — the former is prometheus' TSDB, the latter is logs.

**Nothing on this host runs postgres any more.** Attic's instance went first, then
grafana-fs234's, then the exporter's — the "meshtastic" `pg_dumpall` was the last
one and it is gone too, along with the `$STAGE/postgres/` directory and its verify
loop (an empty `*.sql` glob stays literal in bash and `wc -l <` would fail on it).
The new host therefore needs no postgres at all, which removes a whole service
from `hosts/asuna/default.nix`. Meshview was never a postgres client — it is
sqlite (`packets.db`).

`restic backup` prints "Warning: at least one source file could not be read" and
still exits 0, so a path that is not mounted produces a snapshot that looks
complete while missing a whole service. The script now greps its own log for that
warning and fails the run — that is how the `/var/lib/pelican` gap was found.

The databases are dumped, not file-copied — sqlite via `.backup` so the 1 GB
`packets.db-wal` is checkpointed in.

### Re-running it (do this right before shutdown)

    ssh leoguy77@89.58.29.141 'bash /tmp/run-bk.sh'

The delta is small — the first run uploaded everything. Take a second snapshot
immediately before powering the box down so no message/telemetry written in
between is lost.

**Stop the Minecraft servers first.** A running server keeps region files open,
so a copy taken mid-save can capture a torn `.mca`. Restic retries files that
change under it and the world is rewritten each autosave, so a live copy is
usually recoverable — but the final snapshot is the one you would actually
restore from, so stop ATM10 / standby-test / falcon before taking it.

### Two separate tailscale identities — do not conflate them

`scripts/deploy.sh` and `modules/nixos/initrd-tailscale.nix` handle the *initrd*
node; that one is disposable and nothing about it needs carrying over.

| | initrd (stage 1) | stage 2 (the running system) |
|---|---|---|
| state | `tailscale-initrd.state` + `tailscale-authkey` on the **ESP** | `/var/lib/tailscale/tailscaled.state` |
| how it joins | automatic — `deploy.sh` mints a single-use key from the tailscale OAuth client in sops | **nothing to do — the restored state is already logged in** |
| survives reboot | yes, state on the ESP | yes |
| in the backup | no, and it must not be | **yes**, added 2026-11-28 |

Restoring `/var/lib/tailscale` is a full restore of the login, not just of the
machine identity. Measured on the live state file:

| Field | Value | Meaning |
|---|---|---|
| `LoggedOut` | `false` | the profile is a completed login |
| `WantRunning` | `true` | tailscaled connects on start |
| `Config.NodeID` | `nYnYkaofwM11CNTRL` | the node is registered to the tailnet |
| `Config.PrivateNodeKey` | present | it can authenticate as that node |
| `KeyExpiry` | `None` | the node key never expires |
| tailnet lock | **not enabled** | no extra signature needed to reuse the key |
| NixOS `ExecStart` | `--state=/var/lib/tailscale/tailscaled.state` | same path as Ubuntu — drop-in |

So the host comes back on the tailnet by itself. An earlier version of this
document said it needed a manual `tailscale up`; that was wrong and is corrected
here. The only thing that genuinely needs a fresh credential is the **initrd**
node, and `deploy.sh` already mints that key per install.

Why it matters operationally: the box is only reachable for recovery over the
tailnet, so a state restore that silently required a console login would have
been the difference between a remote migration and a trip to the provider
console.

The mount matters as much as the path: the container gets `/var/lib/pelican` and
`/var/lib/docker/volumes` mounted individually, so listing `/var/lib/tailscale` in
`PATHS` without adding `-v /var/lib/tailscale:/var/lib/tailscale:ro` would have
reproduced the exact pelican bug — the probe finds the directory (it mounts all of
`/var/lib`) while restic cannot see it, and the run "succeeds" with the data
missing.

## 2b. What the process inventory found that the file list missed

Comparing `systemctl list-units --state=running`, `docker ps -a` and the whole of
`/srv` against `PATHS` turned up three things no earlier sweep had:

| Gap | What it is | Now |
|---|---|---|
| `/srv/torvox-brand` | Brand identity kit: `DESIGN.md`, `tokens.json`, `tokens.css`, three SVGs, `index.html`. Hand-written, served by nothing, referenced by no compose file — so every service-oriented glob walked past it | added to `PATHS` |
| Loose files at the `/srv` root | `gamehost-plan.md` (16 KB prose launch plan), `main.go`, `mqtt_reader.py`, `Dockerfile`, `compose.yaml`, `.env`, `standby.env`, `config.ini`. The compose-capture loop only walks *directories*, so these were never read | copied into `stage/etc/srv-root/` |
| `/var/lib/tailscale` | stage-2 node identity — see the table above | added to `PATHS` **and** mounted into the restic container |

Quoting trap worth keeping: the config-capture block is one single-quoted
`sh -c '…'` argument. A comment containing `server's` closed the quote and broke
the whole script with `syntax error near unexpected token ')'` at a line 60 lines
away. No apostrophes inside that block.

Checked and deliberately **not** backed up:

- `/srv/watchtower` — a single 8 KB `docker-compose.yaml`, the compose file is
  already captured by the per-project loop
- `/srv/standby-dist` — 4.7 MB of build artifacts (`standby_amd64_linux_amd64`,
  `standby_arm64_linux_arm64`, `plugin-test.zip`), regenerable
- `/srv/torvox-brand` was the exception: same shape (a directory of static files)
  but hand-written rather than built
- `/root/torrents` — 52 GB, one file (`Content.ggpk`, Path of Exile), qbittorrent
  is disabled and inactive
- `/srv/packets.db` at the root (17.6 MB, Jun 2025) is a stale copy of the live
  `/srv/meshview/data/packets.db` (1.2 GB) and is not the one the container reads
- two ~150 MB anonymous MariaDB volumes with zero attached containers, leftovers
  from a June 2025 trial
- `/etc/letsencrypt/live/gameservers.aero-gaming.de` — `authenticator = manual`,
  nothing mounts it, traefik answers ACME from `acme.json`

## 2c. Credentials in the home directory

One directory held a secret that existed nowhere else and was matched by no
`PATHS` entry until 2026-11-28:

| Path | Contains |
|---|---|
| `/home/leoguy77/.ssh` | `github` (OPENSSH PRIVATE KEY, Jul 2025 — the GitHub deploy key; lose that and the repo is unreachable from the new host), `github.pub`, `authorized_keys` + two `.bak` copies, `known_hosts{,.old}` |

Restored and verified: the `github` key came back byte-identical (md5
`65063d203ed2b37c30fde9b1ca7b05b8`) in snapshot `1c95b5c0`.

`/home/leoguy77/.config` was captured alongside it in the same snapshot but is
no longer in `PATHS`: it held `frank-worker/config.yaml` and its user unit (both
`disabled`/`inactive`, the key deleted at the provider) and `attic/config.toml`
(the retired cache's client token), leaving only `htop/htoprc` and a `nix.conf`
whose four settings the NixOS config itself supersedes.

## 2d. Security finding: docker published ports bypass ufw

`ufw` is enabled and allows only 22, 53, 1883, 49164, 8080, 54651, 40000 — but
docker writes its own `DOCKER` chain ahead of ufw, so every *published* port is
reachable from the internet regardless. Verified from outside the host:

| Port | Service | Reachable | Answer |
|---|---|---|---|
| 3000 | grafana | yes | `200`, `/api/health` = `database: ok`, v11.2.7 |
| 9090 | prometheus | yes | `/api/v1/query?query=up` returned live data unauthenticated |
| 51821 | wg-easy | yes | `200` — the VPN admin panel |
| 2022 | wings SFTP | yes | open |

`/api/search` on grafana returned `401`, so dashboards are not anonymous-readable,
but the login endpoint and prometheus' entire query API are public. None of these
four should be on the public internet; the new host should bind them to the
tailnet or drop the `ports:` mapping and route through traefik only.

## 3. Configs that are NOT yet declared in Nix

Every one of these is in the snapshot (`/stage/etc/compose/...`,
`/stage/etc/pelican-config.yml`, `/stage/etc/acme.json`).
They are listed here because they are the input to writing the modules — not
because they need copying again.

### Secrets that must move into `secrets/secrets.sops.yaml`

| Secret | Current location | Consumer |
|---|---|---|
| Traefik CF DNS token | `srv/traefik/docker-compose.yaml` env | `modules.dns` already uses `cloudflare_dns_token` |
| Pelican panel token | `etc/pelican/config.yml` (`token`, `token_id`) | panel + wings must match |
| Pelican wings token | `srv/pelican-wing/config.yml` (same token) | wings |
| meshview MQTT password | `srv/meshview/config/config.ini` (`password = ...`) | meshview |
| Traefik dashboard basic-auth | `srv/traefik/htpasswd` | built into compose labels |

### Versions worth pinning

- no database server other than sqlite is left to reproduce

## 4. Things NixOS will do differently — decide before building

1. **Boot mode.** The box boots BIOS, and
   `profiles/disk/luks-btrfs-server.nix` assumes **UEFI** (1 GB ESP, systemd-boot).
   Either set UEFI in the netcup control panel, or add a BIOS variant of the
   layout (512 MB ext4 `/boot`, grub, no ESP). **This is the one decision that
   changes the disk layout**, so settle it first.

2. **Encryption.** mail and kirito use a LUKS root unlocked over the tailnet from
   the initrd. Adopting that here means the first boot needs either the provider
   console or an initrd tailscale key — `scripts/deploy.sh` mints one
   automatically. Skipping LUKS keeps the install one-shot but leaves the game
   server data unencrypted, unlike every other server in the repo.

3. **Game servers.** Pelican/wings runs Docker *inside* and needs
   `virtualisation.docker.enable`, the `wings0` bridge, and UID/GID 988. Wings
   driving the host docker socket is the one service that genuinely needs
   **imperative** runtime state (`/etc/pelican`, `/var/lib/pelican`), so it stays
   a container rather than becoming a NixOS service.

4. **attic — retired, not migrated.** Decision taken 2026-11-28: the binary cache
   is not needed any more, so the service and its ~54 GB are dropped rather than
   carried over. Its `nix-cache` A/AAAA records and the `nix-cache.lsinfra.de`
   substituter were already removed from `hosts/asuna/dns.nix` and `flake.nix`.

   Worth recording why dropping it costs nothing: the trusted public key in
   `flake.nix` (`pi-packages:OF+SNU2ALJB8M+cQP/RfFOuKIOMN0w4WiV8k01pvUC4=`) did
   **not** match the key attic served
   (`pi-packages:Ypt6+3FNksCppJELZm7QInYymUln0bVrajxFQaXPatE4X5I1TYAskHwz5xA/9F8U64og4w3TDhaJXyTTWm9QLg==`),
   so every NAR signature was rejected and nix silently fell back to
   `cache.nixos.org`. The cache had been serving nothing usable.

5. **Traefik.** `services.traefik` with the docker provider reproduces the current
   setup. `acme.json` must be restored *before* the first start or every
   certificate is reissued (and Cloudflare rate-limits that).

## 5. Migration order

1. Re-run the backup script; note the new snapshot ID. Do this **as the last
   action before shutdown** — the delta is small (the first run uploaded ~everything)
   and it is the only chance to capture messages/telemetry written since.
2. Write `hosts/asuna/default.nix` + `hardware-configuration.nix` (no
   `fileSystems` — disko owns those).
3. `scripts/deploy.sh asuna leoguy77@89.58.29.141 /dev/vda`.
4. Boot; unlock (console or initrd SSH).
5. Restore data:
   `restic restore latest --target /restore`, then move each path into place —
   sqlite files are copied to their volumes
   **before** the service starts.
6. `modules.dns.push` for `aero-gaming.de` (see §6) and repoint the proxied
   records at the new host.
7. Drop `hosts/asuna/README.md` → `default.nix` and add asuna's age key to
   `.sops.yaml`.

## 6. aero-gaming.de

The zone is on Cloudflare (nameservers `lisa.ns.cloudflare.com`,
`doug.ns.cloudflare.com`) but **is not in this repo's Cloudflare account** — the
`cloudflare_dns_token` in sops can only see `lsinfra.de`. Two things are needed:

- a token (or a second one) scoped `Zone.DNS:Edit` on `aero-gaming.de`
- `modules.dns.push` currently publishes **one zone per host**. Add a
  `zones` list (or a second publisher on the same host) before the first push,
  otherwise the `assertion` for an empty record list fails the build.

Records currently under that zone on asuna: `meshview`, `wing`,
`mesh-dashboard`, `traefik-dashboard`, and `host1` (the PTR target).
`vpn.aero-gaming.de` points at wg-easy, which is retired — delete that record.
The non-proxied `wing` resolves directly to 89.58.29.141, so its value must
follow the host.
