# Hyprland — a dynamic-tiling Wayland compositor.
#
# One of the mutually exclusive desktop choices in this directory. Use it
# together with profiles/desktop.nix, which carries everything that is NOT the
# desktop environment.
#
# X11 apps DO go through the X server here, unlike niri: Hyprland's module
# passes `enableXWayland = cfg.xwayland.enable` into wayland-session.nix
# (nixos/modules/programs/wayland/hyprland.nix:116), which sets
# `programs.xwayland.enable` — that is the Xwayland bundled with the X server.
# So the `xwayland.enable = true` below is load-bearing, not decoration.
{ pkgs, ... }:
{
  programs.hyprland = {
    enable = true;

    # Stated explicitly even though it is the default, so a later "cleanup" has
    # to argue with a comment instead of silently breaking X11 apps.
    xwayland.enable = true;
  };

  # hyprlock authenticates through PAM, and nixos/modules/programs/wayland/
  # wayland-session.nix only declares `pam.services.swaylock`. Without this entry
  # every password is rejected and the lock screen is a soft lockout. (The
  # Hyprland module does not add one either -- checked.)
  security.pam.services.hyprlock = { };

  # File manager. Hyprland has no desktop shell and ships no file browser, and
  # modules/home/gui/hyprland.nix points inode/directory at thunar.desktop —
  # so without this that default opens nothing. The NixOS module (rather than a
  # bare home.packages entry) is what wires up the dbus-activated services:
  # thunar's daemon (single-instance, bulk rename), xfconf for its settings, and
  # the systemd user units it ships. Same block as niri.nix, for the same reason.
  programs.thunar.enable = true;

  programs.thunar.plugins = with pkgs; [
    thunar-archive-plugin
    thunar-volman
  ];

  # Backs trash://, sftp://, smb:// and mtp:// (phones), and pulls in the udisks2
  # mounting rules that make a plugged-in USB stick appear at all.
  services.gvfs.enable = true;

  # Without a thumbnailer Thunar draws a generic icon for every image and video;
  # tumbler is the Xfce dbus service that produces them.
  services.tumbler.enable = true;

  # Secret Service provider. Chromium/Electron only auto-detect a keyring on KDE
  # and GNOME, so under Hyprland Element falls back to `basic_text` and refuses
  # to open its database ("System unsupported"). Also puts org.freedesktop.secrets
  # on the session bus for NetworkManager and libsecret, and unlocks with the
  # login password through PAM (`sddm` substacks `login`, so no extra wiring).
  # Deliberately NOT in profiles/desktop.nix: Plasma already ships its own
  # provider (a second owner of org.freedesktop.secrets is a broken keyring), and
  # the DE profiles are mutually exclusive.
  services.gnome.gnome-keyring.enable = true;

  services.displayManager.sddm.enable = true;
  services.displayManager.sddm.wayland.enable = true;

  # The session name comes from the module's own `passthru.providedSessions`
  # (nixos/modules/programs/wayland/hyprland.nix:20). Pinned for the same
  # reason as in niri.nix: with several DE profiles in reach, a host that mixes
  # two should fail loudly instead of silently opening the wrong session.
  services.displayManager.defaultSession = "hyprland";
}
