# Custom package overlays
# Overlays customize or override packages from nixpkgs without modifying it.
#
# These overlays are imported in host configs via:
#   nixpkgs.overlays = import ./overlays;
#
# With useGlobalPkgs = true (set in host configs), overlays applied here
# affect both NixOS system packages and Home Manager packages.
#
# Each overlay is a function: final: prev: { ... }
# - final: The final package set (with all overlays applied)
# - prev: The previous package set (before this overlay)

[
  # ── Local packages ────────────────
  # Packages this repo owns, in ./pkgs/<name>. Applied through nixpkgs.overlays
  # in the host config, so `pkgs.<name>` resolves everywhere — including inside
  # a service module, which has no other way to reach a repo-local package.
  #
  # NixOS applies these AFTER the overlays already baked into nixpkgs.pkgs, so
  # a host that sets `nixpkgs.pkgs` (profiles/server.nix does, for nixpkgs-small)
  # still gets them.
  (final: _: {
    jts3servermod = final.callPackage ../pkgs/jts3servermod { };
    # Ahead of nixpkgs' 3.13.7 (22 June 2022), which nothing here can bump:
    # the package's updateScript targets a path that no longer exists. 3.13.9
    # carries fixes for CVE-2026-4390/-4391/-4392, unauthenticated remote DoS
    # bugs, and the query ports are internet-facing for YaTQA. The layout is
    # identical to nixpkgs' so services.teamspeak3 needs no change.
    teamspeak_server = final.callPackage ../pkgs/teamspeak-server { };
  })

  # ── Example: Override a package with custom options ──────────────
  # (final: prev: {
  #   vscode = prev.vscode.override { isInsiders = false; };
  # })

  # ── Example: Add a custom package from this repo ─────────────────
  # (final: prev: {
  #   my-custom-tool = final.callPackage ./my-custom-tool { };
  # })

  # ── Example: Pin a package to a different version ────────────────
  # (final: prev: {
  #   nodejs = prev.nodejs-18_x;
  # })
]
