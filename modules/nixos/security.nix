# Security extras: polkit + smart-card daemon + the sudo ticket policy.
#
# Single purpose: the desktop privilege/credential plumbing. Sudo RULES live in
# accounts.nix (they belong with the admin identity); the sudo CACHE is here,
# because it is a property of how this desktop is used, not of who the admin is.
{
  config,
  lib,
  ...
}:

{
  options.modules.security = {
    enable = lib.mkEnableOption "polkit, smart-card support and sudo ticket policy";
  };

  config = lib.mkIf config.modules.security.enable {
    # Polkit for privilege escalation
    security.polkit.enable = lib.mkDefault true;

    # Smart-card daemon for FIDO2/PIV/OpenPGP over CCID (Token2 security keys)
    services.pcscd.enable = lib.mkDefault true;

    # One password, then a quiet window instead of a prompt per command.
    #
    # The default `timestamp_type = tty` falls back to the PARENT PID when
    # there is no terminal (sudoers.5: "If no terminal is present, the behavior
    # is the same as ppid"). An agent or script that pipes stdio has no tty, so
    # every command is a new child of a new shell, gets a new ppid, and is
    # authenticated from scratch -- the GUI password dialog then pops up once
    # per command and looks like the askpass helper is broken. It is not: it
    # opens and takes focus fine.
    #
    # `global` keys the ticket to the USER instead, so one unlock covers the
    # running session. 15 minutes is deliberate: long enough to survive a
    # rebuild, short enough that a walked-away laptop re-locks quickly.
    security.sudo.extraConfig = ''
      Defaults timestamp_type=global
      Defaults timestamp_timeout=15
    '';
  };
}
