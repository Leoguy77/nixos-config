# KDE Connect: phone ↔ desktop (notifications, file send, remote input).
#
# Single purpose: the daemon, its D-Bus service and the discovery firewall.
# It is session-agnostic — kdeconnect-kde ships /etc/xdg/autostart/
# org.kde.kdeconnect.daemon.desktop, which systemd-xdg-autostart-generator turns
# into a user unit, the same route the nm-applet comment in
# modules/home/gui/niri.nix relies on. So this works under niri here and under
# Plasma on hosts that import profiles/desktops/plasma.nix.
{
  config,
  lib,
  ...
}:

{
  options.modules.kdeconnect = {
    enable = lib.mkEnableOption "KDE Connect";

    openFirewall = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Open the TCP and UDP discovery ports (1714-1764) on all interfaces.

        Required for a phone to find this machine, unless the two are on the
        same tailscale/trusted interface. Set to false to keep the ports
        closed and pair over a trusted network only.
      '';
    };
  };

  config = lib.mkIf config.modules.kdeconnect.enable {
    # The module also sets hardware.uinput.enable (the digitizer plugin needs
    # it) and puts the whole kdeconnect-kde package on the system path, which
    # is what provides kdeconnect-app/cli for the user.
    programs.kdeconnect = {
      enable = true;
      inherit (config.modules.kdeconnect) openFirewall;
    };
  };
}
