#!/usr/bin/env bash
# Keep output plain ASCII regardless of the caller's locale. The user has a French
# (AZERTY) keyboard, so accented characters reach scripts easily and a non-UTF8
# terminal round-trips them as escape sequences. restic, ssh and docker inherit
# this.
export LANG=C.UTF-8 LC_ALL=C.UTF-8
# ──────────────────────────────────────────────────────────────
#  scripts/backup-asuna.sh — snapshot asuna (host1) before its NixOS install
# ──────────────────────────────────────────────────────────────
# Runs ON the Debian box, over a plain ssh connection:
#
#   ssh leoguy77@89.58.29.141 'bash -s' < scripts/backup-asuna.sh
#
# These are the services that have to survive the reinstall. Purpose:
#
#   1. dump every database CONSISTENTLY (a tar of a live sqlite file is a torn
#      backup — the redo log lives in the -wal beside it)
#   2. restic those dumps plus the plain-data directories to the Storage Box
#   3. prove the snapshot can be READ BACK before anything gets erased
#
# WHY EVERYTHING GOES THROUGH DOCKER: the ssh account is in the `docker` group,
# which is root-equivalent, but it is still a normal user for the kernel's sake —
# /var/lib/pelican and /etc/pelican are mode 0600/0700 and it
# cannot open them. The docker daemon runs as root and resolves bind mounts
# itself, so a `-v /var/lib/pelican:/x:ro` container can read them. Every read
# below therefore happens inside a container; only $STAGE is touched directly,
# and that lives in world-writable /tmp.
#
# Deliberately NOT backed up — services retired with the migration, see
# hosts/asuna/migration/README.md:
#   /srv/nix-cache (~54 GB of attic NARs + its postgres index),
#   /srv/grafana-fs234 (+ its two volumes), /srv/wg-easy + /root/.wg-easy,
#   /srv/MeshQTT, /srv/meshtastic-metrics-exporter (+ its postgres volume).
# Regenerable noise also skipped:
#   /srv/traefik/logs (4.7 GB access log), ~/.npm (9.7 GB).
#
# Requires: the host's restic key at $RESTIC_KEY and the repo password in
# $RESTIC_PASSWORD_FILE. Both are planted by scripts/deploy.sh; nothing here
# invents a credential.
# ──────────────────────────────────────────────────────────────
set -euo pipefail

REPO="${RESTIC_REPOSITORY:-}"
# Defaults are sops-nix's runtime paths, which is where modules/nixos/sops.nix
# places these two once the host is installed. They are NOT /tmp: credentials in
# /tmp are one cleanup away from destroying every snapshot in the repository, and
# that has already happened here once. For a run on the not-yet-migrated box, pass
# both explicitly (a 0700 directory under /run/user/$(id -u) is gone at reboot).
RESTIC_KEY="${RESTIC_KEY:-/run/secrets/restic_ssh_key}"
RESTIC_PASSWORD_FILE="${RESTIC_PASSWORD_FILE:-/run/secrets/restic_password}"
STAGE="${STAGE:-/tmp/asuna-dump}"
TAG="${TAG:-pre-migration}"

# Refuse /tmp outright rather than trusting the caller to remember.
for f in "$RESTIC_KEY" "$RESTIC_PASSWORD_FILE"; do
	case "$f" in
	/tmp/* | /var/tmp/*)
		echo "ERROR: refusing to read a credential from $f — use /run or sops, not /tmp" >&2
		exit 1
		;;
	esac
done

if [ -z "$REPO" ]; then
	echo "ERROR: RESTIC_REPOSITORY is unset (e.g. sftp://u726083-sub3@u726083.your-storagebox.de:23/restic-asuna)" >&2
	exit 1
fi

# The `sftp://` must be double-slashed and the port must live in the URL. With
# the bare `sftp:user@host:23/path` form restic does not parse a port at all, so
# ssh dials 22 and the Storage Box answers "Permission denied" — measured, and
# the same trap profiles/desktop.nix documents for kirito.
case "$REPO" in
sftp://*) ;;
*)
	echo "ERROR: RESTIC_REPOSITORY must start with sftp:// (got: $REPO)" >&2
	exit 1
	;;
esac
[ -s "$RESTIC_KEY" ] || {
	echo "ERROR: no restic key at $RESTIC_KEY" >&2
	exit 1
}
[ -s "$RESTIC_PASSWORD_FILE" ] || {
	echo "ERROR: no repo password at $RESTIC_PASSWORD_FILE" >&2
	exit 1
}
chmod 600 "$RESTIC_KEY" "$RESTIC_PASSWORD_FILE"

say() { printf '\n== %s ==\n' "$*"; }

# Everything this script writes into $STAGE is written by root (the docker
# daemon), while the script itself runs as an unprivileged user. So anything that
# touches $STAGE's *contents* has to run in a container; only mkdir/chmod of the
# top directory work directly.
stage_clean() {
	docker run --rm -v "$STAGE":/stage alpine:latest sh -c 'rm -rf /stage/*' 2>/dev/null || true
}

# restic in a container: asuna has no restic, and installing one on a box that is
# about to be erased is work with no payoff. The key and password arrive as
# mounted files, never as arguments — argv is world-readable in /proc.
restic() {
	docker run --rm -i \
		-e RESTIC_REPOSITORY="$REPO" \
		-e RESTIC_PASSWORD_FILE=/pw \
		-e RESTIC_CACHE_DIR=/cache \
		-e RESTIC_PROGRESS_FPS=1 \
		-v "$RESTIC_KEY":/key:ro \
		-v "$RESTIC_PASSWORD_FILE":/pw:ro \
		-v "$STAGE":/stage:ro \
		-v /cache:/cache \
		-v /srv:/srv:ro \
		-v /home/leoguy77:/home/leoguy77:ro \
		-v /etc/pelican:/etc/pelican:ro \
		-v /etc/compose:/etc/compose:ro \
		-v /etc/acme.json:/etc/acme.json:ro \
		-v /var/lib/docker/volumes:/volumes:ro \
		-v /var/lib/pelican:/var/lib/pelican:ro \
		-v /var/lib/tailscale:/var/lib/tailscale:ro \
		restic/restic \
		-o sftp.args="-i /key -o IdentitiesOnly=yes -o StrictHostKeyChecking=accept-new" \
		"$@"
}

# The stage directory must exist before the first container call, not after it.
# Docker creates a missing bind-mount source as root, which then makes the
# `chmod` below fail with "Operation not permitted" — and it fails only on a
# fresh box, where the directory is not yet there.
mkdir -p "$STAGE"
chmod 755 "$STAGE"

if ! restic cat config >/dev/null 2>&1; then
	say "initialising $REPO"
	restic init
fi

# ── Databases, dumped consistently ───────────────────────────
# Cleared each run: a stale dump from an earlier attempt is worse than none,
# because it looks like a current backup. Clean first, then create the layout —
# stage_clean wipes $STAGE's contents wholesale.
stage_clean
mkdir -p "$STAGE"/{sqlite,etc/compose}
chmod 755 "$STAGE"/{sqlite,etc/compose}

# sqlite via python3's built-in module — asuna has no sqlite3 binary, and
# `.backup` is the only safe way to copy a database that has a -wal beside it.
say "sqlite: pelican, teamspeak, meshview"
# `-i` is load-bearing: without it docker does not attach stdin, python3 reads an
# empty program, exits 0, and the backup runs to completion with an empty
# sqlite/ directory. Measured — that is exactly how this failed the first time.
docker run --rm -i -v "$STAGE/sqlite":/out \
	-v pelican_pelican-data:/pelican:ro \
	-v /srv/teamspeak/ts-data:/ts3:ro \
	-v /srv/meshview/data:/meshview:ro \
	python:3-alpine python3 - <<'PY'
import sqlite3, os

# (source, dest). A missing source is a hard error: silently skipping a
# database is how a "complete" backup turns out not to be one.
targets = [
    ("/pelican/database/database.sqlite", "/out/pelican.sqlite"),
    ("/ts3/ts3server.sqlitedb",           "/out/teamspeak.sqlite"),
    ("/meshview/packets.db",              "/out/meshview-packets.sqlite"),
]
for src, dst in targets:
    if not os.path.exists(src):
        raise SystemExit(f"missing required database: {src}")
    # .backup checkpoints the WAL into the copy. Copying the file alone would
    # silently drop every transaction still sitting in packets.db-wal (1 GB).
    with sqlite3.connect(f"file:{src}?mode=ro", uri=True) as s, sqlite3.connect(dst) as d:
        s.backup(d)
    print(f"  {src} -> {dst} ({os.path.getsize(dst)} bytes)")
PY

# ── Config and credentials that exist nowhere else ───────────
# All root-owned, so this copy runs in a container too.
say "config: acme.json, compose files, pelican config"
docker run --rm \
	-v "$STAGE/etc":/out \
	-v /srv/traefik/config:/traefik:ro \
	-v /etc/pelican:/pelican:ro \
	-v /srv:/srv:ro \
	alpine:latest sh -eu -c '
		[ -f /traefik/acme.json ] && cp -a /traefik/acme.json /out/acme.json
		[ -f /pelican/config.yml ] && cp -a /pelican/config.yml /out/pelican-config.yml
		# Loose files at the /srv root. The loop below only walks directories, so
		# the launch plan (16 KB of prose, unrecoverable) and the standby message
		# server source were never captured by anything. Note the quoting: this
		# whole script is one single-quoted -c argument, so no apostrophes here.
		mkdir -p /out/srv-root
		cp -a /srv/*.md /srv/*.go /srv/*.py /srv/Dockerfile /srv/compose.y*ml \
			/srv/.env /srv/standby.env /srv/config.ini /out/srv-root/ 2>/dev/null || true
		# one compose file per project, named after its directory
		for d in /srv/*/; do
			f=$(ls "$d"/compose.y*ml "$d"/docker-compose.y*ml 2>/dev/null | head -1) || true
			[ -n "$f" ] || continue
			mkdir -p "/out/compose/$(basename "$d")"
			cp -a "$f" "/out/compose/$(basename "$d")/"
		done
		echo "  config captured"
	'

say "what will be uploaded"
du -sh "$STAGE"/* 2>/dev/null | sort -h

# ── The snapshot ─────────────────────────────────────────────
# Paths chosen from what cannot be recreated. The attic NAR store is excluded
# because that service is being retired, as is the docker image store (NixOS has
# no use for it).
PATHS=(
	/stage
	/srv/pelican
	/srv/pelican-wing
	/srv/pelican-standby
	# The game servers themselves. `wings` stores every server's world in
	# /var/lib/pelican/volumes/<uuid> plus wings.db and states.json — 4.4 GB across
	# ATM10, standby-test and falcon. This is NOT under /srv and shares no name with
	# the `pelican_*` docker volumes, so it is easy to miss; the docker volume
	# `pelican_pelican-data` only holds the panel's own sqlite.
	/var/lib/pelican
	/srv/teamspeak
	/srv/meshview/data
	/srv/meshview/config
	/srv/jts3servermod
	/srv/traefik/config
	# Hand-written, exists nowhere else: the Torvox brand kit (DESIGN.md,
	# tokens.json/css, three SVGs, index.html). It is not served by anything and
	# not referenced from any compose file, so nothing else would ever have
	# picked it up.
	/srv/torvox-brand
	/volumes/pelican_pelican-data
	/volumes/pelican_pelican-plugins
	/home/leoguy77/files
	# The GitHub deploy key (`github`, OPENSSH PRIVATE KEY, Jul 2025) plus
	# authorized_keys — lose that and the repo is unreachable from the new host.
	# ~/.config is NOT here: it held only frank-worker (disabled, inactive) and
	# attic's client token, both retired, leaving htoprc and a nix.conf whose
	# settings are superseded by the NixOS config itself.
	/home/leoguy77/.ssh
	/home/leoguy77/ts3bot
	/home/leoguy77/ts3dump.sql
	/home/leoguy77/ts3server.sqlitedb
	/etc/pelican
	/etc/compose
	/etc/acme.json
	# Stage-2 tailscale node identity. tailscaled.state holds the machine key, the
	# node key and the user profile; restoring it brings the node back ONLINE as
	# the same device with no `tailscale up` and no new auth key, because the
	# state is a completed login (verified: LoggedOut=false, WantRunning=true,
	# NodeID present, KeyExpiry None, tailnet lock disabled).
	# NixOS reads the same path — `--state=/var/lib/tailscale/tailscaled.state` —
	# so this is a drop-in restore. Only the initrd node is separate: its state
	# lives on the ESP and deploy.sh mints a fresh key, so nothing of it is stored
	# here.
	/var/lib/tailscale
)

# restic refuses the whole run if ANY path is absent, so drop the ones that are
# not there instead of failing the backup over an optional directory.
#
# One container tests all of them: the ssh user cannot stat /var/lib/pelican, so
# the check has to happen as root, and one `docker run` per path would spend more
# time starting containers than backing up.
#
# The volume mount must mirror restic's own (`/var/lib/docker/volumes` ->
# `/volumes`). Mounting the host's `/volumes` instead silently creates an empty
# directory and every named volume is then reported absent — which is how the
# first run skipped the pelican plugins volume.
EXISTING=()
ABSENT="$(docker run --rm \
	-v "$STAGE":/stage:ro -v /srv:/srv:ro -v /home:/home:ro -v /etc:/etc:ro \
	-v /var/lib:/var/lib:ro -v /var/lib/docker/volumes:/volumes:ro \
	alpine:latest sh -c 'for p in "$@"; do [ -e "$p" ] || echo "$p"; done' _ \
	"${PATHS[@]}" 2>/dev/null)" || ABSENT=""
for p in "${PATHS[@]}"; do
	if printf '%s\n' "$ABSENT" | grep -qxF "$p"; then
		echo "  skip (absent): $p"
	else
		EXISTING+=("$p")
	fi
done
if [ "${#EXISTING[@]}" -eq 0 ]; then
	echo "ERROR: no paths exist; refusing to write an empty snapshot" >&2
	exit 1
fi

say "restic backup"
# shortcut: the minecraft worlds are read while the servers are running, so a
# region file can be captured mid-write. Restic retries a file that changes under
# it and the world is rewritten every autosave anyway, so a running-server copy is
# recoverable in practice — but the snapshot taken right before powering the box
# down should have the game servers stopped. Upgrade to `wings`' own
# save-off/save-all backup if these worlds ever need a guaranteed-consistent copy.
restic backup \
	--tag "$TAG" \
	--host asuna \
	--exclude '*.log' \
	--exclude '**/node_modules' \
	--exclude '**/.cache' \
	--exclude '**/.npm' \
	--exclude '**/restic-repo' \
	--exclude '**/pi-packages-backup' \
	"${EXISTING[@]}" 2>&1 | tee "$STAGE.log"

# `restic backup` prints "Warning: at least one source file could not be read" and
# still exits 0, so an unmounted path produces a snapshot that looks complete and
# silently lacks a whole service. Measured: /var/lib/pelican (4.4 GB of game
# server worlds) was dropped this way. Treat the warning as fatal.
if grep -q 'could not be read\|permission denied' "$STAGE.log"; then
	echo "ERROR: restic could not read part of the source tree; the snapshot is incomplete" >&2
	exit 1
fi

# ── Prove it reads back ──────────────────────────────────────
# A backup nobody restored from is a hope. `check --read-data-subset` reads real
# pack bytes; the sqlite dumps are then opened to prove they are databases and
# not the truncated files a crash mid-dump would leave.
say "verify: repository metadata + a slice of real pack data"
restic check --read-data-subset=5%

say "verify: the dumps are readable databases"
# `-i` again: without it docker does not attach stdin, python3 reads an empty
# program and exits 0, so this check silently reports success and checks nothing.
docker run --rm -i -v "$STAGE/sqlite":/s:ro python:3-alpine python3 - <<'PY'
import sqlite3, glob
bad = []
for f in sorted(glob.glob("/s/*.sqlite")):
    try:
        # `immutable=1` as well as `mode=ro`: on a read-only mount sqlite cannot
        # create its journal, so plain mode=ro fails to open the file at all.
        # These dumps are self-contained copies from the `.backup` API, so there
        # is no -wal beside them to ignore.
        with sqlite3.connect(f"file:{f}?mode=ro&immutable=1", uri=True) as c:
            n = c.execute("select count(*) from sqlite_master").fetchone()[0]
        print(f"  ok {f}: {n} objects")
        if n == 0:
            bad.append(f"{f}: no tables")
    except Exception as e:
        bad.append(f"{f}: {e}")
if not glob.glob("/s/*.sqlite"):
    bad.append("no .sqlite files were dumped at all")
if bad:
    raise SystemExit("unreadable dumps:\n  " + "\n  ".join(bad))
PY

say "snapshots"
restic snapshots --tag "$TAG" --compact

echo ""
echo "-------------------------------------------------------"
echo "  OK: asuna data is in $REPO"
echo ""
echo "  Record the snapshot ID above. Restore on the new host with:"
echo "    restic restore <id> --target /restore"
echo "-------------------------------------------------------"
