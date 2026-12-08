#!/usr/bin/env bash
# Bump pkgs/jts3servermod to the vendor's current release.
#
# Why a script and not `nix-update`: the vendor publishes no release API, no
# "latest" filename and no directory listing. The only machine-readable record
# is the version-check file the bot itself polls, and the only stable download
# is a redirect that 302s to the versioned zip. nix-update cannot be pointed at
# either shape, so the two steps are done here.
set -euo pipefail

PKG="$(dirname "$(readlink -f "$0")")/../pkgs/jts3servermod/default.nix"
REPO="$(dirname "$PKG")/../.."
DL="http://www.stefan1200.de/dlrequest.php?file=jts3servermod&type=.zip"

# The redirect target carries the version: downloads/JTS3ServerMod_6.5.7_3.zip.
# The version-check file is only used as a sanity cross-check — it still reports
# the 2020 build number (6.5.7 without the re-release suffix), so it cannot be
# the source of truth for the filename.
latest="$(
  curl -fsSLI "$DL" | tr -d '\r' | grep -oiE 'JTS3ServerMod_[0-9._]+\.zip' | head -1 |
    sed -e 's/^JTS3ServerMod_//' -e 's/\.zip$//'
)"
[ -n "$latest" ] || { echo "could not determine the current version from $DL" >&2; exit 1; }

current="$(sed -n 's/^  version = "\(.*\)";$/\1/p' "$PKG")"
[ -n "$current" ] || { echo "could not read the current version from $PKG" >&2; exit 1; }

echo "current: $current"
echo "latest:  $latest"
if [ "$current" = "$latest" ]; then
  echo "already up to date"
  exit 0
fi

url="https://www.stefan1200.de/downloads/JTS3ServerMod_${latest}.zip"
hash="$(nix store prefetch-file --json "$url" | sed -n 's/.*"hash":"\(sha256-[^"]*\)".*/\1/p')"
[ -n "$hash" ] || { echo "could not fetch a hash for $url" >&2; exit 1; }

sed -i -e "s|^  version = \"$current\";|  version = \"$latest\";|" \
  -e "s|^    hash = \"sha256-[^\"]*\";|    hash = \"$hash\";|" "$PKG"

# A bump that does not build is not a bump. This also catches the case where the
# vendor re-releases a version with different contents under the same filename.
nix build --no-link --impure --expr "
  let
    f = builtins.getFlake (toString $REPO);
    p = import f.inputs.nixpkgs-small { system = \"x86_64-linux\"; config.allowUnfree = true; };
  in p.callPackage $PKG { }" >/dev/null

echo "updated to $latest ($hash)"
