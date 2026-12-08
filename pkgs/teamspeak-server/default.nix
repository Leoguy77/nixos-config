# TeamSpeak 3 server, pinned ahead of nixpkgs.
#
# nixpkgs has this package but at 3.13.7 (22 June 2022), and nothing can bump
# it: the package's own updater points at
# `pkgs/applications/networking/instant-messengers/teamspeak/server.nix`, which
# no longer exists (the package moved to pkgs/by-name/te/), and its version
# scrape (`pup "#server .linux .version"`) returns null because the download
# page now exposes `data-url="...server_linux_amd64-<v>.tar.bz2"` instead. So
# 3.13.7 is where nixpkgs sits and where it stays until someone patches that
# script.
#
# The reason to ship 3.13.9 is security, not compatibility: 3.13.8 fixes
# CVE-2026-4390, -4391 and -4392 (unauthenticated remote DoS), and 3.13.9 is
# the follow-up for a variant of -4391 that -4392's fix missed. The query ports
# 10011/10022 are open to the internet for YaTQA, so a 2022 binary with three
# known DoS bugs is not the safe choice.
#
# MEASURED, so nobody has to guess again: BOTH 3.13.7 and 3.13.9 open a copy of
# the live database (`serverinstance_database_version = 34`) and serve it —
# full startup, voice on 9987, query on 10011/10022. The schema is NOT a reason
# to pin. An earlier version of this comment claimed it was; the test refuted
# it.
#
# The layout deliberately mirrors nixpkgs' teamspeak_server package
# (`lib/teamspeak` + the bin symlinks + `dbsqlpath=$out/lib/teamspeak/sql/`),
# so `services.teamspeak3` works unchanged and only the overlay entry differs.
{
  lib,
  stdenv,
  fetchurl,
  libpq,
  autoPatchelfHook,
}:

stdenv.mkDerivation (finalAttrs: {
  pname = "teamspeak-server";
  version = "3.13.9";

  src = fetchurl {
    url = "https://files.teamspeak-services.com/releases/server/${finalAttrs.version}/teamspeak3-server_linux_amd64-${finalAttrs.version}.tar.bz2";
    hash = "sha256-NQSbCA0jsAHTIHnv8L4UBPLZeE+8dFeIdCLsE0wJXVo=";
  };

  # Same pair nixpkgs uses: the cc runtime for the prebuilt binary, libpq for
  # the postgres backend plugin.
  buildInputs = [
    stdenv.cc.cc
    libpq
  ];

  nativeBuildInputs = [ autoPatchelfHook ];

  installPhase = ''
    runHook preInstall

    mkdir -p "$out/lib/teamspeak"
    mv * "$out/lib/teamspeak/"

    mkdir -p "$out/bin"
    ln -s "$out/lib/teamspeak/ts3server" "$out/bin/ts3server"
    ln -s "$out/lib/teamspeak/tsdns/tsdnsserver" "$out/bin/tsdnsserver"

    runHook postInstall
  '';

  meta = {
    description = "TeamSpeak 3 voice communication server";
    homepage = "https://teamspeak.com/";
    sourceProvenance = with lib.sourceTypes; [ binaryNativeCode ];
    license = lib.licenses.teamspeak;
    platforms = [ "x86_64-linux" ];
    mainProgram = "ts3server";
  };
})
