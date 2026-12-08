# JTS3ServerMod, a TeamSpeak 3 bot written in Java.
#
# Not in nixpkgs. The vendor ships a zip containing the jar, a stock config
# tree, Windows binaries and docs; only the jar and the stock plugins are worth
# carrying, because the live config is restored state, not something a package
# should own.
#
# Updating: `just update-jts3` (see justfile). The vendor publishes no "latest"
# URL and no directory listing — `JTS3ServerMod_<version>.zip` is the only
# form — so the version has to be discovered before the hash can be refetched.
# The bot itself polls `versioncheck/JTS3ServerMod.version2`, which is the
# machine-readable record of the current release; the recipe reads that.
{
  lib,
  stdenv,
  fetchurl,
  unzip,
  jre_headless,
  makeWrapper,
}:

stdenv.mkDerivation (finalAttrs: {
  pname = "jts3servermod";
  version = "6.5.7_3";

  src = fetchurl {
    url = "https://www.stefan1200.de/downloads/JTS3ServerMod_${finalAttrs.version}.zip";
    hash = "sha256-TsnHglYF9yHfw3IEcxSuX7LnX2Boj7hivlhB0Kpg9Wc=";
  };

  nativeBuildInputs = [
    unzip
    makeWrapper
  ];

  # The archive has no top-level directory of its own.
  unpackPhase = ''
    runHook preUnpack
    unzip -q "$src"
    runHook postUnpack
  '';

  installPhase = ''
    runHook preInstall

    mkdir -p "$out/lib/jts3servermod" "$out/share/jts3servermod"
    install -m644 JTS3ServerMod/JTS3ServerMod.jar "$out/lib/jts3servermod/"

    # Stock plugins. The live plugin directory was verified byte-identical to
    # these, so shipping them means a restore and a fresh install agree.
    cp -r JTS3ServerMod/plugins "$out/share/jts3servermod/"

    # Seed configs, used only when the data dir has none yet. The live config
    # is 148 KB of hand-tuned channel/group IDs and must come from the backup,
    # never from here.
    cp -r JTS3ServerMod/config "$out/share/jts3servermod/"

    # The bot resolves `%apphome%` in its own config to the WORKING DIRECTORY,
    # not to the jar's location, so the wrapper cannot change to $out. It only
    # supplies the interpreter.
    makeWrapper ${lib.getExe jre_headless} "$out/bin/jts3servermod" \
      --add-flags "-jar $out/lib/jts3servermod/JTS3ServerMod.jar"

    runHook postInstall
  '';

  meta = {
    description = "TeamSpeak 3 server bot";
    homepage = "https://www.stefan1200.de/forum/index.php?topic=2.0";
    license = lib.licenses.unfree;
    sourceProvenance = [ lib.sourceTypes.binaryBytecode ];
    platforms = lib.platforms.unix;
    mainProgram = "jts3servermod";
  };
})
